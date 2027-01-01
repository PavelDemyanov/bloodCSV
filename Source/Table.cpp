#include "Table.hpp"
#include <cassert>
#include <limits>
#include <numeric>

namespace pk {
Axis::Axis(Id n) : next(n) {
    if (n)
        runs.push_back({n, 0, {}});
}
bool Axis::identity() const {
    return runs.size() == 1 && !runs[0].permutation && runs[0].start == 0 && runs[0].end == next;
}
Id Axis::operator[](Id p) const {
    if (p >= size())
        return none;
    auto it = runs.size() == 1 ? runs.begin()
                               : std::upper_bound(runs.begin(), runs.end(), p,
                                                  [](Id k, const Run& run) { return k < run.end; });
    Id i = it->start + p - (it == runs.begin() ? 0 : std::prev(it)->end);
    return it->permutation ? (*it->permutation)[i] : i;
}
size_t Axis::split(Id p) {
    if (p > size())
        throw std::out_of_range(pk::tr("Позиция вне таблицы."));
    if (p == size())
        return runs.size();
    auto it = std::upper_bound(runs.begin(), runs.end(), p, [](Id k, const Run& run) { return k < run.end; });
    auto index = it - runs.begin();
    Id left = index ? runs[index - 1].end : 0;
    if (p == left)
        return index;
    Run suffix = *it;
    suffix.start += p - left;
    it->end = p;
    runs.insert(it + 1, suffix);
    return index + 1;
}
Id Axis::insert(Id p, Id n) {
    if (n == 0)
        return next;
    if (n >= none - next)
        throw std::runtime_error(pk::tr("Достигнут предел размера таблицы."));
    auto i = split(p);
    for (size_t j = i; j < runs.size(); ++j)
        runs[j].end += n;
    if (i && !runs[i - 1].permutation && runs[i - 1].start + p - (i > 1 ? runs[i - 2].end : 0) == next) {
        runs[i - 1].end += n;
    } else
        runs.insert(runs.begin() + i, {p + n, next, {}});
    next += n;
    return next - n;
}
void Axis::erase(Id p, Id n) {
    if (!n)
        return;
    if (p > size() || n > size() - p)
        throw std::out_of_range(pk::tr("Позиция вне таблицы."));
    auto left = split(p);
    auto right = split(p + n);
    runs.erase(runs.begin() + left, runs.begin() + right);
    for (size_t j = left; j < runs.size(); ++j)
        runs[j].end -= n;
}
void Axis::reorder(std::vector<Id> ids) {
    if (ids.size() != size())
        throw std::logic_error(pk::tr("Ошибка сортировки."));
    project(std::move(ids));
}
void Axis::project(std::vector<Id> ids) {
    if (ids.size() > size() || ids.empty())
        throw std::logic_error(pk::tr("Ошибка диапазона."));
    Id n = ids.size();
    runs = {{n, 0, std::make_shared<const std::vector<Id>>(std::move(ids))}};
}
Id Axis::inverse(Id id) const {
    Id left = 0;
    for (auto& run : runs) {
        Id len = run.end - left;
        if (!run.permutation) {
            if (id >= run.start && id - run.start < len)
                return left + id - run.start;
        } else {
            auto a = run.permutation->begin() + run.start, b = a + len;
            auto found = std::find(a, b, id);
            if (found != b)
                return left + (found - a);
        }
        left = run.end;
    }
    return none;
}
std::vector<Id> Axis::reverseMap(Id n) const {
    std::vector<Id> out(n, none);
    Id left = 0;
    for (auto& run : runs) {
        for (Id p = left; p < run.end; p++) {
            Id i = run.start + (p - left);
            Id id = run.permutation ? (*run.permutation)[i] : i;
            if (id < n)
                out[id] = p;
        }
        left = run.end;
    }
    return out;
}

// IDs, not coordinates, address edits. One edit copies at most one page of
// the previous revision. Inserting a row never rewrites another cell.
const Patch *Edits::lookup(Id id) const {
    if (pages.empty())
        return nullptr;
    auto p = pages.find(id >> 8);
    if (p == pages.end())
        return nullptr;
    auto it = p->second->find(id);
    return it == p->second->end() ? nullptr : &it->second;
}
Patch& Edits::edit(Id id) {
    auto& p = pages[id >> 8];
    if (!p)
        p = std::make_shared<Page>();
    else if (p.use_count() != 1)
        p = std::make_shared<Page>(*p);
    return (*p)[id];
}
void Edits::each(const std::function<void(Id)>& cb) const {
    for (auto& [key, p] : pages)
        for (auto& [id, patch] : *p)
            cb(id);
}

Table::Table(std::shared_ptr<const Source> s)
    : source(std::move(s)), rows(std::max<Id>(1, source->records.size())), cols(std::max<Id>(1, source->width)),
      output(source->format) {}
Table Table::blank(Id h, Id w) {
    auto s = std::make_shared<Source>();
    s->width = std::max<Id>(w, 1);
    Table t(s);
    t.rows = Axis(std::max<Id>(h, 1));
    return t;
}
string Table::cell(Id r, Id c) const {
    Reader reader(*this);
    return string(reader.one(r, c).value_or(View{}));
}
void Table::put(Id r, Id c, Cell value) {
    if (r >= height() || c >= width())
        throw std::out_of_range(pk::tr("Ячейка вне таблицы."));
    if (value && value->find('\0') != string::npos)
        throw std::runtime_error(pk::tr("В ячейке есть нулевой байт. Удалите его перед вставкой."));
    edits.edit(rows[r])[cols[c]] = std::move(value);
    if (c == sortColumn)
        sortColumn = none;
}
void Table::addRows(Id p, Id n) {
    if (n > maxRows - height())
        throw std::runtime_error(pk::tr("Слишком много строк."));
    rows.insert(p, n);
    sortColumn = none;
}
void Table::addColumns(Id p, Id n, bool implicit) {
    if (n > maxColumns - width())
        throw std::runtime_error(pk::tr("Слишком много столбцов."));
    Id id = cols.insert(p, n);
    if (implicit)
        for (Id i = 0; i < n; ++i)
            virtualCols.insert(id + i);
    if (sortColumn != none && sortColumn >= p)
        sortColumn += n;
}
void Table::removeRows(Id p, Id n) {
    rows.erase(p, n);
    if (!height())
        addRows(0);
}
void Table::removeColumns(Id p, Id n) {
    cols.erase(p, n);
    if (sortColumn != none && sortColumn >= p)
        sortColumn = sortColumn >= p + n ? sortColumn - n : none;
    if (!width())
        addColumns(0);
}
void Table::shift(Id row, Id col, Id count, bool right) {
    if (!count || col >= width() || row >= height())
        return;
    Reader reader(*this);
    reader.select(row);
    Id end = reader.count();
    if (!right && col >= end)
        return;
    if (right && count > maxColumns - std::max(end, col))
        throw std::runtime_error(pk::tr("Слишком много столбцов."));
    std::vector<Cell> saved;
    for (Id c = col; c < end; ++c) {
        if (reader.present(c))
            saved.emplace_back(string(reader.value(c)));
        else
            saved.emplace_back(std::nullopt);
    }
    if (right) {
        Id needed = std::max(end, col) + count;
        if (needed > width())
            addColumns(width(), needed - width(), true);
        for (Id i = 0; i < count; ++i)
            put(row, col + i, string{});
        for (Id i = 0; i < saved.size(); ++i)
            put(row, col + count + i, std::move(saved[i]));
    } else {
        for (Id i = 0; i < saved.size(); ++i) {
            if (i + count < saved.size())
                put(row, col + i, std::move(saved[i + count]));
            else
                put(row, col + i, std::nullopt);
        }
    }
}
void Table::paste(Id row, Id col, const Table& from, const Cancel& cancel) {
    if (row > height() || col > width() || from.height() > maxRows - row || from.width() > maxColumns - col)
        throw std::runtime_error(pk::tr("Слишком большая область для вставки."));
    if (row + from.height() > height())
        addRows(height(), row + from.height() - height());
    if (col + from.width() > width())
        addColumns(width(), col + from.width() - width(), true);
    Reader rd(from);
    for (Id r = 0; r < from.height(); ++r) {
        if ((r & 1023) == 0)
            poll(cancel);
        rd.select(r);
        Id n = rd.count();
        for (Id c = 0; c < n; ++c)
            put(row + r, col + c, string(rd.value(c)));
    }
}
size_t Table::estimateBytes() const {
    return source->text.size() + source->records.size() * sizeof(Record);
}

void Reader::select(Id pos) {
    rowID = table.rows[pos];
    patch = table.edits.lookup(rowID);
    fields.clear();
    rawLine = {};
    if (rowID >= table.source->records.size())
        return;
    const auto& src = *table.source;
    auto& rec = src.records[rowID];
    rawLine = src.raw(rowID);
    fields.resize(rec.width);
    auto count = pk_fields(bytes(rawLine), rawLine.size(), src.format.separator, src.format.quote, fields.data(),
                           fields.size());
    if (count != fields.size()) {
        checkBlood();
        throw std::runtime_error(pk::tr("Ошибка разделения полей CSV."));
    }
}
bool Reader::original(Id col) const {
    Id id = table.cols[col];
    return id < fields.size() && (!patch || !patch->contains(id));
}
View Reader::raw(Id col) const {
    Id id = table.cols[col];
    if (id >= fields.size())
        return {};
    auto f = fields[id];
    return rawLine.substr(f.start, f.finish - f.start);
}
bool Reader::present(Id col) const {
    Id id = table.cols[col];
    if (id == none || rowID == none)
        return false;
    if (patch) {
        auto it = patch->find(id);
        if (it != patch->end())
            return it->second.has_value();
    }
    if (table.virtualCols.contains(id))
        return false;
    return id < fields.size() || id >= table.source->width || rowID >= table.source->records.size();
}
Id Reader::count() const {
    if (!patch && table.width() == table.source->width && table.cols.identity() && table.virtualCols.empty() &&
        rowID < table.source->records.size())
        return fields.size();
    Id n = table.width();
    while (n > 1 && !present(n - 1))
        --n;
    return n;
}
View Reader::value(Id col) {
    Id id = table.cols[col];
    if (patch) {
        auto it = patch->find(id);
        if (it != patch->end())
            return it->second ? View(*it->second) : View{};
    }
    return decoded(raw(col));
}
std::optional<View> Reader::one(Id pos, Id col) {
    Id row = table.rows[pos], id = table.cols[col];
    if (row == none || id == none)
        return {};
    if (auto edits = table.edits.lookup(row)) {
        auto item = edits->find(id);
        if (item != edits->end()) {
            if (!item->second)
                return {};
            return View(*item->second);
        }
    }
    const auto& src = *table.source;
    if (table.virtualCols.contains(id))
        return {};
    if (id >= src.width || row >= src.records.size())
        return View{};
    if (id >= src.records[row].width)
        return {};
    auto line = src.raw(row);
    auto packed = pk_field(bytes(line), line.size(), src.format.separator, src.format.quote, id);
    size_t begin = packed >> 32, end = packed & UINT32_MAX;
    if (begin > end || end > line.size()) {
        checkBlood();
        throw std::runtime_error(pk::tr("Не удалось определить границы поля."));
    }
    return decoded(line.substr(begin, end - begin));
}
View Reader::decoded(View v) {
    char q = table.source->format.quote;
    if (q && v.size() >= 2 && v.front() == q && v.back() == q) {
        v.remove_prefix(1);
        v.remove_suffix(1);
        auto p = v.find(q);
        if (p != View::npos) {
            scratch.assign(v.substr(0, p));
            for (; p < v.size(); ++p) {
                scratch.push_back(v[p]);
                if (v[p] == q && p + 1 < v.size() && v[p + 1] == q)
                    ++p;
            }
            return scratch;
        }
    }
    return v;
}
string columnName(Id col) {
    string s;
    uint64_t n = uint64_t(col) + 1;
    while (n) {
        n--;
        s.push_back('A' + n % 26);
        n /= 26;
    }
    std::reverse(s.begin(), s.end());
    return s;
}
std::optional<Id> columnIndex(View letters) {
    if (letters.empty())
        return {};
    uint64_t n = 0;
    for (unsigned char c : letters) {
        if (c >= 'a' && c <= 'z')
            c -= 32;
        if (c < 'A' || c > 'Z')
            return {};
        n = n * 26 + c - 'A' + 1;
        if (n > maxColumns)
            return {};
    }
    return static_cast<Id>(n - 1);
}
} // namespace pk
