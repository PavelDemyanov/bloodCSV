#include "Studio.hpp"
#include <charconv>
#include <chrono>
#include <numeric>
#include <unicode/uchar.h>
#include <unicode/utf8.h>
#include <unicode/ustring.h>

namespace pk::studio {
string Rule::get(View name, View fallback) const {
    auto it = params.find(name);
    return it == params.end() ? string(fallback) : it->second;
}
bool Rule::flag(View key) const {
    auto it = params.find(key);
    return it != params.end() && (it->second == "true" || it->second == "1");
}
double Rule::numeric(View key, double fallback) const {
    auto it = params.find(key);
    if (it == params.end() || it->second.empty())
        return fallback;
    Numeric n;
    if (!decimal(it->second, n))
        throw std::runtime_error(pk::tr("Ожидается число. Проверьте параметры операции."));
    return n.value;
}
Id Rule::primary() const {
    if (columns.empty())
        throw std::runtime_error(pk::tr("Выберите столбец."));
    return columns[0];
}
static bool invisible(UChar32 c) {
    return c == 0x200b || c == 0xfeff || c == 0x2060 || c == 0x00ad || c == 0x7f ||
           (c < 32 && c != 9 && c != 10 && c != 13);
}
static bool space(UChar32 c) {
    return u_isUWhiteSpace(c) || c == 0x00a0 || c == 0x202f;
}
bool blank(View v) {
    auto n = pk_space_class(bytes(v), v.size());
    if (n != 2)
        return n == 0;
    for (size_t p = 0; p < v.size();) {
        UChar32 c;
        U8_NEXT(bytes(v), p, v.size(), c);
        if (c < 0 || (!invisible(c) && !space(c)))
            return false;
    }
    return true;
}
string clean(View v, bool squeeze, bool stripInvisible) {
    string out;
    out.reserve(v.size());
    size_t stop = 0;
    bool pending = false;
    for (size_t p = 0; p < v.size();) {
        size_t a = p;
        UChar32 c;
        U8_NEXT(bytes(v), p, v.size(), c);
        if (c < 0)
            throw std::runtime_error(pk::tr("Ошибка чтения UTF-8."));
        if (stripInvisible && invisible(c))
            continue;
        if (space(c)) {
            if (out.empty())
                continue;
            if (squeeze)
                pending = true;
            else
                out += v.substr(a, p - a);
            continue;
        }
        if (pending) {
            out += ' ';
            pending = false;
        }
        out += v.substr(a, p - a);
        stop = out.size();
    }
    out.resize(stop);
    return out;
}
string changeCase(View v, View style) {
    if (v.empty())
        return {};
    if (v.size() > INT32_MAX / 4)
        throw std::runtime_error(pk::tr("Слишком длинное значение для изменения регистра."));
    if (style == "title" || style == "capitalize") {
        string text;
        bool first = true;
        for (size_t i = 0; i < v.size();) {
            UChar32 c;
            U8_NEXT(bytes(v), i, v.size(), c);
            if (c < 0)
                throw std::runtime_error(pk::tr("Ошибка чтения UTF-8."));
            if (u_isalpha(c)) {
                c = first ? u_totitle(c) : u_tolower(c);
                first = false;
            } else if (style == "title" && (space(c) || c == '-' || c == '/'))
                first = true;
            uint8_t buf[4];
            int k = 0;
            U8_APPEND_UNSAFE(buf, k, c);
            text.append(reinterpret_cast<char *>(buf), k);
        }
        return text;
    }
    std::vector<UChar> wide(v.size() + 1), changed(v.size() * 2 + 8);
    int32_t n = 0;
    UErrorCode err = U_ZERO_ERROR;
    u_strFromUTF8(wide.data(), wide.size(), &n, v.data(), v.size(), &err);
    auto transform = [&]() {
        if (style == "upper")
            return u_strToUpper(changed.data(), changed.size(), wide.data(), n, "", &err);
        if (style == "fold")
            return u_strFoldCase(changed.data(), changed.size(), wide.data(), n, U_FOLD_CASE_DEFAULT, &err);
        return u_strToLower(changed.data(), changed.size(), wide.data(), n, "", &err);
    };
    int32_t m = transform();
    if (err == U_BUFFER_OVERFLOW_ERROR && m > 0) {
        err = U_ZERO_ERROR;
        changed.resize(size_t(m) + 1);
        m = transform();
    }
    if (U_FAILURE(err) || m < 0 || m > INT32_MAX / 3 - 1)
        throw std::runtime_error(pk::tr("Не удалось преобразовать регистр."));
    string out(size_t(m) * 3 + 1, '\0');
    u_strToUTF8(out.data(), out.size(), &n, changed.data(), m, &err);
    if (U_FAILURE(err))
        throw std::runtime_error(pk::tr("Не удалось записать текст."));
    out.resize(n);
    return out;
}
string normalizeKey(View v, bool noCase, bool noSpace) {
    string s;
    if (noSpace) {
        s.reserve(v.size());
        for (size_t i = 0; i < v.size();) {
            auto a = i;
            UChar32 c;
            U8_NEXT(bytes(v), i, v.size(), c);
            if (!space(c) && !invisible(c))
                s += v.substr(a, i - a);
        }
        v = s;
    }
    return noCase ? changeCase(v, "fold") : string(v);
}
string canonicalHeader(View s) {
    return changeCase(clean(s, true), "fold");
}
static View trimASCII(View v) {
    while (!v.empty() && (unsigned char)v.front() <= 32)
        v.remove_prefix(1);
    while (!v.empty() && (unsigned char)v.back() <= 32)
        v.remove_suffix(1);
    return v;
}
bool decimal(View v, Numeric& out) {
    v = trimASCII(v);
    if (v.empty())
        return false;
    auto word = pk_decimal(bytes(v), v.size());
    if (word != UINT64_MAX) {
        constexpr double powers[] = {1,   10,  100,  1000, 10000, 100000, 1000000, 1e7,
                                     1e8, 1e9, 1e10, 1e11, 1e12,  1e13,   1e14,    1e15};
        out.scale = int((word >> 52) & 15);
        out.comma = word & (1ull << 56);
        out.value = double(word & ((1ull << 52) - 1)) / powers[out.scale];
        if (word & (1ull << 57))
            out.value = -out.value;
        return true;
    }
    if (v.size() > 100)
        return false;
    if ((v[0] == '+' || v[0] == '-') && v.size() > 1 && (v[1] == '+' || v[1] == '-'))
        return false;
    size_t digits = 0;
    for (char c : v) {
        if (c == 'e' || c == 'E')
            break;
        if (c >= '0' && c <= '9' && ++digits > 15)
            return false;
    }
    if (!number(v, out.value))
        return false;
    out.comma = v.find(',') != View::npos;
    auto p = v.find_first_of(".,");
    out.scale = p == View::npos ? 0 : int(v.size() - p - 1);
    return true;
}
string renderNumber(double x, int precision, bool comma, double step, bool pad) {
    if (!std::isfinite(x))
        throw std::runtime_error(pk::tr("Результат не является конечным числом."));
    if (precision > 12 || precision < -1 || !std::isfinite(step) || step < 0)
        throw std::runtime_error(
            pk::tr("Округление должно быть от 0 до 12 знаков, шаг не может быть отрицательным."));
    auto rounded = [](double z) {
        double threshold = std::min(0.0000001, std::abs(z) * 4 * std::numeric_limits<double>::epsilon());
        return std::copysign(std::floor(std::abs(z) + .5 + threshold), z);
    };
    if (step > 0)
        x = rounded(x / step) * step;
    if (precision >= 0) {
        double k = std::pow(10., precision);
        if (std::abs(x) * k < 4.5e15)
            x = rounded(x * k) / k;
    }
    if (!std::isfinite(x))
        throw std::runtime_error(pk::tr("Слишком большое число."));
    if (x == 0)
        x = 0;
    char chars[400];
    auto res = precision < 0 ? std::to_chars(chars, chars + 400, x, std::chars_format::general, 15)
                             : std::to_chars(chars, chars + 400, x, std::chars_format::fixed, precision);
    if (res.ec != std::errc{})
        throw std::runtime_error(pk::tr("Ошибка форматирования числа."));
    string text(chars, res.ptr);
    if (!pad && precision > 0) {
        while (text.ends_with('0'))
            text.pop_back();
        if (text.ends_with('.'))
            text.pop_back();
    }
    if (comma)
        std::replace(text.begin(), text.end(), '.', ',');
    return text;
}
double unitFactor(View name) {
    if (name == "ms-kmh")
        return 3.6;
    if (name == "kmh-ms")
        return 1 / 3.6;
    if (name == "km-mi")
        return 1 / 1.609344;
    if (name == "mi-km")
        return 1.609344;
    if (name == "m-km" || name == "g-kg" || name == "ms-s")
        return .001;
    if (name == "km-m" || name == "kg-g" || name == "s-ms")
        return 1000;
    if (name == "s-min")
        return 1. / 60;
    if (name == "min-s")
        return 60;
    if (name == "ft-m")
        return .3048;
    if (name == "m-ft")
        return 1 / .3048;
    if (name == "mph-kmh")
        return 1.609344;
    if (name == "kmh-mph")
        return 1 / 1.609344;
    throw std::runtime_error(pk::tr("Выберите единицы измерения."));
}

bool timestamp(View text, Moment& out, bool monthFirst) {
    using namespace std::chrono;
    text = trimASCII(text);
    if (text.empty() || text.size() > 64)
        return false;
    Moment t;
    size_t i = 0;
    auto read = [&](size_t n) -> int {
        if (i + n > text.size())
            return -1;
        int v = 0;
        for (size_t j = 0; j < n; ++j) {
            char c = text[i++];
            if (c < '0' || c > '9')
                return -1;
            v = v * 10 + (c - '0');
        }
        return v;
    };
    auto consume = [&](char c) {
        if (i >= text.size() || text[i] != c)
            return false;
        ++i;
        return true;
    };
    bool yearFirst =
        text.size() >= 10 && (text[4] == '-' || text[4] == '/' || text[4] == '.') && text[7] == text[4];
    bool dayFirst =
        text.size() >= 10 && (text[2] == '.' || text[2] == '/' || text[2] == '-') && text[5] == text[2];
    if (yearFirst || dayFirst) {
        t.kind = yearFirst ? Moment::YearFirst : monthFirst ? Moment::MonthFirst : Moment::DayFirst;
        t.sep = text[yearFirst ? 4 : 2];
        int a = read(yearFirst ? 4 : 2);
        ++i;
        int b = read(2);
        ++i;
        int c = read(yearFirst ? 2 : 4);
        int y = yearFirst ? a : c, mo = yearFirst ? b : monthFirst ? a : b, d = yearFirst ? c : monthFirst ? b : a;
        if (y < 1 || mo < 1 || d < 1)
            return false;
        year_month_day date{year(y), month(unsigned(mo)), day(unsigned(d))};
        if (!date.ok())
            return false;
        t.seconds = double(sys_days(date).time_since_epoch().count()) * 86400;
        if (i == text.size()) {
            out = t;
            return true;
        }
        if (!consume(' ') && !consume('T'))
            return false;
        t.join = text[i - 1];
    } else if (text.size() > 2 && text[2] == ':')
        t.kind = Moment::Clock;
    else {
        Numeric n;
        if (!decimal(text, n))
            return false;
        t.kind = std::abs(n.value) >= 1e11 ? Moment::Milliseconds : Moment::Seconds;
        t.seconds = n.value / (t.kind == Moment::Milliseconds ? 1000. : 1.);
        t.fraction = n.scale;
        t.point = n.comma ? ',' : '.';
        out = t;
        return true;
    }
    t.time = true;
    int h = read(2);
    if (h < 0 || h > 23 || !consume(':'))
        return false;
    int m = read(2);
    int s = consume(':') ? read(2) : 0;
    if (m < 0 || m > 59 || s < 0 || s > 59)
        return false;
    t.seconds += h * 3600 + m * 60 + s;
    if (consume('.') || consume(',')) {
        t.point = text[i - 1];
        double part = 0;
        while (i < text.size() && text[i] >= '0' && text[i] <= '9') {
            if (t.fraction >= 6)
                return false;
            part = part * 10 + read(1);
            t.fraction++;
        }
        if (!t.fraction)
            return false;
        t.seconds += part / std::pow(10., t.fraction);
    }
    if (i < text.size()) {
        size_t start = i;
        if (consume('Z'))
            t.zone = "Z";
        else if (consume('+') || consume('-')) {
            int sign = text[start] == '-' ? -1 : 1;
            int zh = read(2);
            consume(':');
            int zm = read(2);
            if (zh < 0 || zh > 23 || zm < 0 || zm > 59)
                return false;
            t.zone = string(text.substr(start));
            t.offset = sign * (zh * 3600 + zm * 60);
            t.seconds -= t.offset;
        } else
            return false;
    }
    if (i != text.size())
        return false;
    out = t;
    return true;
}

string renderTime(Moment t, View style) {
    using namespace std::chrono;
    if (style == "epoch")
        return renderNumber(t.seconds, 6, false);
    if (style == "millis")
        return renderNumber(t.seconds * 1000., 0, false);
    if (style == "keep" && (t.kind == Moment::Seconds || t.kind == Moment::Milliseconds))
        return renderNumber(t.seconds * (t.kind == Moment::Milliseconds ? 1000. : 1.), 6, t.point == ',');
    bool keep = style == "keep";
    if (!keep) {
        t.kind = style == "dmy" ? Moment::DayFirst : style == "us" ? Moment::MonthFirst : Moment::YearFirst;
        t.sep = style == "dmy" ? '.' : style == "us" ? '/' : '-';
        t.time = style == "iso-time";
        t.join = 'T';
        if (t.time && t.zone.empty() && style == "iso-time")
            t.join = ' ';
    }
    auto local = t.seconds + t.offset;
    if (!std::isfinite(local) || local < -62135596800. || local >= 253402300800.)
        throw std::runtime_error(pk::tr("Дата выходит за допустимые границы."));
    int64_t micros = std::llround(local * 1e6);
    auto pt = sys_time<microseconds>{microseconds{micros}};
    auto midnight = floor<days>(pt);
    year_month_day date{midnight};
    int y = int(date.year()), mo = unsigned(date.month()), d = unsigned(date.day());
    int64_t clock = (pt - midnight).count();
    int sec = clock / 1000000, remainder = clock % 1000000;
    char buf[128];
    string result;
    if (t.kind != Moment::Clock) {
        if (t.kind == Moment::YearFirst)
            snprintf(buf, sizeof(buf), "%04d%c%02d%c%02d", y, t.sep, mo, t.sep, d);
        else
            snprintf(buf, sizeof(buf), "%02d%c%02d%c%04d", t.kind == Moment::DayFirst ? d : mo, t.sep,
                     t.kind == Moment::DayFirst ? mo : d, t.sep, y);
        result = buf;
        if (!t.time && (!keep || !clock))
            return result;
        result += t.join;
    }
    snprintf(buf, sizeof(buf), "%02d:%02d:%02d", sec / 3600, sec % 3600 / 60, sec % 60);
    result += buf;
    if (remainder || t.fraction > 0) {
        snprintf(buf, sizeof(buf), "%06d", remainder);
        string sub = buf;
        while (!sub.empty() && sub.back() == '0' && int(sub.size()) > t.fraction)
            sub.pop_back();
        if (!sub.empty()) {
            result += t.point;
            result += sub;
        }
    }
    return result + t.zone;
}

} // namespace pk::studio
