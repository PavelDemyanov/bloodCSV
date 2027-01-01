#include "Studio.hpp"

namespace pk::studio {
Condition quickCondition(Id col, View text) {
    Condition c;
    c.col = col;
    c.op = "contains";
    static const std::pair<View, View> operators[] = {{">=", "gte"}, {"<=", "lte"}, {"!=", "ne"}, {"<>", "ne"},
                                                      {"≥", "gte"},  {"≤", "lte"},  {"≠", "ne"},  {">", "gt"},
                                                      {"<", "lt"},   {"=", "eq"}};
    for (auto [prefix, id] : operators) {
        if (text.starts_with(prefix)) {
            c.op = id;
            text.remove_prefix(prefix.size());
            while (text.starts_with(' '))
                text.remove_prefix(1);
            break;
        }
    }
    c.value = string(text);
    return c;
}

std::function<bool(View)> conditionTest(const Condition& c) {
    auto op = c.op;
    if (op == "in") {
        if (c.choices.empty())
            throw std::runtime_error(pk::tr("Выберите значение."));
        return [s = c.choices](View v) { return s.contains(v); };
    }
    if (op == "empty")
        return [](View v) { return blank(v); };
    if (op == "full")
        return [](View v) { return !blank(v); };
    if (op == "number" || op == "badNumber")
        return [op](View v) {
            Numeric n;
            return op == "number" ? decimal(v, n) : (!blank(v) && !decimal(v, n));
        };
    if (op == "date" || op == "badDate")
        return [op](View v) {
            Moment d;
            bool date = timestamp(v, d) && d.kind >= Moment::DayFirst;
            return op == "date" ? date : (!blank(v) && !date);
        };
    if (op == "eq" || op == "ne" || op == "contains" || op == "excludes" || op == "regex" || op == "notRegex") {
        if (c.value.empty()) {
            if (op == "eq" || op == "ne")
                return [op](View v) { return v.empty() == (op == "eq"); };
            throw std::runtime_error(pk::tr("Задайте значение для фильтра."));
        }
        auto test = predicate({c.value, c.sensitive, op == "eq" || op == "ne", op == "regex" || op == "notRegex"});
        return [test = std::move(test), invert = op == "ne" || op == "excludes" || op == "notRegex"](View v) {
            return test(v) != invert;
        };
    }
    if (op == "starts" || op == "ends") {
        if (c.value.empty())
            throw std::runtime_error(pk::tr("Введите начало или конец строки."));
        return [op, sensitive = c.sensitive, s = normalizeKey(c.value, !c.sensitive, false)](View v) {
            string folded;
            if (!sensitive) {
                folded = changeCase(v, "fold");
                v = folded;
            }
            return op == "starts" ? v.starts_with(s) : v.ends_with(s);
        };
    }
    if (op == "gt" || op == "gte" || op == "lt" || op == "lte" || op == "numeric" || op == "before" ||
        op == "after") {
        bool dateOnly = op == "before" || op == "after";
        Numeric n;
        Moment tm;
        bool asNumber = !dateOnly && decimal(c.value, n);
        if (!asNumber && !timestamp(c.value, tm))
            throw std::runtime_error(dateOnly ? pk::tr("Введите дату или время.")
                                              : pk::tr("Для сравнения введите число, дату или время."));
        return [asNumber, op, b = asNumber ? n.value : tm.seconds](View v) {
            double a;
            if (asNumber) {
                Numeric x;
                if (!decimal(v, x))
                    return false;
                a = x.value;
            } else {
                Moment m;
                if (!timestamp(v, m))
                    return false;
                a = m.seconds;
            }
            if (op == "numeric")
                return a == b;
            if (op == "gt" || op == "after")
                return a > b;
            if (op == "gte")
                return a >= b;
            if (op == "lt" || op == "before")
                return a < b;
            return a <= b;
        };
    }
    throw std::runtime_error(pk::tr("Неизвестный тип условия."));
}

Fields selectRows(const Table& t, const Scope& s, const Rule& rule, const Cancel& stop) {
    poll(stop);
    Fields rows;
    Id first = s.first(), end = std::min(s.end, t.height());
    std::vector<std::pair<Id, std::function<bool(View)>>> tests;
    for (const auto& c : rule.conditions) {
        if (c.col >= t.width())
            throw std::runtime_error(pk::tr("Не найден столбец для условия."));
        tests.emplace_back(c.col, conditionTest(c));
    }
    if (first >= end)
        return rows;
    rows.reserve(std::min<size_t>(s.visible ? s.visible->rows.size() : end - first, 4'000'000));
    Reader rd(t);
    size_t index = 0;
    auto visit = [&](Id r) {
        if ((index++ & 1023) == 0)
            poll(stop);
        if (r < first || r >= end)
            return;
        if (tests.size() == 1) {
            auto& [col, test] = tests.front();
            if (!test(rd.one(r, col).value_or(View{})))
                return;
        } else if (!tests.empty()) {
            rd.select(r);
            bool match = !rule.any;
            for (auto& [col, test] : tests) {
                if (test(rd.value(col)) == rule.any) {
                    match = rule.any;
                    break;
                }
            }
            if (!match)
                return;
        }
        rows.push_back(r);
    };
    if (s.visible)
        for (Id r : s.visible->rows)
            visit(r);
    else
        for (Id r = first; r < end; ++r)
            visit(r);
    return rows;
}
} // namespace pk::studio
