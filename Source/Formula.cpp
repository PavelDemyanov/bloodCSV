#include "Studio.hpp"
#include <cctype>
#include <unicode/uchar.h>
#include <unicode/utf8.h>

namespace pk::studio {
std::vector<string> titles(const Table& t, bool header) {
    std::vector<string> names;
    names.reserve(t.width());
    Reader rd(t);
    if (header)
        rd.select(0);
    for (Id c = 0; c < t.width(); c++) {
        auto v = header ? rd.value(c) : View{};
        names.push_back(v.empty() ? columnName(c) : string(preview(v, 2048)));
    }
    return names;
}
Id resolve(const Table& t, bool header, View ref) {
    auto key = canonicalHeader(ref);
    if (key.empty())
        throw std::runtime_error(pk::tr("Пустая ссылка на столбец."));
    if (header) {
        Reader rd(t);
        rd.select(0);
        Id match = none;
        for (Id c = 0; c < t.width(); ++c)
            if (canonicalHeader(rd.value(c)) == key) {
                if (match != none)
                    throw std::runtime_error(pk::tr("Повторяющийся заголовок «") + string(ref) +
                                             pk::tr("». Используйте букву столбца без скобок."));
                match = c;
            }
        if (match != none)
            return match;
    }
    if (auto index = columnIndex(key); index && *index < t.width())
        return *index;
    throw std::runtime_error(pk::tr("Нет столбца «") + string(ref) +
                             pk::tr("». Обозначьте столбец буквой или укажите его заголовок."));
}
// A bounded arithmetic grammar compiled once to postfix instructions.
// No general-purpose evaluation or system calls are available in formulas.
Expression::Expression(const Table& t, bool header, View text) {
    if (text.size() > 4096)
        throw std::runtime_error(pk::tr("Слишком длинная формула."));
    size_t i = 0;
    auto whitespace = [&] {
        while (i < text.size() && std::isspace((unsigned char)text[i]))
            ++i;
    };
    auto next = [&](char c) {
        whitespace();
        if (i < text.size() && text[i] == c) {
            ++i;
            return true;
        }
        return false;
    };
    auto error = [&]() {
        throw std::runtime_error(pk::tr("Проверьте формулу около «") + string(preview(text.substr(i), 32)) +
                                 pk::tr("». Пример: [Цена] * [Количество]."));
    };
    std::function<void(int, int)> parse = [&](int strength, int depth) {
        if (depth > 48)
            throw std::runtime_error(pk::tr("Слишком много вложенных операций."));
        whitespace();
        if (i >= text.size())
            error();
        if (next('-')) {
            parse(4, depth + 1);
            tokens.push_back({'~', 0, 0});
        } else if (next('+')) {
            parse(4, depth + 1);
        } else if (next('(')) {
            parse(0, depth + 1);
            if (!next(')'))
                error();
        } else if (next('[')) {
            auto end = text.find(']', i);
            if (end == View::npos)
                error();
            tokens.push_back({'C', resolve(t, header, text.substr(i, end - i)), 0});
            i = end + 1;
        } else if (std::isdigit((unsigned char)text[i]) || text[i] == '.') {
            size_t begin = i;
            while (i < text.size() && ((text[i] >= '0' && text[i] <= '9') || text[i] == '.'))
                i++;
            Numeric n;
            if (!decimal(text.substr(begin, i - begin), n))
                error();
            tokens.push_back({'N', 0, n.value});
        } else {
            size_t begin = i;
            while (i < text.size() &&
                   (std::isalpha((unsigned char)text[i]) || (unsigned char)text[i] >= 128 || text[i] == '_'))
                i++;
            if (begin == i)
                error();
            View name = text.substr(begin, i - begin);
            if (next('(')) {
                auto f = changeCase(name, "lower");
                char op = f == "abs"     ? 'a'
                          : f == "round" ? 'r'
                          : f == "min"   ? 'm'
                          : f == "max"   ? 'M'
                          : f == "sqrt"  ? 's'
                                         : 0;
                if (!op)
                    error();
                parse(0, depth + 1);
                if (op == 'm' || op == 'M') {
                    if (!next(',') && !next(';'))
                        error();
                    parse(0, depth + 1);
                }
                if (!next(')'))
                    error();
                tokens.push_back({op, 0, 0});
            } else {
                auto idx = columnIndex(name);
                Id c = idx && *idx < t.width() ? *idx : resolve(t, header, name);
                tokens.push_back({'C', c, 0});
            }
        }
        while (true) {
            whitespace();
            if (i >= text.size())
                break;
            char op = text[i];
            int p = (op == '+' || op == '-') ? 1 : (op == '*' || op == '/' || op == '%') ? 2 : op == '^' ? 3 : -1;
            if (p < strength)
                break;
            ++i;
            parse(op == '^' ? p : p + 1, depth + 1);
            tokens.push_back({op, 0, 0});
        }
    };
    next('=');
    parse(0, 0);
    whitespace();
    if (i != text.size())
        error();
    stack.reserve(tokens.size());
}
bool Expression::evaluate(Reader& rd, double& result) const {
    stack.clear();
    for (auto instr : tokens) {
        switch (instr.op) {
        case 'C': {
            Numeric n;
            if (!decimal(rd.value(instr.column), n))
                return false;
            stack.push_back(n.value);
            break;
        }
        case 'N':
            stack.push_back(instr.number);
            break;
        case '~':
            stack.back() = -stack.back();
            break;
        case 'r':
            stack.back() = std::round(stack.back());
            break;
        case 'a':
            stack.back() = std::abs(stack.back());
            break;
        case 's':
            if (stack.back() < 0)
                return false;
            stack.back() = std::sqrt(stack.back());
            break;
        default: {
            if (stack.size() < 2)
                return false;
            double b = stack.back();
            stack.pop_back();
            double& a = stack.back();
            switch (instr.op) {
            case '+':
                a += b;
                break;
            case '-':
                a -= b;
                break;
            case '*':
                a *= b;
                break;
            case '/':
                if (!b)
                    return false;
                a /= b;
                break;
            case '%':
                if (!b)
                    return false;
                a = std::fmod(a, b);
                break;
            case '^':
                a = std::pow(a, b);
                break;
            case 'm':
                a = std::min(a, b);
                break;
            case 'M':
                a = std::max(a, b);
                break;
            default:
                return false;
            }
        }
        }
        if (stack.empty() || !std::isfinite(stack.back()))
            return false;
    }
    if (stack.size() != 1)
        return false;
    result = stack.front();
    return true;
}

ResultValue ResultValue::invalid(View reason) {
    ResultValue r;
    r.problem = reason;
    return r;
}
ResultValue ResultValue::skip() {
    ResultValue r;
    r.unchanged = true;
    return r;
}
ResultValue ExampleRule::apply(View value) const {
    auto bad = []() { return ResultValue::invalid(pk::tr("Не соответствует образцу")); };
    if (kind == "trim")
        return clean(value, true);
    if (kind == "upper" || kind == "lower" || kind == "title")
        return changeCase(value, kind);
    if (kind == "prefix")
        return a + string(value) + b;
    if (kind == "strip") {
        if (value.size() < a.size() + b.size() || !value.starts_with(a) || !value.ends_with(b))
            return bad();
        return string(value.substr(a.size(), value.size() - a.size() - b.size()));
    }
    if (kind == "between") {
        auto l = a.empty() ? 0 : value.find(a);
        if (l == View::npos)
            return bad();
        l += a.size();
        auto r = b.empty() ? value.size() : value.find(b, l);
        if (r == View::npos)
            return bad();
        return string(value.substr(l, r - l));
    }
    if (kind == "replace") {
        auto p = value.find(a);
        if (p == View::npos)
            return bad();
        string s(value);
        s.replace(p, a.size(), b);
        return s;
    }
    if (kind == "digits") {
        string s;
        for (char c : value)
            if (c >= '0' && c <= '9')
                s += c;
        if (s.empty())
            return bad();
        return s;
    }
    if (kind == "domain") {
        auto at = value.rfind('@');
        if (at == View::npos || at + 1 == value.size())
            return bad();
        return string(value.substr(at + 1));
    }
    return bad();
}

ExampleRule infer(const Pairs& examples) {
    std::unordered_set<string> seen;
    bool modified = false;
    for (auto& [a, b] : examples) {
        if (a.empty() || a.size() > 8192 || b.size() > 8192)
            throw std::runtime_error(pk::tr("Приведите короткие непустые исходные примеры."));
        seen.insert(a);
        modified |= a != b;
    }
    if (seen.size() < 2 || !modified)
        throw std::runtime_error(pk::tr("Нужны два разных примера и хотя бы одно изменение."));
    auto fits = [&](const ExampleRule& e) {
        for (auto& [a, b] : examples) {
            auto v = e.apply(a);
            if (!v.problem.empty() || v.text != b)
                return false;
        }
        return true;
    };
    auto& [a, b] = examples.front();
    auto pos = a.find(b);
    if (!b.empty() && pos != View::npos && a != b) {
        auto left = a.substr(0, pos), right = a.substr(pos + b.size());
        string title = left.empty() ? pk::tr("Убрать суффикс «") + right + pk::tr("»")
                       : right.empty()
                           ? pk::tr("Убрать префикс «") + left + pk::tr("»")
                           : pk::tr("Убрать «") + left + pk::tr("» в начале и «") + right + pk::tr("» в конце");
        ExampleRule e{"strip", left, right, title};
        if (fits(e))
            return e;
    }
    auto at = b.find(a);
    if (at != View::npos && a != b) {
        ExampleRule e{"prefix", b.substr(0, at), b.substr(at + a.size()), pk::tr("Добавить текст по краям")};
        if (fits(e))
            return e;
    }
    for (auto& [kind, name] : Pairs{{"trim", pk::tr("Убрать лишние пробелы")},
                                    {"upper", pk::tr("Верхний регистр")},
                                    {"lower", pk::tr("Нижний регистр")},
                                    {"title", pk::tr("С прописной буквы")},
                                    {"domain", pk::tr("Домен почты")}}) {
        ExampleRule e{kind, "", "", name};
        if (fits(e))
            return e;
    }
    if (pos != View::npos && !b.empty()) {
        size_t l = pos, h = pos + b.size(), end = h;
        if (l) {
            --l;
            while (l && ((unsigned char)a[l] & 192) == 128)
                --l;
        }
        if (end < a.size()) {
            end++;
            while (end < a.size() && ((unsigned char)a[end] & 192) == 128)
                ++end;
        }
        auto pre = a.substr(l, pos - l), post = a.substr(h, end - h);
        ExampleRule e{"between", pre, post,
                      pk::tr("Взять часть между «") + pre + pk::tr("» и «") + post + pk::tr("»")};
        if (fits(e))
            return e;
    }
    size_t first = 0, last = 0;
    while (first < std::min(a.size(), b.size()) && a[first] == b[first])
        ++first;
    while (first && first < a.size() && ((unsigned char)a[first] & 192) == 128)
        --first;
    while (last < std::min(a.size(), b.size()) - first && a[a.size() - last - 1] == b[b.size() - last - 1])
        ++last;
    while (last && ((unsigned char)a[a.size() - last] & 192) == 128)
        --last;
    if (a.size() > first + last) {
        auto x = a.substr(first, a.size() - first - last), y = b.substr(first, b.size() - first - last);
        ExampleRule e{"replace", x, y, pk::tr("Заменить первое «") + x + pk::tr("» на «") + y + pk::tr("»")};
        if (fits(e))
            return e;
    }
    ExampleRule digits{"digits", "", "", pk::tr("Оставить цифры")};
    if (fits(digits))
        return digits;
    throw std::runtime_error(
        pk::tr("Нет общего правила для этих примеров. Уточните результат или используйте шаблон."));
}
} // namespace pk::studio
