#include "Codec.hpp"
#include <iconv.h>
#include <unicode/utf8.h>
#include <array>
#include <mutex>
#include <dispatch/dispatch.h>
#include <cstring>
#include <cmath>

namespace pk {
const char *name(Encoding e) {
    constexpr const char *names[] = {"Авто",         "UTF-8",        "Windows-1251", "UTF-16 LE",  "UTF-16 BE",
                                     "Windows-1252", "KOI8-R",       "DOS-866",      "ISO-8859-1", "UTF-32 LE",
                                     "UTF-32 BE",    "Mac Cyrillic", "Shift JIS",    "GB18030"};
    return e == Encoding::Auto ? pk::tr(names[0]) : names[static_cast<int>(e)];
}
const char *name(EOL line) {
    return line == EOL::LF ? "LF" : line == EOL::CRLF ? "CRLF" : "CR";
}
const char *newline(EOL line) {
    return line == EOL::LF ? "\n" : line == EOL::CRLF ? "\r\n" : "\r";
}
static View mark(Encoding e) {
    switch (e) {
    case Encoding::UTF8:
        return "\xEF\xBB\xBF"sv;
    case Encoding::UTF16LE:
        return "\xFF\xFE"sv;
    case Encoding::UTF16BE:
        return "\xFE\xFF"sv;
    case Encoding::UTF32LE:
        return "\xFF\xFE\0\0"sv;
    case Encoding::UTF32BE:
        return "\0\0\xFE\xFF"sv;
    default:
        return {};
    }
}
bool hasBOM(Encoding e) {
    return !mark(e).empty();
}
static const char *code(Encoding e) {
    constexpr const char *names[] = {"",         "UTF-8",   "CP1251",    "UTF-16LE",   "UTF-16BE",
                                     "CP1252",   "KOI8-R",  "CP866",     "ISO-8859-1", "UTF-32LE",
                                     "UTF-32BE", "CP10007", "SHIFT_JIS", "GB18030"};
    return names[static_cast<int>(e)];
}

struct Converter {
    iconv_t handle;
    Converter(Encoding from, Encoding to) : handle(iconv_open(code(to), code(from))) {
        if (handle == (iconv_t)-1)
            throw std::runtime_error(pk::tr("Система не поддерживает выбранную кодировку."));
        int yes = 1, no = 0;
        iconvctl(handle, ICONV_SET_ILSEQ_INVALID, &yes);
        iconvctl(handle, ICONV_SET_TRANSLITERATE, &no);
    }
    ~Converter() { iconv_close(handle); }
    Converter(const Converter&) = delete;
};
static string convert(View data, Encoding from, Encoding to) {
    if (data.empty())
        return {};
    Converter conv(from, to);
    string out;
    out.resize(data.size() + 64);
    size_t left = data.size(), used = 0;
    char *source = const_cast<char *>(data.data());
    while (left) {
        char *dest = out.data() + used;
        size_t freeBytes = out.size() - used;
        size_t count = iconv(conv.handle, &source, &left, &dest, &freeBytes);
        used = out.size() - freeBytes;
        if (count == size_t(-1) && errno == E2BIG) {
            out.resize(out.size() + std::max<size_t>(64, out.size() / 2));
            continue;
        }
        if (count != 0) {
            if (from == Encoding::UTF8)
                throw std::runtime_error(
                    string(pk::tr("В ")) + name(to) +
                    pk::tr(
                        " нельзя записать часть символов. Выберите UTF-8. Исходный файл сохранён без изменений."));
            throw std::runtime_error(string(pk::tr("Некорректные данные для ")) + name(from) +
                                     pk::tr(" около байта ") + std::to_string(data.size() - left + 1) +
                                     pk::tr(". Выберите другую кодировку."));
        }
    }
    out.resize(used);
    return out;
}

static bool singleByte(Encoding e) {
    return e == Encoding::Win1251 || e == Encoding::Win1252 || e == Encoding::Latin1 || e == Encoding::DOS866 ||
           e == Encoding::MacCyrillic || e == Encoding::KOI8R;
}
static bool utf16(Encoding e) {
    return e == Encoding::UTF16LE || e == Encoding::UTF16BE;
}

struct CodePage {
    std::array<uint32_t, 256> forward{};
    std::array<uint16_t, 65536> reverse{};
    explicit CodePage(Encoding page) {
        Converter c(page, Encoding::UTF8);
        for (int i = 0; i < 256; ++i) {
            char input = char(i), buf[8]{};
            char *in = &input, *out = buf;
            size_t left = 1, cap = sizeof(buf);
            auto count = iconv(c.handle, &in, &left, &out, &cap);
            auto n = int32_t(out - buf);
            if (count != 0 || left || n < 1 || n > 3)
                continue;
            int32_t at = 0;
            UChar32 cp;
            const auto *raw = reinterpret_cast<const uint8_t *>(buf);
            U8_NEXT(raw, at, n, cp);
            if (cp < 0 || cp > 65535 || at != n || reverse[cp])
                continue;
            forward[i] =
                uint32_t(raw[0]) | (uint32_t(raw[1]) << 8) | (uint32_t(raw[2]) << 16) | (uint32_t(n) << 24);
            reverse[cp] = uint16_t(i + 1);
        }
    }
};
static const CodePage& codePage(Encoding e) {
    static std::array<std::unique_ptr<CodePage>, int(Encoding::Count)> pages;
    static std::array<std::once_flag, int(Encoding::Count)> flags;
    int i = int(e);
    std::call_once(flags[i], [=] { pages[i] = std::make_unique<CodePage>(e); });
    return *pages[i];
}

// Independent chunks end on scalar boundaries, so even a split between a
// high and low surrogate cannot produce an invalid Unicode string.
static string transcode(View data, Encoding from, Encoding to) {
    if (data.empty())
        return {};
    const bool decoding = to == Encoding::UTF8;
    const auto enc = decoding ? from : to;
    if (!singleByte(enc) && !utf16(enc))
        return convert(data, from, to);
    const auto *map = singleByte(enc) ? &codePage(enc) : nullptr;
    struct Part {
        View source;
        const CodePage *page;
        bool decode, big;
        size_t capacity, count;
        std::unique_ptr<uint8_t[]> buffer;
        int trap;
    };
    std::vector<Part> jobs;
    constexpr size_t step = 2 * 1024 * 1024;
    for (size_t p = 0; p < data.size();) {
        auto end = std::min(p + step, data.size());
        if (!decoding) {
            while (end < data.size() && (uint8_t(data[end]) & 0xc0) == 0x80)
                ++end;
        } else if (!map && end < data.size()) {
            auto lead = uint8_t(data[end - (enc == Encoding::UTF16BE ? 2 : 1)]);
            if (lead >= 0xd8 && lead <= 0xdb && data.size() - end >= 2)
                end += 2;
        }
        size_t n = end - p, cap = decoding ? (map ? 3 * n + 4 : n / 2 * 3 + 4) : (map ? n : n * 2);
        jobs.push_back({data.substr(p, n), map, decoding, enc == Encoding::UTF16BE, cap, 0,
                        std::unique_ptr<uint8_t[]>(new uint8_t[cap]), 0});
        p = end;
    }
    auto run = [](void *ctx, size_t i) {
        auto& job = static_cast<Part *>(ctx)[i];
        auto text = bytes(job.source);
        size_t n = job.source.size();
        auto dst = job.buffer.get();
        if (job.page) {
            auto& m = *job.page;
            job.count = job.decode ? pk_expand(text, n, m.forward.data(), m.forward.size(), dst, job.capacity)
                                   : pk_collapse(text, n, m.reverse.data(), m.reverse.size(), dst, job.capacity);
        } else {
            job.count = job.decode ? pk_from16(text, n, job.big, dst, job.capacity)
                                   : pk_into16(text, n, job.big, dst, job.capacity);
        }
        job.trap = blood_last_trap_code();
    };
    if (jobs.size() == 1)
        run(jobs.data(), 0);
    else
        dispatch_apply_f(jobs.size(), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), jobs.data(), run);
    size_t size = 0;
    for (auto& job : jobs) {
        if (job.trap || job.count > job.capacity) {
            if (!decoding)
                throw std::runtime_error(
                    string(pk::tr("В ")) + name(to) +
                    pk::tr(" нельзя записать часть символов. Выберите UTF-8. Исходный файл не изменён."));
            throw std::runtime_error(string(pk::tr("Некорректные данные для ")) + name(from) +
                                     pk::tr(". Проверьте кодировку."));
        }
        size += job.count;
    }
    string out;
    out.reserve(size);
    for (auto& job : jobs) {
        out.append(reinterpret_cast<const char *>(job.buffer.get()), job.count);
        job.buffer.reset();
    }
    return out;
}

// Distinguish the common 8-bit Russian encodings from western European
// text. Scores reward intact words and plausible Cyrillic letter pairs.
// This heuristic is intentionally overridable in the import panel.
static double legacyScore(View text) {
    int32_t i = 0, len = static_cast<int32_t>(text.size()), prev = 0;
    double score = 0;
    int word = 0, vowels = 0, capitals = 0;
    auto finish = [&] {
        if (word >= 3 && vowels == 0)
            score -= word * 2.7;
        if (word >= 4 && capitals == word)
            score -= word * .38;
        word = 0;
        vowels = 0;
        capitals = 0;
    };
    static const std::string pairs =
        " ст но то на ен ов ни ра во ко ро пр ос го по не ал ре ка те та ли ве ан ла де ат ор ел ер ол ав ет ит "
        "ес ом ва от ог ак из од че ий ин за ар ый да ме тр ск ед ил си им ся ти пе ьн ри об нн на це мо ор сс ок "
        "ва ие рг вк др ис ра ма ль иа еп";
    const auto *raw = bytes(text);
    while (i < len) {
        UChar32 c;
        U8_NEXT(raw, i, len, c);
        if (c < 0 || (c >= 127 && c < 160) || (c >= 0x2500 && c <= 0x259f)) {
            score -= 10;
            finish();
            prev = 0;
            continue;
        }
        bool latin = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
        bool rus = (c >= 0x410 && c <= 0x44f) || c == 0x401 || c == 0x451;
        if (rus) {
            bool capital = c <= 0x42f || c == 0x401;
            if (capital) {
                c = c == 0x401 ? 0x451 : c + 32;
                capitals++;
            }
            if ((prev >= 'a' && prev <= 'z') || (prev >= 'A' && prev <= 'Z'))
                score -= 5;
            if (word > 0 && capital && capitals != word + 1)
                score -= 2.7;
            if (c == 0x44a || c == 0x44b || c == 0x44c) {
                if (word == 0)
                    score -= 3;
            }
            if (c == 0x430 || c == 0x435 || c == 0x451 || c == 0x438 || c == 0x43e || c == 0x443 || c == 0x44b ||
                c == 0x44d || c == 0x44e || c == 0x44f)
                ++vowels;
            if (word > 0) {
                char pair[4] = {char(0xc0 | (prev >> 6)), char(0x80 | (prev & 63)), char(0xc0 | (c >> 6)),
                                char(0x80 | (c & 63))};
                if (pairs.find(View(pair, 4)) != string::npos)
                    score += 2.2;
            }
            score += word ? 1.7 : .6;
            ++word;
        } else {
            if (word > 0 && latin)
                score -= 5;
            finish();
            if (c >= 0xc0 && c <= 0xff) {
                bool neighbor = (prev >= 'a' && prev <= 'z') || (prev >= 'A' && prev <= 'Z');
                score += neighbor ? 2.45 : .18;
            } else if (c >= 0x400 && c < 0x500)
                score -= 1.5;
            else if (c >= 0x80)
                score -= .15;
        }
        prev = c;
    }
    finish();
    return score;
}

static Encoding guess(View data) {
    auto sample = data.substr(0, 65536);
    if (sample.size() >= 4) {
        int zeros[4] = {}, low[4] = {};
        for (size_t i = 0; i < sample.size(); ++i) {
            if (!sample[i])
                zeros[i % 4]++;
            if ((uint8_t)sample[i] < 10)
                low[i % 4]++;
        }
        auto n = static_cast<int>(sample.size() / 4);
        if ((data.size() % 4) == 0 && n > 0) {
            if (zeros[2] + zeros[3] > 1.85 * n && zeros[0] < n * .45)
                return Encoding::UTF32LE;
            if (zeros[0] + zeros[1] > 1.85 * n && zeros[3] < n * .45)
                return Encoding::UTF32BE;
        }
        if ((data.size() % 2) == 0) {
            if (low[1] + low[3] > n * 1.35 && low[0] + low[2] < n * .85)
                return Encoding::UTF16LE;
            if (low[0] + low[2] > n * 1.35 && low[1] + low[3] < n * .85)
                return Encoding::UTF16BE;
        }
    }
    bool utf = pk_utf8(bytes(data), data.size());
    checkBlood();
    if (utf)
        return Encoding::UTF8;
    if (sample.size() < data.size()) {
        size_t i = 0;
        while (i < data.size() && uint8_t(data[i]) < 128)
            ++i;
        if (i >= sample.size())
            sample = data.substr(i, 65536);
    }
    double maxScore = -1e30;
    auto encoding = Encoding::Latin1;
    for (auto e : {Encoding::Win1252, Encoding::Win1251, Encoding::KOI8R, Encoding::DOS866, Encoding::MacCyrillic,
                   Encoding::Latin1}) {
        try {
            auto decoded = convert(sample, e, Encoding::UTF8);
            double score = legacyScore(decoded);
            if (e == Encoding::Win1251)
                score += .1;
            if (e == Encoding::Win1252)
                score += .2;
            if (score > maxScore) {
                maxScore = score;
                encoding = e;
            }
        } catch (const std::runtime_error&) {
        }
    }
    return encoding;
}

void decode(Source& source, Encoding request) {
    auto& data = source.text;
    auto& f = source.format;
    Encoding enc = request;
    for (auto e : {Encoding::UTF32LE, Encoding::UTF32BE, Encoding::UTF8, Encoding::UTF16LE, Encoding::UTF16BE}) {
        if ((enc == Encoding::Auto || enc == e) && data.starts_with(mark(e))) {
            enc = e;
            f.bom = true;
            data.remove_prefix(mark(e).size());
            break;
        }
    }
    if (enc == Encoding::Auto)
        enc = guess(data);
    else if (enc == Encoding::UTF8 && !pk_utf8(bytes(data), data.size())) {
        checkBlood();
        throw std::runtime_error(pk::tr("Файл содержит недопустимые байты UTF-8. Выберите другую кодировку."));
    }
    if (enc != Encoding::UTF8) {
        auto converted = std::make_shared<const string>(transcode(data, enc, Encoding::UTF8));
        data = *converted;
        source.backing = std::move(converted);
    }
    if (data.find('\0') != string::npos)
        throw std::runtime_error(pk::tr(
            "В тексте есть нулевые байты. Проверьте кодировку и убедитесь, что это текстовый файл CSV или TSV."));
    f.encoding = enc;
}
void encode(string& data, const Format& f) {
    if (f.encoding != Encoding::UTF8) {
        string encoded = transcode(data, Encoding::UTF8, f.encoding);
        // Some system converters substitute a character even in strict mode.
        // Never allow such a substitution to damage the user's document.
        if (transcode(encoded, f.encoding, Encoding::UTF8) != data)
            throw std::runtime_error(string(pk::tr("Часть символов изменится при записи в ")) + name(f.encoding) +
                                     pk::tr(". Выберите UTF-8."));
        data.swap(encoded);
    }
    if (f.bom && hasBOM(f.encoding))
        data.insert(0, mark(f.encoding));
}
} // namespace pk
