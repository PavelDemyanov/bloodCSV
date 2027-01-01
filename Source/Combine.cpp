#include "Studio.hpp"
#include <filesystem>
#include <numeric>

namespace pk::studio {
static string safeName(View value) {
    auto s = clean(preview(value, 140), true);
    for (auto& c : s)
        if (c == '/' || c == ':' || c == '\\' || c == '?' || c == '*' || c == '|' || c == '"' || c == '<' ||
            c == '>' || static_cast<unsigned char>(c) < 32)
            c = '_';
    while (!s.empty() && s.back() == '.')
        s.pop_back();
    auto begin = s.find_first_not_of('.');
    return begin == string::npos ? pk::tr("Без значения") : s.substr(begin);
}
std::vector<Part> partition(const Table& t, bool header, Id col, Id perPart, const Cancel& stop) {
    if (col == none && !perPart)
        throw std::runtime_error(pk::tr("Задайте число строк в файле."));
    if (col != none && col >= t.width())
        throw std::runtime_error(pk::tr("Столбец разбиения не найден."));
    std::unordered_map<string, size_t> indices;
    std::vector<Part> parts;
    Reader rd(t);
    for (Id r = header; r < t.height(); ++r) {
        if (!(r & 2047))
            poll(stop);
        size_t k;
        View key;
        if (col != none) {
            key = rd.one(r, col).value_or(View{});
            auto [it, ok] = indices.emplace(string(key), parts.size());
            k = it->second;
        } else
            k = (r - Id(header)) / perPart;
        if (k == parts.size()) {
            if (k >= 10000)
                throw std::runtime_error(pk::tr("Получится больше 10 000 файлов. Измените разбиение."));
            string name = std::to_string(k + 1);
            name = pk::tr("Часть ") + string(5 - name.size(), '0') + name;
            if (col != none)
                name += " — " + safeName(key);
            parts.push_back({name + ".csv", {}});
        }
        parts.at(k).rows.push_back(r);
    }
    return parts;
}
Snapshot mergeTables(Snapshot first, const std::vector<string>& paths, bool header, bool sourceColumn,
                     View firstName, const Cancel& cancel, const Progress& notify) {
    if (!first || paths.empty())
        throw std::runtime_error(pk::tr("Выберите хотя бы один дополнительный CSV-файл."));
    // Only the current file and one incoming file need to be open. The first
    // pass builds a union of headers, the second writes records in that order.
    struct Input {
        string path, name;
        Fields positions;
        Stamp stamp;
    };
    std::vector<Input> files;
    std::vector<string> names;
    std::unordered_map<string, Id> columns;
    uint64_t count = 0;
    for (size_t i = 0; i <= paths.size(); ++i) {
        poll(cancel);
        if (notify)
            notify(i, 2 * (paths.size() + 1));
        string path = i ? paths[i - 1] : string();
        auto t = i ? std::make_shared<const Table>(load(path, {}, cancel)) : first;
        if (t->source->malformed)
            throw std::runtime_error(pk::tr("В одном из файлов есть незакрытые кавычки."));
        Input f{
            path, i ? std::filesystem::path(path).filename().string() : string(firstName), {}, t->source->stamp};
        std::unordered_set<string> seen;
        Reader rd(*t);
        rd.select(0);
        for (Id c = 0; c < t->width(); ++c) {
            auto title = header ? string(rd.value(c)) : columnName(c);
            auto key = canonicalHeader(title);
            if (key.empty())
                key = string("\0", 1) + columnName(c);
            if (!seen.insert(key).second)
                throw std::runtime_error(pk::tr("Повторяющийся заголовок «") + title + pk::tr("» в файле ") +
                                         f.name + ".");
            auto [it, ok] = columns.emplace(key, columns.size());
            if (ok)
                names.push_back(title);
            f.positions.push_back(it->second);
        }
        count += t->height() - Id(header);
        if (count + Id(header) > maxRows || names.size() + sourceColumn > maxColumns)
            throw std::runtime_error(pk::tr("Превышен размер таблицы."));
        files.push_back(std::move(f));
    }
    if (sourceColumn) {
        string name = pk::tr("Источник");
        for (Id i = 2; columns.contains(canonicalHeader(name)); ++i)
            name = pk::tr("Источник ") + std::to_string(i);
        names.push_back(name);
    }
    size_t i = 0;
    Id r = header;
    Snapshot current = first;
    auto reader = std::make_unique<Reader>(*current);
    auto merged = makeTable(
        header ? names : std::vector<string>{},
        [&](std::vector<string>& row) {
            while (r >= current->height()) {
                if (notify)
                    notify(files.size() + i + 1, 2 * files.size());
                if (++i >= files.size())
                    return false;
                reader.reset();
                current.reset();
                current = std::make_shared<const Table>(load(files[i].path, {}, cancel));
                if (current->source->stamp != files[i].stamp || current->width() != files[i].positions.size())
                    throw std::runtime_error(pk::tr("Файл изменился в процессе объединения."));
                r = header;
                reader = std::make_unique<Reader>(*current);
            }
            reader->select(r++);
            row.resize(names.size());
            for (Id c = 0; c < current->width(); ++c)
                row[files[i].positions[c]] = reader->value(c);
            if (sourceColumn)
                row.back() = files[i].name;
            return true;
        },
        cancel);
    auto out = std::make_shared<Table>(*merged);
    out->output = first->output;
    out->normalizeLines = true;
    return out;
}
} // namespace pk::studio
