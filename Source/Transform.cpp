#include "Studio.hpp"
#include <charconv>
#include <unicode/utf8.h>
#include <uuid/uuid.h>

namespace pk::studio {
namespace {
string digitsOf(View text) {
    string out;
    for (char c : text)
        if (c >= '0' && c <= '9')
            out += c;
    return out;
}
static string stripTags(View v) {
    string text;
    text.reserve(v.size());
    size_t i = 0;
    while (i < v.size()) {
        if (v.substr(i, 4) == "<!--") {
            auto end = v.find("-->", i + 4);
            if (end == View::npos) {
                text.append(v.substr(i));
                break;
            }
            i = end + 3;
            continue;
        }
        if (v[i] == '<' && i + 1 < v.size() &&
            (std::isalpha((unsigned char)v[i + 1]) || v[i + 1] == '!' || v[i + 1] == '/')) {
            char quote = 0;
            size_t j = i + 1;
            for (; j < v.size(); ++j) {
                char c = v[j];
                if (quote) {
                    if (c == quote)
                        quote = 0;
                } else if (c == '\'' || c == '"')
                    quote = c;
                else if (c == '>')
                    break;
            }
            if (j == v.size()) {
                text.append(v.substr(i));
                break;
            }
            // A fixed byte slice can split a UTF-8 attribute. Only the ASCII
            // element name is relevant to plain text extraction.
            string tag;
            size_t k = i + 1;
            if (v[k] == '/') {
                tag += '/';
                ++k;
            }
            while (k < j && std::isalpha(static_cast<unsigned char>(v[k])) && tag.size() < 12)
                tag += char(std::tolower(static_cast<unsigned char>(v[k++])));
            if (tag == "br" || tag == "/p" || tag == "/div" || tag == "/li" || tag == "/td" || tag == "/tr")
                text += ' ';
            i = j + 1;
            if ((tag == "script" || tag == "style") && v[j - 1] != '/') {
                auto close = "</" + tag + ">";
                auto end = std::search(v.begin() + i, v.end(), close.begin(), close.end(),
                                       [](unsigned char a, unsigned char b) { return std::tolower(a) == b; });
                if (end != v.end()) {
                    i = size_t(end - v.begin()) + close.size();
                    text += ' ';
                }
            }
            continue;
        }
        if (v[i] == '&') {
            auto sample = v.substr(i, 14);
            auto end = sample.find(';');
            if (end != View::npos) {
                View token = sample.substr(1, end - 1);
                static const std::map<View, View> named{{"nbsp", " "},  {"amp", "&"},   {"lt", "<"},
                                                        {"gt", ">"},    {"quot", "\""}, {"apos", "'"},
                                                        {"mdash", "—"}, {"ndash", "–"}};
                auto q = named.find(token);
                if (q != named.end()) {
                    text += q->second;
                    i += end + 1;
                    continue;
                }
                if (token.starts_with('#')) {
                    token.remove_prefix(1);
                    bool hex = token.starts_with('x') || token.starts_with('X');
                    if (hex)
                        token.remove_prefix(1);
                    uint32_t cp = 0;
                    auto result = std::from_chars(token.data(), token.data() + token.size(), cp, hex ? 16 : 10);
                    if (result.ec == std::errc{} && result.ptr == token.data() + token.size() && cp &&
                        cp <= 0x10ffff && !(cp >= 0xd800 && cp <= 0xdfff)) {
                        uint8_t bytes[4];
                        int k = 0;
                        U8_APPEND_UNSAFE(bytes, k, cp);
                        text.append((char *)bytes, k);
                        i += end + 1;
                        continue;
                    }
                }
            }
        }
        text += v[i++];
    }
    return clean(text, true);
}
struct Expansion {
    string prefix;
    Id col = none;
};
std::vector<Expansion> expandTemplate(const Table& t, bool header, View text) {
    std::vector<Expansion> parts;
    string prefix;
    for (size_t p = 0; p < text.size();) {
        char ch = text[p++];
        if ((ch == '{' || ch == '}') && p < text.size() && text[p] == ch) {
            prefix += ch;
            ++p;
            continue;
        }
        if (ch != '{') {
            prefix += ch;
            continue;
        }
        auto e = text.find('}', p);
        if (e == View::npos)
            throw std::runtime_error(pk::tr("В шаблоне не закрыта фигурная скобка."));
        auto name = text.substr(p, e - p);
        Id c;
        if (name.starts_with('#')) {
            auto col = columnIndex(name.substr(1));
            if (!col || *col >= t.width())
                throw std::runtime_error(pk::tr("В шаблоне указан неизвестный столбец."));
            c = *col;
        } else
            c = resolve(t, header, name);
        parts.push_back({std::move(prefix), c});
        prefix.clear();
        p = e + 1;
    }
    parts.push_back({std::move(prefix), none});
    return parts;
}
ResultValue phone(View v, View country) {
    if (blank(v))
        return ResultValue::skip();
    auto raw = clean(v, true);
    if (raw.find('+', 1) != string::npos)
        return ResultValue::invalid(pk::tr("Знак + допустим только в начале номера"));
    bool international = raw.starts_with('+') || raw.starts_with("00");
    auto digits = digitsOf(raw);
    if (raw.starts_with("00"))
        digits.erase(0, 2);
    if (country == "7") {
        if (digits.size() == 10 && !international)
            digits.insert(0, "7");
        else if (digits.size() == 11 && digits[0] == '8' && !international)
            digits[0] = '7';
        if (digits.size() != 11 || digits[0] != '7')
            return ResultValue::invalid(pk::tr("Ожидается номер с кодом +7"));
    } else if (!country.empty() && !international) {
        if (!digits.starts_with(country))
            digits = string(country) + digits;
    }
    if (digits.size() < 7 || digits.size() > 15 || digits[0] == '0')
        return ResultValue::invalid(pk::tr("Проверьте код страны и длину номера"));
    for (unsigned char c : raw)
        if (!std::isdigit(c) && c != ' ' && c != '+' && c != '-' && c != '(' && c != ')' && c != '.')
            return ResultValue::invalid(pk::tr("Нестандартные символы в номере"));
    return "+" + digits;
}
} // namespace

struct Transformer::Impl {
    string op, value, extra, style, country, separator;
    double amount = 0, step = 0;
    int precision = -1;
    bool pad = false, monthFirst = false, noCase = false, noSpace = false, nonnegative = false, skipEmpty = false;
    std::optional<Expression> expression;
    std::vector<Expansion> parts;
    std::unordered_map<string, string> mapping;
    std::optional<ExampleRule> inferred;
    std::function<string(View)> substitute;
    Impl(const Rule& s, const Table& t, bool header)
        : op(s.op), value(s.get("value")), extra(s.get("extra")), style(s.get("style")),
          country(s.get("country", "7")), separator(s.get("decimal", "auto")), pad(s.flag("fixed")),
          monthFirst(s.flag("monthFirst")), noCase(s.flag("ignoreCase")), noSpace(s.flag("ignoreSpace")),
          nonnegative(s.flag("nonnegative")), skipEmpty(s.flag("skipEmpty")) {
        double places = s.numeric("precision", -1);
        step = s.numeric("step", 0);
        if (step < 0 || std::floor(places) != places || places > 12 || places < -1)
            throw std::runtime_error(pk::tr("Укажите допустимое округление."));
        precision = int(places);
        if (op == "phone") {
            country = clean(country);
            if (country.starts_with('+'))
                country.erase(0, 1);
            if (!country.empty() && (country.size() > 3 || country.front() == '0' ||
                                     country.find_first_not_of("0123456789") != string::npos))
                throw std::runtime_error(pk::tr("Код страны должен содержать от одной до трёх цифр."));
        }
        if (op == "formula")
            expression.emplace(t, header, value);
        if (op == "template")
            parts = expandTemplate(t, header, value);
        if (op == "example")
            inferred = infer(s.examples);
        if (op == "dict") {
            if (s.mapping.empty())
                throw std::runtime_error(pk::tr("Задайте хотя бы одну пару замен."));
            for (auto& [a, b] : s.mapping) {
                auto [it, ok] = mapping.emplace(normalizeKey(a, noCase, noSpace), b);
                if (!ok && it->second != b)
                    throw std::runtime_error(pk::tr("Словарь задаёт разные замены для одного значения."));
            }
        }
        if (op == "substitute") {
            if (value.empty())
                throw std::runtime_error(pk::tr("Укажите искомый текст."));
            substitute = substitution({value, !noCase, s.flag("whole"), s.flag("regex")}, extra);
        }
        if (op == "between" && value.empty() && extra.empty())
            throw std::runtime_error(pk::tr("Задайте хотя бы одну границу."));
        if (op == "sequence" || op == "shift" || op == "add" || op == "subtract" || op == "multiply" ||
            op == "divide" || op == "percent") {
            if (value.empty())
                throw std::runtime_error(pk::tr("Укажите число."));
            amount = s.numeric("value");
            if (op == "sequence")
                step = s.numeric("increment", 1);
            if (op == "divide" && amount == 0)
                throw std::runtime_error(pk::tr("На ноль делить нельзя."));
        }
        if (op == "unit" && style != "c-f" && style != "f-c")
            amount = unitFactor(style);
        if (op == "round" && precision == -1 && step == 0)
            precision = 0;
    }
};
Transformer::Transformer(const Rule& r, const Table& t, bool header)
    : impl(std::make_shared<Impl>(r, t, header)) {}
string Transformer::hint() const {
    if (impl->inferred)
        return impl->inferred->label;
    if (impl->op == "dict")
        return pk::tr("Словарь · ") + std::to_string(impl->mapping.size()) +
               pk::tr(" пар. Каждая замена выполняется один раз.");
    return {};
}
std::vector<string> Transformer::split(View input) const {
    string storage;
    const auto& d = *impl;
    string sep = d.value;
    if (d.style == "words") {
        storage = clean(input, true);
        input = storage;
        sep = " ";
    }
    if (sep == "\\t")
        sep = "\t";
    if (sep == "\\n")
        sep = "\n";
    if (sep.empty())
        throw std::runtime_error(pk::tr("Задайте разделитель."));
    std::vector<string> items;
    size_t pos = 0;
    for (;;) {
        auto end = input.find(sep, pos);
        items.emplace_back(input.substr(pos, end - pos));
        if (items.size() > maxColumns)
            throw std::runtime_error(pk::tr("Слишком много частей после разделения."));
        if (end == View::npos)
            break;
        pos = end + sep.size();
    }
    return items;
}

ResultValue Transformer::operator()(Reader& rd, Id col, Id index) const {
    const auto& d = *impl;
    const auto& op = d.op;
    View v = rd.value(col);
    if (d.skipEmpty && blank(v))
        return ResultValue::skip();
    if (op == "set")
        return d.value;
    if (op == "fill")
        return blank(v) ? ResultValue(d.value) : ResultValue::skip();
    if (op == "trim" || op == "clean")
        return clean(v, op == "clean");
    if (op == "upper" || op == "lower" || op == "title" || op == "capitalize")
        return changeCase(v, op);
    if (op == "html")
        return stripTags(v);
    if (op == "phone")
        return phone(v, d.country);
    if (op == "example")
        return d.inferred->apply(v);
    if (op == "substitute")
        return d.substitute(v);
    if (op == "prefix")
        return d.value + string(v) + d.extra;
    if (op == "between")
        return ExampleRule{"between", d.value, d.extra, ""}.apply(v);
    if (op == "domain") {
        auto at = v.find('@');
        if (at == View::npos || !at || at + 1 == v.size() || v.find('@', at + 1) != View::npos)
            return ResultValue::invalid(pk::tr("Некорректный адрес"));
        return changeCase(clean(v.substr(at + 1)), "lower");
    }
    if (op == "dict") {
        auto it = d.mapping.find(normalizeKey(v, d.noCase, d.noSpace));
        return it == d.mapping.end() ? ResultValue::skip() : ResultValue(it->second);
    }
    if (op == "template") {
        string text;
        for (auto& part : d.parts) {
            text += part.prefix;
            if (part.col != none)
                text += rd.value(part.col);
            if (text.size() > 64 * 1024 * 1024)
                throw std::runtime_error(pk::tr("Шаблон создаёт слишком длинное значение."));
        }
        return text;
    }
    if (op == "uuid") {
        uuid_t id;
        uuid_generate_random(id);
        char value[37];
        uuid_unparse_lower(id, value);
        return string(value);
    }
    if (op == "sequence") {
        double n = d.amount + index * d.step;
        if (!std::isfinite(n) || std::abs(n) > 9e15)
            return ResultValue::invalid(pk::tr("Значение вне диапазона"));
        return d.extra + renderNumber(n, d.precision, d.separator == "comma");
    }
    if (op == "date" || op == "shift") {
        Moment ts;
        if (!timestamp(v, ts, d.monthFirst))
            return ResultValue::invalid(pk::tr("Не удалось распознать дату или время"));
        if (op == "date" && (ts.kind == Moment::Clock || (ts.kind <= Moment::Milliseconds && d.style != "epoch" &&
                                                          d.style != "millis" && std::abs(ts.seconds) < 1e8)))
            return ResultValue::invalid(pk::tr("Проверьте исходную дату"));
        if (op == "shift")
            ts.seconds += d.amount;
        try {
            return renderTime(ts, op == "date" ? d.style : "keep");
        } catch (const std::runtime_error&) {
            return ResultValue::invalid(pk::tr("Время вне диапазона"));
        }
    }
    if (op == "decimal") {
        string text = clean(v, true);
        if (d.style == "thousands") {
            auto decimal = d.separator == "comma" ? ',' : '.';
            char group = decimal == ',' ? '.' : ',';
            size_t end = text.find(decimal);
            if (end == string::npos)
                end = text.size();
            size_t start = (text.starts_with('+') || text.starts_with('-')) ? 1 : 0;
            char used = 0;
            for (size_t pos = start; pos < text.size(); ++pos) {
                if (text[pos] != group && text[pos] != ' ')
                    continue;
                if (pos >= end || pos <= start || pos - start > 3 ||
                    (used && (text[pos] != used || pos - start != 3)))
                    return ResultValue::invalid(pk::tr("Неоднозначный разделитель тысяч"));
                used = text[pos];
                start = pos + 1;
            }
            if (used && end - start != 3)
                return ResultValue::invalid(pk::tr("Проверьте группировку разрядов"));
            text.erase(std::remove_if(text.begin(), text.end(), [&](char c) { return c == group || c == ' '; }),
                       text.end());
        }
        Numeric n;
        if (!decimal(text, n))
            return ResultValue::invalid(pk::tr("Не число или слишком много цифр"));
        for (char& c : text)
            if (c == '.' || c == ',')
                c = d.separator == "comma" ? ',' : '.';
        return text;
    }
    double x = 0;
    Numeric n;
    if (op == "formula") {
        if (!d.expression->evaluate(rd, x))
            return ResultValue::invalid(pk::tr("Пустое поле, не число или ошибка вычисления"));
    } else {
        if (!decimal(v, n))
            return ResultValue::invalid(blank(v) ? pk::tr("Пустая ячейка")
                                                 : pk::tr("Не число или больше 15 цифр"));
        x = n.value;
        if (op == "add")
            x += d.amount;
        else if (op == "subtract")
            x -= d.amount;
        else if (op == "multiply")
            x *= d.amount;
        else if (op == "divide")
            x /= d.amount;
        else if (op == "percent")
            x *= 1 + d.amount / 100;
        else if (op == "unit")
            x = d.style == "c-f" ? x * 1.8 + 32 : d.style == "f-c" ? (x - 32) / 1.8 : x * d.amount;
        else if (op != "round")
            throw std::runtime_error(pk::tr("Неизвестная операция."));
    }
    if (!std::isfinite(x) || (d.nonnegative && x < 0))
        return ResultValue::invalid(x < 0 ? pk::tr("Отрицательный результат") : pk::tr("Число вне диапазона"));
    return renderNumber(x, d.precision, d.separator == "comma" || (d.separator == "auto" && n.comma), d.step,
                        d.pad);
}
} // namespace pk::studio
