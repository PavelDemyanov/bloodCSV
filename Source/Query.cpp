#include "Table.hpp"
#include <unicode/uchar.h>
#include <unicode/utf8.h>
#include <unicode/ustring.h>
#include <unicode/uregex.h>
#include <array>
#include <cmath>
#include <numeric>
#include <xlocale.h>
#include <cstring>

namespace pk {
namespace {
using Wide = std::vector<UChar>;
void asWide(View s, Wide& out) {
    if (s.size() > INT32_MAX - 1)
        throw std::runtime_error(pk::tr("Слишком длинный текст для регулярного выражения."));
    out.resize(s.size() + 1);
    UErrorCode err = U_ZERO_ERROR;
    int32_t n = 0;
    u_strFromUTF8(out.data(), out.size(), &n, s.empty() ? "" : s.data(), s.size(), &err);
    if (U_FAILURE(err))
        throw std::runtime_error(pk::tr("Не удалось прочитать текст для поиска."));
    out.resize(n + 1);
    out[n] = 0;
}
string asText(const UChar *s, int32_t count) {
    string out(count * 3ull + 1, '\0');
    int32_t n = 0;
    UErrorCode err = U_ZERO_ERROR;
    u_strToUTF8(out.data(), out.size(), &n, s, count, &err);
    if (U_FAILURE(err))
        throw std::runtime_error(pk::tr("Некорректный результат замены."));
    out.resize(n);
    return out;
}
static void utf8append(string& result, UChar32 c) {
    uint8_t buf[4];
    int i = 0;
    U8_APPEND_UNSAFE(buf, i, c);
    result.append(reinterpret_cast<const char *>(buf), i);
}
static string folded(View text) {
    string s;
    s.reserve(text.size());
    const uint8_t *d = bytes(text);
    size_t i = 0;
    while (i < text.size()) {
        UChar32 c;
        U8_NEXT(d, i, text.size(), c);
        if (c < 0)
            c = 0xfffd;
        utf8append(s, u_foldCase(c, U_FOLD_CASE_DEFAULT));
    }
    return s;
}
struct Match {
    Query q;
    string lo, hi;
    std::unique_ptr<URegularExpression, decltype(&uregex_close)> rx{nullptr, uregex_close};
    Wide text, wideReplacement, changed;
    explicit Match(const Query& query) : q(query) {
        if (!q.regex) {
            if (q.sensitive) {
                lo = hi = q.text;
                return;
            }
            auto d = bytes(q.text);
            size_t i = 0;
            while (i < q.text.size()) {
                UChar32 c;
                U8_NEXT(d, i, q.text.size(), c);
                if (c < 0 || (c >= 128 && !(c >= 0x410 && c <= 0x44f) && c != 0x401 && c != 0x451)) {
                    lo.clear();
                    hi.clear();
                    break;
                }
                utf8append(lo, u_tolower(c));
                utf8append(hi, u_toupper(c));
            }
            if (!lo.empty() && lo.size() == hi.size())
                return;
        }
        Wide expr;
        asWide(q.regex && q.whole ? "\\A(?:" + q.text + ")\\z" : q.text, expr);
        UParseError parse{};
        UErrorCode err = U_ZERO_ERROR;
        uint32_t flags = (q.sensitive ? 0 : UREGEX_CASE_INSENSITIVE) | (q.regex ? 0 : UREGEX_LITERAL);
        rx.reset(uregex_open(expr.data(), (int32_t)expr.size() - 1, flags, &parse, &err));
        if (U_FAILURE(err) || !rx)
            throw std::runtime_error(pk::tr("Проверьте регулярное выражение около позиции ") +
                                     std::to_string(std::max(1, parse.offset)) + ".");
        uregex_setTimeLimit(rx.get(), 100, &err);
        uregex_setStackLimit(rx.get(), 2 << 20, &err);
    }
    size_t find(View value, size_t offset = 0) const {
        auto n = pk_find(bytes(value), value.size(), offset, bytes(lo), lo.size(), bytes(hi), hi.size());
        checkBlood();
        return n;
    }
    bool matches(View value) {
        if (!rx) {
            if (lo.empty() || value.size() < lo.size() || (q.whole && value.size() != lo.size()))
                return false;
            return find(value) < value.size();
        }
        UErrorCode err = U_ZERO_ERROR;
        asWide(value, text);
        uregex_setText(rx.get(), text.data(), (int32_t)text.size() - 1, &err);
        auto ok = q.whole ? uregex_matches(rx.get(), 0, &err) : uregex_find(rx.get(), 0, &err);
        if (U_FAILURE(err))
            throw std::runtime_error(pk::tr("Регулярное выражение слишком сложное. Упростите условие."));
        return ok;
    }
    string substitute(View v, View replacement) {
        if (!rx) {
            if (lo.empty() || (q.whole && v.size() != lo.size()))
                return string(v);
            string out;
            size_t from = 0;
            while (from < v.size()) {
                auto p = find(v, from);
                if (p >= v.size())
                    break;
                out.append(v.substr(from, p - from));
                out.append(replacement);
                from = p + lo.size();
            }
            out.append(v.substr(from));
            return out;
        }
        if (!matches(v))
            return string(v);
        string sub;
        if (!q.regex) {
            for (char ch : replacement) {
                if (ch == '$' || ch == '\\')
                    sub += '\\';
                sub += ch;
            }
            replacement = sub;
        }
        asWide(replacement, wideReplacement);
        changed.resize(text.size() + wideReplacement.size() + 32);
        for (;;) {
            UErrorCode err = U_ZERO_ERROR;
            int32_t count =
                uregex_replaceAll(rx.get(), wideReplacement.data(), (int32_t)wideReplacement.size() - 1,
                                  changed.data(), changed.size(), &err);
            if (err == U_BUFFER_OVERFLOW_ERROR && count > 0) {
                changed.resize(size_t(count) + 1);
                continue;
            }
            if (U_FAILURE(err))
                throw std::runtime_error(pk::tr("Проверьте текст замены и номера групп ($1, $2…)."));
            return asText(changed.data(), count);
        }
    }
};
} // namespace

std::function<bool(View)> predicate(const Query& q) {
    auto plan = std::make_shared<Match>(q);
    return [plan](View v) { return plan->matches(v); };
}
std::function<string(View)> substitution(const Query& q, string replacement) {
    auto plan = std::make_shared<Match>(q);
    return [plan, replacement = std::move(replacement)](View v) { return plan->substitute(v, replacement); };
}

std::vector<Id> matchingValues(const Distribution& values, View needle, const Cancel& cancel) {
    std::vector<Id> rows;
    rows.reserve(values.items.size());
    if (needle.empty()) {
        rows.resize(values.items.size());
        std::iota(rows.begin(), rows.end(), 0);
        return rows;
    }
    Match match(Query{string(needle)});
    for (Id i = 0; i < values.items.size(); ++i) {
        if ((i & 511) == 0)
            poll(cancel);
        if (match.matches(values.items[i].text))
            rows.push_back(i);
    }
    return rows;
}

Results search(const Table& table, const Query& q, const Cancel& cancel, const std::vector<Id> *visible) {
    Results result;
    result.query = q;
    if (q.text.empty() || q.firstRow >= table.height() || (q.column != none && q.column >= table.width()))
        return result;
    Match plan(q);
    auto& src = *table.source;
    auto& found = result.cells;
    auto one = [&](Reader& rd, Id row) {
        if (row < q.firstRow || row >= table.height())
            return;
        if (q.column != none) {
            auto field = rd.one(row, q.column);
            if (field && plan.matches(*field))
                found.push_back(addr(row, q.column));
            return;
        }
        rd.select(row);
        Id end = rd.count();
        for (Id c = 0; c < end; ++c) {
            if (rd.present(c) && plan.matches(rd.value(c)))
                found.push_back(addr(row, c));
        }
    };
    Reader rd(table);
    const bool direct = !plan.rx && (!src.format.quote || q.text.find(char(src.format.quote)) == string::npos);
    // Small selections avoid scanning the whole file. For dense results, keep
    // the vectorized scanner and discard hidden matches before storing them.
    std::vector<bool> allowed;
    if (visible && (!direct || visible->size() < 2048 || visible->size() < table.height() / 24)) {
        size_t i = 0;
        for (Id r : *visible) {
            if (!(i++ & 255))
                poll(cancel);
            one(rd, r);
        }
    } else if (direct) {
        if (visible) {
            allowed.resize(table.height());
            size_t i = 0;
            for (Id r : *visible) {
                if (!(i++ & 65535))
                    poll(cancel);
                if (r < table.height())
                    allowed[r] = true;
            }
        }
        Id col = q.column == none ? none : table.cols[q.column];
        const bool sameRows = table.rows.identity(), sameCols = table.cols.identity();
        std::vector<Id> rowMap, colMap;
        if (!sameRows)
            rowMap = table.rows.reverseMap(src.records.size());
        if (!sameCols)
            colMap = table.cols.reverseMap(src.width);
        auto bufSize = std::max<size_t>(src.width, std::min<size_t>(131072, src.records.size() * 2 + 256));
        std::vector<uint64_t> buf(bufSize);
        Id start = 0;
        while (start < src.records.size() && (col == none || col < src.width)) {
            poll(cancel);
            auto count = std::min<size_t>(32768, src.records.size() - start);
            uint64_t consumed = 0;
            auto n = pk_search(bytes(src.text), src.text.size(), src.records.data() + start, count,
                               src.format.separator, src.format.quote, bytes(plan.lo), plan.lo.size(),
                               bytes(plan.hi), plan.hi.size(), q.whole, col, buf.data(), buf.size(), &consumed);
            checkBlood();
            if (consumed == 0 || consumed > count || n > buf.size())
                throw std::runtime_error(pk::tr("Не удалось выполнить поиск."));
            for (size_t i = 0; i < n; ++i) {
                Id original = rowOf(buf[i]) + start, c = colOf(buf[i]);
                if (original >= src.records.size() || c >= src.width)
                    throw std::runtime_error(pk::tr("Неверный адрес ячейки."));
                Id row = sameRows ? original : rowMap[original];
                if (row == none || row < q.firstRow || (visible && !allowed[row]))
                    continue;
                if (!sameCols)
                    c = colMap[c];
                if (c != none && !table.edits.lookup(original))
                    found.push_back(addr(row, c));
            }
            start += consumed;
        }
        if (!table.edits.empty()) {
            if (sameRows)
                table.edits.each([&](Id id) {
                    poll(cancel);
                    if (!visible || (id < table.height() && allowed[id]))
                        one(rd, id);
                });
            else
                for (Id r = q.firstRow; r < table.height(); r++) {
                    if ((r & 8191) == 0)
                        poll(cancel);
                    if ((!visible || allowed[r]) && table.edits.lookup(table.rows[r]))
                        one(rd, r);
                }
        }
        if (!std::is_sorted(found.begin(), found.end()))
            std::sort(found.begin(), found.end());
    } else {
        for (Id r = q.firstRow; r < table.height(); ++r) {
            if ((r & 255) == 0)
                poll(cancel);
            one(rd, r);
        }
    }
    poll(cancel);
    result.rows.reserve(std::min<size_t>(found.size(), table.height()));
    size_t i = 0;
    for (auto key : found) {
        if (!(i++ & 65535))
            poll(cancel);
        Id row = rowOf(key);
        if (result.rows.empty() || result.rows.back() != row)
            result.rows.push_back(row);
    }
    return result;
}

string replaceValue(const Query& q, View v, View replacement) {
    Match m(q);
    return m.substitute(v, replacement);
}

Table replace(const Table& t, const Results& matches, View replacement, const Cancel& cancel) {
    Match plan(matches.query);
    Reader rd(t);
    const auto& hits = matches.cells;
    if (hits.size() <= 12000) {
        Table out = t;
        Id previous = none;
        for (auto hit : hits) {
            Id row = rowOf(hit), col = colOf(hit);
            if (row != previous) {
                poll(cancel);
                rd.select(row);
                previous = row;
            }
            out.put(row, col, plan.substitute(rd.value(col), replacement));
        }
        return out;
    }
    // A broad replacement becomes one compact new immutable snapshot,
    // instead of millions of heap-allocated patch nodes.
    auto& src = *t.source;
    Format f = src.format;
    if (!f.quote)
        f.quote = f.separator == '"' ? '\'' : '"';
    bool canReuse = src.format.quote == f.quote && t.cols.identity() && t.width() == src.width;
    string data;
    data.reserve(src.text.size());
    size_t k = 0;
    for (Id r = 0; r < t.height(); ++r) {
        if ((r & 1023) == 0)
            poll(cancel);
        Id id = t.rows[r];
        bool hit = k < hits.size() && rowOf(hits[k]) == r;
        if (!hit && canReuse && id < src.records.size() && !t.edits.lookup(id) &&
            !(data.empty() && src.raw(id).starts_with("\xef\xbb\xbf")))
            data += src.raw(id);
        else {
            rd.select(r);
            Id n = rd.count();
            for (Id c = 0; c < n; ++c) {
                if (c)
                    data += char(f.separator);
                if (k < hits.size() && hits[k] == addr(r, c)) {
                    string sub = plan.substitute(rd.value(c), replacement);
                    appendEncoded(data, sub, f, data.empty() && sub.starts_with("\xef\xbb\xbf"));
                    ++k;
                } else if (src.format.quote == f.quote && rd.original(c) &&
                           !(data.empty() && rd.raw(c).starts_with("\xef\xbb\xbf")))
                    data += rd.raw(c);
                else {
                    auto v = rd.value(c);
                    appendEncoded(data, v, f, data.empty() && v.starts_with("\xef\xbb\xbf"));
                }
            }
        }
        auto old = src.originalBreak(id);
        if (!old.empty())
            data += old;
        else
            data += newline(f.line);
    }
    if (k != hits.size())
        throw std::runtime_error(pk::tr("Таблица изменилась во время замены."));
    Table out(parse(std::move(data), {Encoding::UTF8, f.separator, f.quote, 0, false}, cancel));
    out.output = t.output;
    out.normalizeLines = t.normalizeLines;
    if (out.height() != t.height() || out.width() > t.width())
        throw std::runtime_error(pk::tr("Нарушена структура CSV. Замена отменена."));
    if (out.width() < t.width())
        out.addColumns(out.width(), t.width() - out.width(), true);
    return out;
}

bool number(View v, double& result) {
    while (!v.empty() && (v.front() == ' ' || v.front() == '\t'))
        v.remove_prefix(1);
    while (!v.empty() && (v.back() == ' ' || v.back() == '\t'))
        v.remove_suffix(1);
    if (v.empty() || v.size() > 100)
        return false;
    char buffer[104];
    char *p = buffer;
    if (v.front() == '+')
        v.remove_prefix(1);
    for (char ch : v) {
        if (ch == ',')
            ch = '.';
        else if ((ch < '0' || ch > '9') && ch != '-' && ch != '.' && ch != 'e' && ch != 'E' && ch != '+')
            return false;
        *p++ = ch;
    }
    *p = 0;
    static locale_t posix = newlocale(LC_NUMERIC_MASK, "C", nullptr);
    char *end = nullptr;
    result = strtod_l(buffer, &end, posix);
    return p != buffer && end == p && std::isfinite(result);
}
Table sorted(const Table& t, Id column, bool ascending, Id firstRow, const Cancel& cancel) {
    if (column >= t.width() || firstRow >= t.height())
        return t;
    struct Key {
        Id id;
        uint8_t type;
        double number;
        string text;
    };
    std::vector<Key> keys;
    keys.reserve(t.height() - firstRow);
    Reader rd(t);
    for (Id r = firstRow; r < t.height(); r++) {
        if ((r & 2047) == 0)
            poll(cancel);
        View v = rd.one(r, column).value_or(View{});
        Key key{t.rows[r], 0, 0, {}};
        if (v.empty())
            key.type = 2;
        else if (!number(v, key.number)) {
            key.type = 1;
            if (v.size() == 10 && v[2] == '.' && v[5] == '.')
                key.text = string(v.substr(6, 4)) + string(v.substr(3, 2)) + string(v.substr(0, 2));
            else
                key.text = folded(v);
        }
        keys.push_back(std::move(key));
    }
    size_t steps = 0;
    std::stable_sort(keys.begin(), keys.end(), [&](const Key& a, const Key& b) {
        if ((++steps & 65535) == 0)
            poll(cancel);
        if (a.type != b.type) {
            if (a.type == 2 || b.type == 2)
                return b.type == 2;
            return ascending ? a.type < b.type : a.type > b.type;
        }
        if (a.type == 0)
            return ascending ? a.number < b.number : a.number > b.number;
        return ascending ? a.text < b.text : a.text > b.text;
    });
    std::vector<Id> ids;
    ids.reserve(t.height());
    for (Id r = 0; r < firstRow; r++)
        ids.push_back(t.rows[r]);
    for (auto& k : keys)
        ids.push_back(k.id);
    Table out = t;
    out.rows.reorder(std::move(ids));
    out.sortColumn = column;
    out.ascending = ascending;
    return out;
}
} // namespace pk
