#include "Studio.hpp"

namespace pk::studio {
namespace {
struct Key {
    bool noCase, noSpace, empties;
    explicit Key(const Rule& rule)
        : noCase(rule.flag("ignoreCase")), noSpace(rule.flag("ignoreSpace")), empties(rule.flag("includeBlank")) {}
    bool operator()(Reader& rd, Id row, const Fields& cols, string& key, size_t start = 0) const {
        key.clear();
        if (cols.size() == start)
            return true;
        if (cols.size() > start + 1)
            rd.select(row);
        for (size_t i = start; i < cols.size(); ++i) {
            auto v = cols.size() == start + 1 ? rd.one(row, cols[i]).value_or(View{}) : rd.value(cols[i]);
            if (!empties && blank(v))
                return false;
            auto part = normalizeKey(v, noCase, noSpace);
            if (cols.size() == start + 1)
                key = std::move(part);
            else {
                // Length prefixes make composite keys independent of the CSV
                // separator and any punctuation present in the fields.
                uint64_t size = part.size();
                key.append(reinterpret_cast<const char *>(&size), sizeof(size));
                key += part;
            }
        }
        return true;
    }
};
static Id completeness(Reader& rd, Id r) {
    rd.select(r);
    Id count = 0, width = rd.count();
    for (Id c = 0; c < width; ++c)
        count += !blank(rd.value(c));
    return count;
}
struct CopyFields {
    std::vector<std::pair<Id, Id>> map;
    bool skipEmpty, onlyBlank;
    explicit CopyFields(Plan& p, const Rule& rule)
        : skipEmpty(rule.flag("skipEmpty")), onlyBlank(rule.flag("onlyBlank")) {
        if (rule.rightColumns.empty())
            return;
        auto& t = *p.base;
        for (size_t i = 0; i < rule.columns.size(); ++i) {
            Id dest = rule.columns[i], source = rule.rightColumns[i];
            if (dest == none) {
                dest = Id(t.width() + p.added.size());
                auto name = p.refHeader ? p.ref->cell(0, source) : string();
                p.added.push_back(name.empty() ? pk::tr("Данные ") + columnName(source) : name);
            }
            map.emplace_back(dest, source);
        }
    }
    void copy(Plan& p, Reader& a, Reader& b, Id r, Id other) const {
        auto d = p.at(r, other);
        auto skipped = p.skippedEmpty;
        a.select(r);
        b.select(other);
        for (auto [dest, source] : map) {
            if (!b.present(source))
                continue;
            auto value = b.value(source);
            if (blank(value)) {
                ++p.emptyInputs;
                if (skipEmpty) {
                    ++p.skippedEmpty;
                    continue;
                }
            }
            if (dest < p.base->width()) {
                auto before = a.value(dest);
                if (value == before || (onlyBlank && !blank(before)))
                    continue;
            }
            p.put(d, dest, value);
        }
        p.finish(d, d.count ? Kind::Change : Kind::Match,
                 p.skippedEmpty != skipped ? pk::tr("Пропущено пустое значение") : "");
    }
};
} // namespace

void group(Plan& p, const Rule& rule, const Cancel& stop) {
    auto& t = *p.base;
    Key key(rule);
    string text;
    Reader rd(t);
    struct Chain {
        Id first, last;
    };
    std::unordered_map<string, Chain> index;
    index.reserve(std::min<size_t>(p.matched.size(), 1'000'000));
    Fields next(p.matched.size(), none);
    for (Id j = 0; j < p.matched.size(); ++j) {
        if (!(j & 1023))
            poll(stop);
        Id r = p.matched[j];
        if (!key(rd, r, rule.keys, text)) {
            p.problem(r, pk::tr("Пустой ключ"));
            continue;
        }
        auto [it, ok] = index.try_emplace(std::move(text), Chain{j, j});
        if (!ok) {
            next[it->second.last] = j;
            it->second.last = j;
        }
    }
    auto style = rule.get("style", "first");
    bool merge = rule.flag("merge"), combine = merge && rule.flag("combine");
    if (style == "latest" && rule.order >= t.width())
        throw std::runtime_error(pk::tr("Выберите столбец даты."));
    std::unordered_map<Id, size_t> preferred;
    for (size_t j = 0; j < rule.preferred.size(); ++j)
        preferred[rule.preferred[j]] = j + 1;
    string joiner = rule.get("extra", " / ");
    p.canExclude = !merge;
    Fields group;
    size_t i = 0;
    for (auto& [_, chain] : index) {
        if (!(i++ & 2047))
            poll(stop);
        if (chain.first == chain.last)
            continue;
        ++p.groupCount;
        group.clear();
        Id keep = none, most = 0, manual = none;
        size_t priority = 0;
        bool invalidDate = false;
        double latest = -std::numeric_limits<double>::infinity();
        for (Id j = chain.first; j != none; j = next[j]) {
            if (!(group.size() & 1023))
                poll(stop);
            Id r = p.matched[j];
            group.push_back(r);
            if (auto it = preferred.find(r); it != preferred.end() && it->second > priority) {
                manual = r;
                priority = it->second;
            }
            if (style == "latest") {
                Moment m;
                if (!timestamp(rd.one(r, rule.order).value_or(View{}), m, rule.flag("monthFirst")))
                    invalidDate = true;
                else if (m.seconds >= latest) {
                    latest = m.seconds;
                    keep = r;
                }
                continue;
            }
            Id score = style == "complete" ? completeness(rd, r) : 0;
            if (keep == none || style == "last" || score > most) {
                keep = r;
                most = score;
            }
        }
        if (manual != none)
            keep = manual;
        else if (invalidDate) {
            for (Id r : group)
                p.problem(r, pk::tr("Есть неверная дата. Выберите строку вручную"), Kind::Conflict, group.front());
            continue;
        }
        Delta d = p.at(keep, keep);
        if (merge) {
            rd.select(keep);
            std::vector<string> values(t.width());
            std::vector<std::unordered_set<string>> unique(combine ? t.width() : 0);
            std::unordered_set<Id> keys(rule.keys.begin(), rule.keys.end());
            for (Id c = 0; c < t.width(); ++c) {
                values[c] = rd.value(c);
                if (combine && !blank(values[c]))
                    unique[c].insert(values[c]);
            }
            for (Id r : group)
                if (r != keep) {
                    poll(stop);
                    rd.select(r);
                    for (Id c = 0; c < t.width(); ++c) {
                        if (keys.contains(c))
                            continue;
                        auto v = rd.value(c);
                        if (blank(v))
                            continue;
                        if (combine && !unique[c].insert(string(v)).second)
                            continue;
                        auto& value = values[c];
                        if (blank(value))
                            value = v;
                        else if (combine) {
                            value += joiner;
                            value += v;
                        }
                    }
                }
            rd.select(keep);
            for (Id c = 0; c < t.width(); ++c)
                if (values[c] != rd.value(c))
                    p.put(d, c, values[c]);
        }
        p.finish(d, d.count ? Kind::Change : Kind::Keep,
                 d.count ? pk::tr("Объединены данные") : pk::tr("Основная строка"));
        for (Id r : group)
            if (r != keep)
                p.problem(r, pk::tr("Повтор ключа"), Kind::Remove, keep);
    }
    p.hint = pk::tr("Групп повторов — ") + std::to_string(p.groupCount) + ". ";
    p.hint += merge ? pk::tr("Строки объединяются в пределах одного ключа.")
                    : pk::tr("Отмеченные повторы можно исключить из удаления.");
}
void compare(Plan& p, const Rule& rule, const Cancel& stop) {
    auto& a = *p.base;
    auto& b = *p.ref;
    Key key(rule);
    string text;
    Reader left(a), right(b);
    CopyFields map(p, rule);
    auto conflicts = rule.get("conflicts", "skip");
    struct Pair {
        Id left = none, right = none;
        bool a = false, b = false;
    };
    std::unordered_map<string, Pair> index;
    index.reserve(std::min<size_t>(b.height(), 1'000'000));
    for (Id s = p.refHeader; s < b.height(); ++s) {
        if (!(s & 1023))
            poll(stop);
        if (!key(right, s, rule.rightKeys, text)) {
            p.problem(none, pk::tr("Пустой ключ во втором файле"), Kind::Conflict, s);
            continue;
        }
        auto& entry = index[std::move(text)];
        if (entry.right != none) {
            ++p.repeatedKeys;
            if (conflicts == "first" || conflicts == "last") {
                if (conflicts == "last")
                    entry.right = s;
                continue;
            }
            if (!entry.b)
                p.problem(none, pk::tr("Повтор ключа во втором файле"), Kind::Conflict, entry.right);
            p.problem(none, pk::tr("Повтор ключа во втором файле"), Kind::Conflict, s);
            entry.b = true;
        } else
            entry.right = s;
    }
    for (Id r : p.matched) {
        if (!(r & 1023))
            poll(stop);
        if (!key(left, r, rule.keys, text)) {
            p.problem(r, pk::tr("Пустой ключ"));
            continue;
        }
        auto& entry = index[std::move(text)];
        if (entry.left != none) {
            if (!entry.a)
                p.problem(entry.left, pk::tr("Повтор ключа в текущей таблице"), Kind::Conflict, entry.right);
            p.problem(r, pk::tr("Повтор ключа в текущей таблице"), Kind::Conflict, entry.right);
            entry.a = true;
        } else
            entry.left = r;
    }
    size_t counter = 0;
    Fields extra;
    for (auto& [_, entry] : index) {
        if (!(counter++ & 1023))
            poll(stop);
        if (entry.a)
            continue;
        auto r = entry.left, s = entry.right;
        if (entry.b) {
            if (r != none)
                p.problem(r, pk::tr("Несколько строк с таким ключом во втором файле"), Kind::Conflict, s);
        } else if (r == none)
            extra.push_back(s);
        else if (s == none)
            p.problem(r, pk::tr("Нет во втором файле"), Kind::Missing);
        else
            map.copy(p, left, right, r, s);
    }
    std::sort(extra.begin(), extra.end());
    for (Id s : extra)
        p.problem(none, pk::tr("Нет в выбранных строках"), Kind::Extra, s);
    p.hint =
        conflicts == "first" ? pk::tr("Если ключ повторяется во втором файле, берём первую строку.")
        : conflicts == "last"
            ? pk::tr("Если ключ повторяется во втором файле, берём последнюю строку.")
            : pk::tr("Обновляются только однозначные совпадения. Повторяющиеся ключи отмечены как конфликты.");
}
void sync(Plan& p, const Rule& rule, const Cancel& stop) {
    auto& a = *p.base;
    auto& b = *p.ref;
    Key key(rule);
    Reader left(a), right(b);
    CopyFields map(p, rule);
    double tolerance = rule.numeric("tolerance", 250) / 1000., offset = rule.numeric("offset", 0);
    if (tolerance < 0)
        throw std::runtime_error(pk::tr("Допуск не может быть отрицательным."));
    struct Sample {
        double time;
        Id row;
    };
    std::unordered_map<string, std::vector<Sample>> index;
    string text;
    Moment m;
    for (Id s = p.refHeader; s < b.height(); ++s) {
        if (!(s & 1023))
            poll(stop);
        if (!key(right, s, rule.rightKeys, text, 1) ||
            !timestamp(right.one(s, rule.rightKeys.front()).value_or(View{}), m)) {
            p.problem(none, pk::tr("Проверьте время или ключ второго файла"), Kind::Conflict, s);
            continue;
        }
        index[text].push_back({m.seconds + offset, s});
    }
    for (auto& [_, samples] : index) {
        poll(stop);
        std::sort(samples.begin(), samples.end(), [](auto& a, auto& b) { return a.time < b.time; });
    }
    for (Id r : p.matched) {
        if (!(r & 1023))
            poll(stop);
        if (!key(left, r, rule.keys, text, 1) || !timestamp(left.one(r, rule.keys.front()).value_or(View{}), m)) {
            p.problem(r, pk::tr("Проверьте время или ключ"));
            continue;
        }
        auto it = index.find(text);
        if (it == index.end()) {
            p.problem(r, pk::tr("Нет подходящей группы"), Kind::Missing);
            continue;
        }
        auto& v = it->second;
        auto found = std::lower_bound(v.begin(), v.end(), m.seconds, [](auto& a, double b) { return a.time < b; });
        if (found != v.begin() && (found == v.end() || m.seconds - (found - 1)->time <= found->time - m.seconds))
            --found;
        if (found == v.end() || std::abs(found->time - m.seconds) > tolerance + 0.0000005) {
            p.problem(r, pk::tr("Нет записи в пределах допуска"), Kind::Missing);
            continue;
        }
        if ((found != v.begin() && (found - 1)->time == found->time) ||
            (found + 1 != v.end() && (found + 1)->time == found->time)) {
            p.problem(r, pk::tr("Повтор времени во втором файле"), Kind::Conflict, found->row);
            continue;
        }
        map.copy(p, left, right, r, found->row);
    }
    p.hint = pk::tr("Берём ближайшую отметку в пределах допуска. При равном расстоянии выбираем более раннюю.");
}
} // namespace pk::studio
