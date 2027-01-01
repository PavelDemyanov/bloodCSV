#include "Studio.hpp"
#include <numeric>

namespace pk::studio {
namespace {
static void structural(Plan& p, const Rule& rule, const Cancel& stop) {
    auto& t = *p.base;
    Reader rd(t);
    if (rule.op == "dropEmptyCols") {
        // Removing a column is a document-wide edit. Never infer emptiness from
        // a filtered view, even when the visible rows happen to be blank.
        auto cols = rule.columns;
        if (cols.empty()) {
            cols.resize(t.width());
            std::iota(cols.begin(), cols.end(), 0);
        }
        for (Id r = p.header; r < t.height() && !cols.empty(); ++r) {
            if (!(r & 511))
                poll(stop);
            rd.select(r);
            std::erase_if(cols, [&](Id c) { return !blank(rd.value(c)); });
        }
        for (auto c : cols)
            p.problem(none, pk::tr("Пуст во всех строках данных"), Kind::Column, c);
        p.hint = pk::tr("Проверены все строки файла, включая скрытые. Заголовок не учитывается.");
        return;
    }
    for (Id r : p.matched) {
        if (!(r & 511))
            poll(stop);
        rd.select(r);
        bool empty = true;
        auto n = rd.count();
        for (Id c = 0; c < n; ++c)
            if (!blank(rd.value(c))) {
                empty = false;
                break;
            }
        if (empty)
            p.problem(r, pk::tr("Пустая строка"), Kind::Remove);
    }
}
static void validate(Plan& p, const Rule& rule, const Cancel& stop) {
    auto& t = *p.base;
    Reader rd(t);
    auto type = rule.get("style", "structure");
    std::function<bool(View)> test;
    bool monthFirst = rule.flag("monthFirst");
    bool skip = rule.flag("skipEmpty");
    if (type == "time") {
        if (rule.columns.size() != 1)
            throw std::runtime_error(pk::tr("Выберите один столбец времени."));
        const double maxGap = rule.numeric("value", 0);
        if (maxGap < 0)
            throw std::runtime_error(pk::tr("Порог разрыва не может быть отрицательным."));
        std::unordered_map<double, Id> seen;
        std::optional<double> last;
        Id previous = none, c = rule.primary();
        size_t index = 0;
        for (Id r : p.matched) {
            if (!(index++ & 1023))
                poll(stop);
            Moment m;
            if (!timestamp(rd.one(r, c).value_or(View{}), m, monthFirst)) {
                p.problem(r, pk::tr("Нет временной метки или неверный формат"));
                continue;
            }
            auto [it, ok] = seen.emplace(m.seconds, r);
            if (!ok)
                p.problem(r, pk::tr("Повтор временной метки"), Kind::Error, it->second);
            else if (last && m.seconds < *last)
                p.problem(r, pk::tr("Время идёт назад"), Kind::Error, previous);
            else if (last && maxGap > 0 && m.seconds - *last > maxGap + 0.0000005)
                p.problem(r, pk::tr("Разрыв длиннее порога"), Kind::Error, previous);
            last = m.seconds;
            previous = r;
        }
        p.hint = pk::tr("Проверены повторы, пустые метки и обратный ход времени.");
        if (maxGap > 0)
            p.hint += pk::tr(" Порог разрыва — ") + renderNumber(maxGap) + pk::tr(" с.");
        return;
    }
    if (type == "regex") {
        auto pattern = rule.get("value");
        if (pattern.empty())
            throw std::runtime_error(pk::tr("Задайте регулярное выражение для проверки."));
        test = predicate({pattern, !rule.flag("ignoreCase"), true, true});
    } else if (type != "number" && type != "date" && type != "empty" && type != "email" && type != "structure")
        throw std::runtime_error(pk::tr("Выберите правило проверки."));
    auto fields = rule.columns;
    if (fields.empty() && type != "structure") {
        fields.resize(t.width());
        std::iota(fields.begin(), fields.end(), 0);
    }
    Id expected = t.width();
    if (p.header) {
        rd.select(0);
        expected = rd.count();
    } else if (t.cols.identity() && expected == t.source->width)
        expected = t.source->modalWidth;
    for (Id r : p.matched) {
        if (!(r & 1023))
            poll(stop);
        rd.select(r);
        if (type == "structure") {
            if (rd.count() != expected)
                p.problem(r, pk::tr("Полей ") + std::to_string(rd.count()) + pk::tr(", ожидается ") +
                                 std::to_string(expected));
            if (t.source->malformed && t.rows[r] + 1 == t.source->records.size())
                p.problem(r, pk::tr("Незакрытые кавычки"));
            continue;
        }
        string problems;
        int n = 0;
        for (Id c : fields) {
            auto v = rd.value(c);
            if (type != "empty" && skip && blank(v))
                continue;
            bool valid = false;
            if (type == "date") {
                Moment m;
                valid = timestamp(v, m, monthFirst) && m.kind >= Moment::DayFirst;
            } else if (type == "number") {
                Numeric x;
                valid = decimal(v, x);
            } else if (type == "empty")
                valid = !blank(v);
            else if (type == "email") {
                auto pos = v.find('@'), point = v.rfind('.');
                valid = pos != View::npos && pos > 0 && point != View::npos && point > pos + 1 &&
                        point + 1 < v.size() && v.find('@', pos + 1) == View::npos &&
                        v.find_first_of(" \n\r\t") == View::npos;
            } else
                valid = test(v);
            if (!valid) {
                if (n++ < 8) {
                    if (!problems.empty())
                        problems += ", ";
                    problems += columnName(c);
                }
            }
        }
        if (n) {
            if (n > 8)
                problems += " …";
            problems += type == "date"     ? pk::tr(" · Неверная дата")
                        : type == "number" ? pk::tr(" · Не число")
                        : type == "empty"  ? pk::tr(" · Пусто")
                        : type == "email"  ? pk::tr(" · Проверьте e-mail")
                                           : pk::tr(" · Не по образцу");
            p.problem(r, problems);
        }
    }
}
static void fill(Plan& p, const Rule& rule, const Cancel& stop) {
    auto& t = *p.base;
    Reader rd(t);
    std::vector<std::optional<string>> from(rule.columns.size());
    const bool reverse = rule.op == "backward";
    for (size_t i = 0; i < p.matched.size(); ++i) {
        if (!(i & 1023))
            poll(stop);
        Id r = p.matched[reverse ? p.matched.size() - i - 1 : i];
        rd.select(r);
        auto d = p.at(r);
        for (Id j = 0; j < rule.columns.size(); ++j) {
            auto c = rule.columns[j];
            auto v = rd.value(c);
            if (!blank(v))
                from[j] = string(v);
            else if (from[j])
                p.put(d, c, *from[j]);
            else
                p.problem(r, columnName(c) + pk::tr(" · Нет соседнего значения"));
        }
        if (d.count)
            p.finish(d, Kind::Change);
    }
    if (reverse)
        std::reverse(p.deltas.begin(), p.deltas.end());
}
static bool xValue(Reader& rd, Id row, Id c, double& out) {
    if (c == none) {
        out = row;
        return true;
    }
    auto v = rd.one(row, c);
    Moment m;
    if (v && timestamp(*v, m)) {
        out = m.seconds;
        return true;
    }
    return false;
}
static void signal(Plan& p, const Rule& rule, const Cancel& stop) {
    if (rule.columns.size() != 1)
        throw std::runtime_error(pk::tr("Выберите один ряд значений."));
    auto& t = *p.base;
    Reader rd(t);
    Id c = rule.primary(), x = rule.keys.empty() ? none : rule.keys.front();
    if (x != none && (x >= t.width() || x == c))
        throw std::runtime_error(pk::tr("Проверьте ось времени."));
    auto precision = rule.numeric("precision", 3);
    if (precision < 0 || precision > 12 || std::floor(precision) != precision)
        throw std::runtime_error(pk::tr("Точность должна быть от 0 до 12."));
    auto newName = clean(rule.get("new"));
    bool append = !newName.empty() && (rule.op != "spikes" || rule.get("style") == "replace");
    if (append) {
        p.added.push_back(newName);
        p.addedSources.push_back(c);
    }
    Id target = append ? t.width() : c;
    RowSet adjusted;
    auto complete = [&] {
        if (!append)
            return;
        size_t i = 0;
        for (Id r : p.matched) {
            if (!(i++ & 2047))
                poll(stop);
            if (adjusted.contains(r))
                continue;
            auto d = p.at(r);
            p.put(d, target, rd.one(r, c).value_or(View{}));
            p.finish(d, Kind::Change, pk::tr("Исходное значение"));
        }
        p.hint += pk::tr(" Исправлено точек — ") + std::to_string(adjusted.size()) +
                  pk::tr(". Остальные значения скопированы.");
    };
    auto write = [&](Id r, double v, bool comma, View note) {
        auto d = p.at(r);
        if (append)
            adjusted.insert(r);
        p.put(d, target, renderNumber(v, int(precision), comma));
        p.finish(d, Kind::Change, note);
    };
    if (rule.op == "spikes") {
        double threshold = rule.numeric("value", 0);
        if (threshold <= 0)
            throw std::runtime_error(pk::tr("Укажите положительный порог отклонения."));
        bool fix = rule.get("style") == "replace";
        Numeric a, b, v;
        int run = 0;
        for (size_t i = 0; i < p.matched.size(); ++i) {
            if (!(i & 1023))
                poll(stop);
            Id r = p.matched[i];
            if (!decimal(rd.one(r, c).value_or(View{}), v)) {
                run = 0;
                continue;
            }
            if (run >= 2 && (b.value - a.value) * (b.value - v.value) > 0 &&
                std::abs(b.value - a.value) >= threshold && std::abs(b.value - v.value) >= threshold) {
                auto row = p.matched[i - 1];
                if (fix)
                    write(row, std::midpoint(a.value, v.value), b.comma, pk::tr("Пик заменён средним соседей"));
                else
                    p.problem(row, pk::tr("Резкий скачок относительно обоих соседей"));
            }
            a = b;
            b = v;
            ++run;
        }
        p.hint = pk::tr("Ищем локальный пик или провал с отклонением от обоих соседей не меньше порога.");
        complete();
        return;
    }
    const size_t count = p.matched.size();
    size_t i = 0;
    auto read = [&](size_t k) { return rd.one(p.matched[k], c).value_or(View{}); };
    Numeric left;
    bool haveLeft = false;
    const auto limit = rule.numeric("limit", 0);
    if (limit < 0 || std::floor(limit) != limit)
        throw std::runtime_error(pk::tr("Проверьте длину пропуска."));
    while (i < count) {
        if (!(i & 1023))
            poll(stop);
        auto v = read(i);
        if (!blank(v)) {
            haveLeft = decimal(v, left);
            if (!haveLeft)
                p.problem(p.matched[i], pk::tr("Не число"));
            ++i;
            continue;
        }
        size_t first = i;
        while (i < count && blank(read(i))) {
            if (!(i & 1023))
                poll(stop);
            ++i;
        }
        Numeric right;
        double a = 0, b = 0;
        bool bounded = haveLeft && i < count && decimal(read(i), right);
        bool timed = bounded && xValue(rd, p.matched[first - 1], x, a) && xValue(rd, p.matched[i], x, b) && b > a;
        bool longGap = limit > 0 && double(i - first) > limit;
        double last = a;
        if (timed && !longGap && x != none) {
            for (size_t k = first; k < i; ++k) {
                if (!(k & 1023))
                    poll(stop);
                double cur;
                if (!xValue(rd, p.matched[k], x, cur) || cur <= last || cur >= b) {
                    timed = false;
                    break;
                }
                last = cur;
            }
        }
        for (size_t k = first; k < i; ++k) {
            if (!(k & 1023))
                poll(stop);
            Id row = p.matched[k];
            if (!bounded)
                p.problem(row, pk::tr("Нет чисел с двух сторон"));
            else if (longGap)
                p.problem(row, pk::tr("Пропуск длиннее указанного предела"));
            else if (!timed)
                p.problem(row, pk::tr("Нужна возрастающая ось времени"));
            else {
                double cur = 0;
                xValue(rd, row, x, cur);
                write(row, std::lerp(left.value, right.value, (cur - a) / (b - a)), left.comma,
                      pk::tr("Линейная интерполяция"));
            }
        }
    }
    p.hint = pk::tr("Заполняются только пропуски между двумя числами. Края ряда остаются без изменений.");
    complete();
}
} // namespace
void special(Plan& p, const Rule& rule, const Cancel& stop) {
    if (rule.op == "dropEmptyRows" || rule.op == "dropEmptyCols")
        structural(p, rule, stop);
    else if (rule.op == "validate")
        validate(p, rule, stop);
    else if (rule.op == "forward" || rule.op == "backward")
        fill(p, rule, stop);
    else
        signal(p, rule, stop);
}
} // namespace pk::studio
