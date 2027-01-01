#include "Studio.hpp"
#include <numeric>

namespace pk::studio {
const char *kindName(Kind k) {
    static const char *names[] = {"Изменить",         "Удалить",  "Проверить", "Оставить",        "Нет во втором",
                                  "Только во втором", "Конфликт", "Совпадает", "Удалить столбец", "Всего"};
    return pk::tr(names[static_cast<size_t>(k)]);
}
const char *kindId(Kind k) {
    static const char *names[] = {"change", "remove",   "error", "keep",   "missing",
                                  "extra",  "conflict", "same",  "column", "all"};
    return names[static_cast<size_t>(k)];
}
Delta Plan::at(Id row, Id other) const {
    return {row, other, Id(writes.size()), 0};
}
void Plan::put(Delta& d, Id col, View text) {
    if (col >= maxColumns || text.size() >= none || writes.size() >= none || text.find('\0') != View::npos)
        throw std::runtime_error(pk::tr("Недопустимый размер или содержимое ячейки."));
    if (pool.size() + text.size() > size_t(2) * 1024 * 1024 * 1024)
        throw std::runtime_error(pk::tr("Результат занимает больше 2 ГБ. Разделите операцию на части."));
    if (!d.count)
        d.first = Id(writes.size());
    if (size_t(d.first) + d.count != writes.size())
        throw std::logic_error(pk::tr("Ошибка диапазона изменений."));
    writes.push_back({col, Id(text.size()), pool.size()});
    pool += text;
    ++d.count;
}
View Plan::value(const Write& w) const {
    return View(pool).substr(w.pos, w.length);
}
std::span<const Write> Plan::edits(const Delta& d) const {
    return std::span<const Write>(writes).subspan(d.first, d.count);
}
void Plan::finish(Delta d, Kind kind, View note) {
    if (deltas.size() >= none)
        throw std::runtime_error(pk::tr("Слишком много изменений."));
    d.kind = kind;
    if (!note.empty()) {
        auto it = noteIDs.find(note);
        if (it == noteIDs.end()) {
            if (notes.size() >= UINT16_MAX)
                throw std::runtime_error(pk::tr("Слишком много разных предупреждений."));
            notes.emplace_back(note);
            it = noteIDs.emplace(notes.back(), uint16_t(notes.size() - 1)).first;
        }
        d.note = it->second;
    }
    if (d.count > 1) {
        auto start = writes.begin() + d.first;
        std::sort(start, start + d.count, [](auto& a, auto& b) { return a.column < b.column; });
        for (Id j = 1; j < d.count; ++j)
            if (start[j - 1].column == start[j].column)
                throw std::runtime_error(pk::tr("Один столбец выбран несколько раз."));
    }
    deltas.push_back(d);
}
void Plan::problem(Id r, View note, Kind kind, Id other) {
    finish(at(r, other), kind, note);
}
void Plan::index(const Cancel& stop) {
    poll(stop);
    auto less = [](const Delta& a, const Delta& b) { return a.row < b.row; };
    if (!std::is_sorted(deltas.begin(), deltas.end(), less))
        std::stable_sort(deltas.begin(), deltas.end(), less);
    for (auto& list : byKind)
        list.clear();
    changed = issues = 0;
    for (Id i = 0; i < deltas.size(); ++i) {
        if (!(i & 4095))
            poll(stop);
        auto& d = deltas[i];
        byKind[size_t(d.kind)].push_back(i);
        changed += d.changes();
        issues += d.kind == Kind::Error || d.kind == Kind::Conflict;
    }
}
static bool inCategory(const Delta& d, View name) {
    if (name.empty() || name == "all")
        return true;
    if (name == "issues")
        return d.kind == Kind::Error || d.kind == Kind::Conflict;
    if (name == "changes")
        return d.changes();
    if (name == "duplicates")
        return d.kind == Kind::Keep || d.kind == Kind::Remove || d.kind == Kind::Change;
    return name == kindId(d.kind);
}
Fields Plan::rowsFor(View category, const RowSet& excluded) const {
    if (category == "scope")
        return matched;
    Fields result;
    result.reserve(deltas.size());
    for (Id i = 0; i < deltas.size(); ++i) {
        auto& d = deltas[i];
        if (!inCategory(d, category) || excluded.contains(i))
            continue;
        Id r = category == "extra" ? d.other : d.row;
        if (r != none && (result.empty() || result.back() != r))
            result.push_back(r);
    }
    return result;
}

static void requireColumns(const Fields& cols, Id width, bool required = true) {
    if (required && cols.empty())
        throw std::runtime_error(pk::tr("Выберите хотя бы один столбец."));
    std::unordered_set<Id> used;
    for (Id c : cols) {
        if (c >= width)
            throw std::runtime_error(pk::tr("Один из столбцов отсутствует."));
        if (!used.insert(c).second)
            throw std::runtime_error(pk::tr("Столбцы не должны повторяться."));
    }
}
static void transform(Plan& p, const Rule& rule, const Cancel& stop) {
    auto& t = *p.base;
    string newName = clean(rule.get("new"));
    bool split = rule.op == "split", append = split || !newName.empty();
    bool computed = rule.op == "formula" || rule.op == "template" || rule.op == "sequence" || rule.op == "uuid";
    requireColumns(rule.columns, t.width(), !(computed && append));
    if ((computed || split) && rule.columns.size() > 1)
        throw std::runtime_error(pk::tr("Выберите один столбец."));
    if (append && t.width() + std::max<size_t>(1, rule.columns.size()) > maxColumns)
        throw std::runtime_error(pk::tr("Слишком много столбцов."));
    if (split && newName.empty())
        newName = pk::tr("Часть");
    Transformer fn(rule, t, p.header);
    p.hint = fn.hint();
    auto cols = rule.columns.empty() ? Fields{0} : rule.columns;
    if (append && !split) {
        if (!computed)
            p.addedSources = cols;
        for (auto c : cols) {
            auto title = newName;
            if (cols.size() > 1) {
                title += " · " + columnName(c);
                if (p.header)
                    title += " " + string(preview(t.cell(0, c), 128));
            }
            p.added.push_back(std::move(title));
        }
    }
    bool math = rule.op == "add" || rule.op == "percent" || rule.op == "subtract" || rule.op == "multiply" ||
                rule.op == "divide" || rule.op == "round" || rule.op == "unit";
    Reader rd(t);
    Id index = 0;
    double correction = 0;
    bool skipEmpty = rule.flag("skipEmpty");
    for (Id r : p.matched) {
        if (!(index & 1023))
            poll(stop);
        rd.select(r);
        Delta d = p.at(r);
        if (split) {
            auto v = rd.value(cols[0]);
            if (!blank(v)) {
                auto items = fn.split(v);
                if (items.size() + t.width() > maxColumns)
                    throw std::runtime_error(pk::tr("Слишком много частей."));
                while (p.added.size() < items.size())
                    p.added.push_back(newName + " " + std::to_string(p.added.size() + 1));
                for (Id i = 0; i < items.size(); ++i)
                    p.put(d, t.width() + i, items[i]);
            }
        } else
            for (Id i = 0; i < cols.size(); ++i) {
                Id col = cols[i], target = append ? t.width() + i : col;
                auto result = fn(rd, col, index);
                if (result.unchanged) {
                    if (skipEmpty && blank(rd.value(col)))
                        ++p.skippedEmpty;
                    else if (append)
                        p.put(d, target, rd.value(col));
                    continue;
                }
                if (!result.problem.empty()) {
                    p.problem(r, columnName(col) + " · " + result.problem);
                    continue;
                }
                auto before = rd.value(col);
                if (!append && before == result.text)
                    continue;
                if (math) {
                    Numeric a, b;
                    if (decimal(before, a) && decimal(result.text, b)) {
                        // Kahan summation keeps the preview total stable over long files.
                        double change = (b.value - a.value) - correction;
                        double next = p.difference + change;
                        correction = (next - p.difference) - change;
                        p.difference = next;
                        ++p.numericCount;
                    }
                }
                p.put(d, target, result.text);
            }
        if (d.count)
            p.finish(d, Kind::Change);
        ++index;
    }
    if (p.writes.empty()) {
        p.added.clear();
        p.addedSources.clear();
    }
}
Plan prepare(Snapshot table, const Scope& s, const Rule& rule, Snapshot other, bool otherHeader,
             const Cancel& stop) {
    if (!table)
        throw std::runtime_error(pk::tr("Откройте таблицу."));
    const auto& op = rule.op;
    Plan p(table, s.header);
    p.ref = std::move(other);
    p.refHeader = otherHeader;
    p.op = op;
    p.matched = selectRows(*table, s, rule, stop);
    if (op == "filter" || op == "removeRows" || op == "keepRows") {
        if (op == "keepRows") {
            auto source = selectRows(*table, s, Rule{}, stop);
            size_t i = 0;
            for (Id r : source) {
                if (!(r & 2047))
                    poll(stop);
                if (i < p.matched.size() && p.matched[i] == r)
                    ++i;
                else
                    p.problem(r, pk::tr("Не соответствует условию"), Kind::Remove);
            }
        } else
            for (Id r : p.matched) {
                if (!(r & 2047))
                    poll(stop);
                p.problem(r, {}, op == "filter" ? Kind::Match : Kind::Remove);
            }
    } else if (op == "dropColumns") {
        requireColumns(rule.columns, table->width());
        for (Id c : rule.columns)
            p.problem(none, "", Kind::Column, c);
    } else if (op == "dedup") {
        requireColumns(rule.keys, table->width());
        group(p, rule, stop);
    } else if (op == "compare" || op == "sync") {
        if (!p.ref)
            throw std::runtime_error(pk::tr("Откройте второй CSV-файл."));
        requireColumns(rule.keys, table->width());
        requireColumns(rule.rightKeys, p.ref->width());
        if (rule.keys.size() != rule.rightKeys.size())
            throw std::runtime_error(pk::tr("Сопоставьте ключи двух таблиц."));
        requireColumns(rule.rightColumns, p.ref->width(), op == "sync");
        Fields dest;
        for (Id c : rule.columns)
            if (c != none)
                dest.push_back(c);
        requireColumns(dest, table->width(), false);
        if (rule.columns.size() != rule.rightColumns.size())
            throw std::runtime_error(pk::tr("Проверьте пары столбцов для обновления."));
        if (op == "compare")
            compare(p, rule, stop);
        else
            sync(p, rule, stop);
    } else if (op == "dropEmptyRows" || op == "dropEmptyCols" || op == "validate" || op == "spikes" ||
               op == "forward" || op == "backward" || op == "interpolate") {
        requireColumns(rule.columns, table->width(),
                       op != "dropEmptyRows" && op != "dropEmptyCols" && op != "validate");
        special(p, rule, stop);
    } else
        transform(p, rule, stop);
    if (p.added.size() + table->width() > maxColumns)
        throw std::runtime_error(pk::tr("Слишком много столбцов."));
    p.index(stop);
    return p;
}

Snapshot project(Snapshot t, const Fields& rows, bool header) {
    Fields ids;
    ids.reserve(rows.size() + 1);
    if (header)
        ids.push_back(t->rows[0]);
    for (Id r : rows) {
        if (r >= t->height())
            throw std::runtime_error(pk::tr("Строка вне диапазона."));
        if (!header || r)
            ids.push_back(t->rows[r]);
    }
    if (ids.empty())
        throw std::runtime_error(pk::tr("Нет строк для экспорта."));
    auto out = std::make_shared<Table>(*t);
    out->rows.project(std::move(ids));
    return out;
}

static void safeField(string& data, View v, const Format& f) {
    appendEncoded(data, v, f, data.empty() && v.starts_with("\xef\xbb\xbf"));
}
Snapshot makeTable(const std::vector<string>& header, const std::function<bool(std::vector<string>&)>& next,
                   const Cancel& stop) {
    string data;
    Format fmt;
    size_t count = 0;
    auto encodeRow = [&](const std::vector<string>& row) {
        for (size_t i = 0; i < row.size(); ++i) {
            if (i)
                data += ',';
            safeField(data, row[i], fmt);
        }
        data += '\n';
        ++count;
    };
    if (!header.empty())
        encodeRow(header);
    std::vector<string> row;
    while (true) {
        if (!(count & 1023))
            poll(stop);
        row.clear();
        if (!next(row))
            break;
        encodeRow(row);
    }
    auto t = std::make_shared<Table>(parse(std::move(data), {Encoding::UTF8, ',', '"', 0, false}, stop));
    if (count && t->height() != count)
        throw std::runtime_error(pk::tr("Неверное число строк в результате."));
    return t;
}

Snapshot audit(const Plan& p, View category, const RowSet& excluded, const Cancel& stop) {
    size_t i = 0;
    auto names = titles(*p.base, p.header);
    names.insert(names.end(), p.added.begin(), p.added.end());
    Reader rd(*p.base);
    size_t pos = 0;
    return makeTable(
        {pk::tr("Статус"), pk::tr("Строка"), pk::tr("Строка 2"), pk::tr("Столбец"), pk::tr("Было"),
         pk::tr("Стало"), pk::tr("Комментарий")},
        [&](std::vector<string>& row) {
            while (i < p.deltas.size()) {
                if (!(i & 1023))
                    poll(stop);
                const auto& d = p.deltas[i];
                if (!inCategory(d, category) || excluded.contains(i)) {
                    ++i;
                    continue;
                }
                bool column = d.kind == Kind::Column;
                row = {kindName(d.kind),
                       d.row != none ? std::to_string(d.row + !p.header) : "",
                       !column && d.other != none ? std::to_string(d.other + !(p.ref ? p.refHeader : p.header))
                                                  : "",
                       column ? names.at(d.other) : "",
                       "",
                       "",
                       p.notes.at(d.note)};
                if (d.count) {
                    auto& w = p.edits(d)[pos];
                    row[3] = names.at(w.column);
                    if (w.column < p.base->width())
                        row[4] = rd.one(d.row, w.column).value_or(View{});
                    row[5] = p.value(w);
                }
                if (++pos >= d.count) {
                    ++i;
                    pos = 0;
                }
                return true;
            }
            return false;
        },
        stop);
}

static Snapshot compact(const Plan& p, const RowSet& excluded, const Cancel& stop) {
    auto& t = *p.base;
    auto& src = *t.source;
    Format f = src.format;
    if (!f.quote)
        f.quote = f.separator == '"' ? '\'' : '"';
    bool same = src.format.quote == f.quote;
    bool raw = same && t.cols.identity() && t.width() == src.width && p.added.empty();
    Id height = 0, width = Id(t.width() + p.added.size());
    string data;
    data.reserve(src.text.size());
    Reader rd(t);
    size_t k = 0;
    for (Id r = 0; r < t.height(); ++r) {
        if (!(r & 1023))
            poll(stop);
        bool remove = false;
        std::span<const Write> changes;
        while (k < p.deltas.size() && p.deltas[k].row == r) {
            auto& d = p.deltas[k];
            if (!excluded.contains(k)) {
                if (d.kind == Kind::Remove)
                    remove = true;
                else if (d.kind == Kind::Change) {
                    if (!changes.empty())
                        throw std::logic_error(pk::tr("Повторная правка строки."));
                    changes = p.edits(d);
                }
            }
            ++k;
        }
        if (remove)
            continue;
        ++height;
        auto id = t.rows[r];
        if (raw && changes.empty() && id < src.records.size() && !t.edits.lookup(id) &&
            !(data.empty() && src.raw(id).starts_with("\xef\xbb\xbf")))
            data += src.raw(id);
        else {
            rd.select(r);
            Id n = p.added.empty() ? rd.count() : width;
            if (!changes.empty())
                n = std::max(n, changes.back().column + 1);
            size_t j = 0;
            for (Id c = 0; c < n; ++c) {
                if (c)
                    data += char(f.separator);
                if (j < changes.size() && changes[j].column == c)
                    safeField(data, p.value(changes[j++]), f);
                else if (c >= t.width()) {
                    if (!r && p.header)
                        safeField(data, p.added.at(c - t.width()), f);
                } else if (same && rd.original(c) && !(data.empty() && rd.raw(c).starts_with("\xef\xbb\xbf")))
                    data += rd.raw(c);
                else
                    safeField(data, rd.value(c), f);
            }
        }
        auto nl = src.originalBreak(id);
        if (nl.empty())
            data += newline(f.line);
        else
            data += nl;
    }
    auto out =
        std::make_shared<Table>(parse(std::move(data), {Encoding::UTF8, f.separator, f.quote, 0, false}, stop));
    if (out->height() != std::max<Id>(1, height) || out->width() > width)
        throw std::runtime_error(
            pk::tr("Не удалось сохранить структуру таблицы. Проверьте разделители и кавычки."));
    if (out->width() < width)
        out->addColumns(out->width(), width - out->width(), true);
    out->output = t.output;
    out->normalizeLines = t.normalizeLines;
    return out;
}

Snapshot materialize(const Plan& p, const RowSet& excluded, const Cancel& stop) {
    poll(stop);
    if (!excluded.empty() && !p.canExclude)
        throw std::runtime_error(pk::tr("Не разделяйте взаимосвязанные правки."));
    size_t edits = 0, applied = 0;
    for (Id i = 0; i < p.deltas.size(); ++i)
        if (p.deltas[i].changes() && !excluded.contains(i)) {
            edits += p.deltas[i].count;
            ++applied;
        }
    if (!applied)
        return p.base;
    if (edits > 12000)
        return compact(p, excluded, stop);
    auto out = std::make_shared<Table>(*p.base);
    if (!p.added.empty()) {
        Id width = out->width();
        out->addColumns(width, Id(p.added.size()));
        if (p.header)
            for (Id i = 0; i < p.added.size(); ++i)
                out->put(0, width + i, p.added[i]);
    }
    Fields remove, columns;
    for (Id i = 0; i < p.deltas.size(); ++i) {
        if (!(i & 2047))
            poll(stop);
        if (excluded.contains(i))
            continue;
        auto& d = p.deltas[i];
        if (d.kind == Kind::Column)
            columns.push_back(d.other);
        if (d.kind == Kind::Remove)
            remove.push_back(d.row);
        if (d.kind != Kind::Change)
            continue;
        for (auto& w : p.edits(d))
            out->put(d.row, w.column, string(p.value(w)));
    }
    auto drop = [&](const Fields& mask, Axis& axis) {
        Fields kept;
        kept.reserve(axis.size());
        size_t k = 0;
        for (Id r = 0; r < axis.size(); ++r) {
            if (!(r & 4095))
                poll(stop);
            if (k < mask.size() && mask[k] == r) {
                ++k;
                continue;
            }
            kept.push_back(axis[r]);
        }
        if (kept.empty())
            return false;
        axis.project(std::move(kept));
        return true;
    };
    if (!remove.empty() && !drop(remove, out->rows))
        out->removeRows(0, out->height());
    if (!columns.empty()) {
        std::sort(columns.begin(), columns.end());
        if (!drop(columns, out->cols))
            throw std::runtime_error(pk::tr("В таблице должен остаться хотя бы один столбец."));
        out->sortColumn = none;
    }
    return out;
}
} // namespace pk::studio
