#include "Pipeline.hpp"
#include <filesystem>
#include <stdio.h>
#include <unistd.h>
#include <cerrno>

namespace pk::studio {
namespace fs = std::filesystem;
Rule bind(const Step& step, const Table& t, bool header) {
    Rule result = step.rule;
    if (header != step.header)
        throw std::runtime_error(pk::tr("Режим заголовков отличается от сохранённой операции."));
    std::unordered_map<string, Id> lookup;
    if (header && !step.bindings.empty()) {
        Reader rd(t);
        rd.select(0);
        for (Id c = 0; c < t.width(); ++c) {
            auto title = canonicalHeader(rd.value(c));
            auto [it, ok] = lookup.emplace(std::move(title), c);
            if (!ok)
                it->second = none;
        }
    }
    auto remap = [&](Id c) {
        if (!header || c == none || !step.bindings.contains(c))
            return c;
        auto& title = step.bindings.at(c);
        auto k = canonicalHeader(title);
        if (k.empty()) {
            if (c < t.width() && blank(t.cell(0, c)))
                return c;
            throw std::runtime_error(pk::tr("Столбец без названия изменил положение."));
        }
        auto it = lookup.find(k);
        if (it == lookup.end())
            throw std::runtime_error(pk::tr("Столбец «") + title + pk::tr("» не найден."));
        if (it->second == none)
            throw std::runtime_error(pk::tr("Заголовок «") + title + pk::tr("» повторяется."));
        return it->second;
    };
    for (auto& c : result.columns)
        c = remap(c);
    for (auto& c : result.keys)
        c = remap(c);
    if (result.order != none && result.op == "dedup" && result.get("style") == "latest")
        result.order = remap(result.order);
    if (!result.preferred.empty())
        throw std::runtime_error(pk::tr("Ручной выбор строки нельзя повторить в другом файле."));
    for (auto& c : result.conditions)
        c.col = remap(c.col);
    return result;
}
void loadDictionary(Rule& rule, Snapshot ref, bool refHeader, const Cancel& stop) {
    if (!ref || rule.rightColumns.size() != 2 || rule.rightColumns[0] >= ref->width() ||
        rule.rightColumns[1] >= ref->width())
        throw std::runtime_error(pk::tr("Выберите файл словаря и два столбца."));
    Reader rd(*ref);
    for (Id r = refHeader; r < ref->height(); ++r) {
        if (!(r & 1023))
            poll(stop);
        rd.select(r);
        auto key = string(rd.value(rule.rightColumns[0]));
        if (blank(key) || !rd.present(rule.rightColumns[1]))
            continue;
        rule.mapping.emplace_back(std::move(key), string(rd.value(rule.rightColumns[1])));
    }
}
namespace {
void summarize(Impact& item, const Plan& p) {
    item.matched = p.matched.size();
    item.changed = p.changed;
    item.issues = p.issues;
    for (auto& d : p.deltas) {
        if (!d.changes() && item.warning.empty() && (d.kind == Kind::Error || d.kind == Kind::Conflict))
            item.warning = p.notes[d.note];
        if (!d.changes() || !item.after.empty())
            continue;
        if (d.kind == Kind::Column) {
            item.before = p.header ? string(preview(p.base->cell(0, d.other), 128)) : columnName(d.other);
            item.after = pk::tr("Удалён столбец");
        } else if (d.kind == Kind::Remove) {
            item.before = pk::tr("Строка ") + std::to_string(d.row + !p.header);
            item.after = pk::tr("Удалена");
        } else if (d.count) {
            auto& w = p.edits(d).front();
            item.before = w.column >= p.base->width() ? pk::tr("Новый столбец")
                                                      : string(preview(p.base->cell(d.row, w.column), 128));
            item.after = string(preview(p.value(w), 128));
            if (item.after.empty())
                item.after = pk::tr("(пусто)");
        }
        if (!item.after.empty() && (!item.issues || !item.warning.empty()))
            break;
    }
}
Snapshot configure(Snapshot input, const Rule& rule) {
    auto out = std::make_shared<Table>(*input);
    auto& f = out->output;
    string sep = rule.get("value"), encoding = rule.get("style"), line = rule.get("extra");
    if (!sep.empty() && sep != "keep") {
        if (sep == "tab")
            sep = "\t";
        if (sep.size() != 1 || View(",;\t|:").find(sep[0]) == View::npos)
            throw std::runtime_error(pk::tr("Неизвестный разделитель."));
        f.separator = uint8_t(sep[0]);
        f.directive = false;
    }
    if (!encoding.empty() && encoding != "keep") {
        if (encoding == "utf8" || encoding == "bom")
            f.encoding = Encoding::UTF8;
        else if (encoding == "1251")
            f.encoding = Encoding::Win1251;
        else if (encoding == "utf16")
            f.encoding = Encoding::UTF16LE;
        else
            throw std::runtime_error(pk::tr("Неизвестная кодировка."));
        f.bom = encoding == "bom" || encoding == "utf16";
    }
    if (line == "lf" || line == "crlf") {
        f.line = line == "lf" ? EOL::LF : EOL::CRLF;
        out->normalizeLines = true;
    }
    if (rule.flag("quotes"))
        f.quote = f.separator == '"' ? '\'' : '"';
    if (f == input->output && out->normalizeLines == input->normalizeLines)
        return input;
    return out;
}
struct Folder {
    string path;
    bool committed = false;
    explicit Folder(const string& parent) {
        path = (fs::path(parent) / ".bloodcsv-XXXXXXXX").string();
        if (!mkdtemp(path.data()))
            throw std::runtime_error(pk::tr("Не удалось создать временную папку."));
    }
    ~Folder() {
        if (!committed) {
            std::error_code err;
            fs::remove_all(path, err);
        }
    }
    string file(const string& name) const {
        if (name.empty() || fs::path(name).filename().string() != name || name == "." || name == "..")
            throw std::runtime_error(pk::tr("Недопустимое имя файла."));
        return (fs::path(path) / name).string();
    }
    string commit(const string& parent, const string& name) {
        for (int i = 1; i <= 10000; ++i) {
            auto dest = (fs::path(parent) / (i == 1 ? name : name + " " + std::to_string(i))).string();
            if (!renamex_np(path.c_str(), dest.c_str(), RENAME_EXCL)) {
                committed = true;
                return dest;
            }
            if (errno != EEXIST && errno != ENOTEMPTY)
                break;
        }
        throw std::runtime_error(pk::tr("Не удалось сохранить папку с результатами."));
    }
};
} // namespace
Run runSteps(Snapshot t, bool header, const std::vector<Step>& steps, const Cancel& stop, const Progress& notify) {
    if (steps.empty() || steps.size() > 100)
        throw std::runtime_error(pk::tr("Рецепт должен содержать от 1 до 100 шагов."));
    Run result;
    for (size_t i = 0; i < steps.size(); ++i) {
        poll(stop);
        if (notify)
            notify(i, steps.size());
        auto& step = steps[i];
        Impact item;
        item.label = step.name;
        try {
            auto rule = bind(step, *t, header);
            if (rule.op == "output") {
                auto out = configure(t, rule);
                item.changed = t != out;
                item.after = name(out->output.encoding);
                t = out;
            } else {
                if (rule.op == "filter")
                    throw std::runtime_error(pk::tr("Для отбора в рецепте используйте «Оставить по условию»."));
                if (rule.op == "compare" || rule.op == "sync" || rule.flag("fromRef")) {
                    if (!step.reference)
                        throw std::runtime_error(pk::tr("Выберите второй файл для рецепта."));
                    Step right;
                    right.header = step.referenceHeader;
                    right.bindings = step.refBindings;
                    right.rule.columns = rule.rightColumns;
                    right.rule.keys = rule.rightKeys;
                    auto mapped = bind(right, *step.reference, step.referenceHeader);
                    rule.rightColumns = std::move(mapped.columns);
                    rule.rightKeys = std::move(mapped.keys);
                    if (rule.op == "dict")
                        loadDictionary(rule, step.reference, step.referenceHeader, stop);
                }
                auto plan = prepare(t, {header, 0, none, {}}, rule, step.reference, step.referenceHeader, stop);
                summarize(item, plan);
                t = materialize(plan, {}, stop);
            }
        } catch (const std::exception& e) {
            throw std::runtime_error(pk::tr("Шаг ") + std::to_string(i + 1) + " · " + step.name + ". " + e.what());
        }
        result.changed += item.changed;
        result.issues += item.issues;
        result.impact.push_back(std::move(item));
    }
    if (notify)
        notify(steps.size(), steps.size());
    result.result = t;
    return result;
}
Batch previewFolder(const string& path, std::vector<Step> steps, bool header, const Cancel& stop,
                    const Progress& notify) {
    Batch batch;
    batch.header = header;
    batch.steps = std::move(steps);
    for (auto& entry : fs::directory_iterator(path)) {
        poll(stop);
        if (entry.is_symlink() || !entry.is_regular_file() || entry.path().filename().string().starts_with('.'))
            continue;
        auto ext = changeCase(entry.path().extension().string(), "lower");
        if (ext != ".csv" && ext != ".tsv" && ext != ".tab" && ext != ".psv" && ext != ".dsv" && ext != ".ssv")
            continue;
        BatchItem item;
        item.path = entry.path().string();
        batch.items.push_back(std::move(item));
    }
    if (batch.items.empty())
        throw std::runtime_error(pk::tr("В выбранной папке нет CSV или TSV."));
    std::sort(batch.items.begin(), batch.items.end(), [](auto& a, auto& b) { return a.path < b.path; });
    for (size_t i = 0; i < batch.items.size(); ++i) {
        auto& item = batch.items[i];
        poll(stop);
        if (notify)
            notify(i, batch.items.size());
        try {
            auto t = std::make_shared<const Table>(load(item.path, {}, stop));
            item.stamp = t->source->stamp;
            item.rows = t->height() - Id(header);
            if (t->source->malformed)
                throw std::runtime_error(pk::tr("Незакрытые кавычки."));
            auto run = runSteps(t, header, batch.steps, stop);
            item.changed = run.changed;
            item.issues = run.issues;
            serialize(*run.result, stop);
        } catch (const std::exception& e) {
            item.problem = e.what();
        }
    }
    if (notify)
        notify(batch.items.size(), batch.items.size());
    return batch;
}
string saveBatch(const Batch& batch, const string& path, const Cancel& stop, const Progress& notify) {
    Folder output(path);
    for (size_t i = 0; i < batch.items.size(); ++i) {
        auto& file = batch.items[i];
        poll(stop);
        if (notify)
            notify(i, batch.items.size());
        if (!file.problem.empty())
            continue;
        auto t = std::make_shared<const Table>(load(file.path, {}, stop));
        if (t->source->stamp != file.stamp)
            throw std::runtime_error(pk::tr("Один из исходных файлов изменился. Повторите проверку папки."));
        auto run = runSteps(t, batch.header, batch.steps, stop);
        auto dest = output.file(fs::path(file.path).filename().string());
        save(*run.result, dest, Stamp{}, stop);
    }
    size_t i = 0;
    auto report = makeTable(
        {pk::tr("Файл"), pk::tr("Строк"), pk::tr("Изменений"), pk::tr("Предупреждений"), pk::tr("Итог")},
        [&](std::vector<string>& row) {
            if (i == batch.items.size())
                return false;
            auto& f = batch.items[i++];
            row = {fs::path(f.path).filename().string(), std::to_string(f.rows), std::to_string(f.changed),
                   std::to_string(f.issues), f.problem.empty() ? pk::tr("Готово") : f.problem};
            return true;
        },
        stop);
    string name = pk::tr("Отчёт bloodCSV.csv");
    for (size_t n = 2; fs::exists(output.file(name)); ++n)
        name = pk::tr("Отчёт bloodCSV ") + std::to_string(n) + ".csv";
    save(*report, output.file(name), Stamp{}, stop);
    poll(stop);
    if (notify)
        notify(batch.items.size(), batch.items.size());
    return output.commit(path, pk::tr("bloodCSV — результат"));
}
string saveParts(Snapshot t, bool header, const std::vector<Part>& parts, const string& path, const Cancel& stop,
                 const Progress& notify) {
    if (parts.empty())
        throw std::runtime_error(pk::tr("Нет данных для разбиения."));
    Folder output(path);
    for (size_t i = 0; i < parts.size(); ++i) {
        poll(stop);
        if (notify)
            notify(i, parts.size());
        save(*project(t, parts[i].rows, header), output.file(parts[i].name), Stamp{}, stop);
    }
    if (notify)
        notify(parts.size(), parts.size());
    poll(stop);
    return output.commit(path, pk::tr("bloodCSV — части"));
}
} // namespace pk::studio
