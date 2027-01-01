#include "Table.hpp"
#include "Codec.hpp"
#include <array>
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/mman.h>
#include <sys/types.h>
#include <sys/param.h>
#include <copyfile.h>

namespace pk {
namespace {
struct File {
    int fd = -1;
    explicit File(int fd) : fd(fd) {}
    File(const File&) = delete;
    ~File() {
        if (fd >= 0)
            ::close(fd);
    }
};
[[noreturn]] void ioError(const char *text) {
    int e = errno;
    throw std::runtime_error(string(text) + " (" + strerror(e) + ").");
}
Stamp stampOf(const struct stat& st) {
    return {uint64_t(st.st_dev), st.st_ino, uint64_t(st.st_size), st.st_mtimespec.tv_sec, st.st_mtimespec.tv_nsec};
}
bool typed(View text) {
    if (text.empty())
        return false;
    bool digit = false;
    for (unsigned char c : text) {
        if (c >= '0' && c <= '9')
            digit = true;
        else if (c != '-' && c != '.' && c != ',' && c != '/' && c != '+' && c != ' ' && c != ':' && c != '%')
            return false;
    }
    return digit;
}
bool detectHeader(const std::shared_ptr<const Source>& src) {
    if (src->records.size() < 2)
        return false;
    Id n = std::min<Id>(src->records[0].width, 120);
    Table t(src);
    Reader rd(t);
    rd.select(0);
    std::vector<string> names;
    std::unordered_set<string> unique;
    int known = 0, numbers = 0, empty = 0, hints = 0;
    static const std::unordered_set<string> keys = {
        "id",          "uuid",    "sku",          "uid",      "name",      "title",    "date",     "value",
        "price",       "email",   "phone",        "time",     "country",   "city",     "amount",   "address",
        "description", "company", "code",         "url",      "category",  "status",   "product",  "first_name",
        "last_name",   "№",       "Код",          "Имя",      "Фамилия",   "ФИО",      "Номер",    "Дата",
        "Время",       "Сумма",   "Наименование", "Название", "Город",     "Страна",   "Описание", "Телефон",
        "Адрес",       "Артикул", "Товар",        "Почта",    "Цена",      "Статус",   "Регион",   "Продажи",
        "Количество",  "город",   "имя",          "дата",     "цена",      "название", "код",      "сумма",
        "телефон",     "адрес",   "товар",        "фамилия",  "количество"};
    for (Id c = 0; c < n; c++) {
        auto value = rd.value(c);
        if (value.size() > 4096)
            return false;
        auto v = string(value);
        names.push_back(v);
        if (v.empty())
            ++empty;
        if (typed(v))
            ++numbers;
        unique.insert(v);
        for (char& ch : v)
            if (ch >= 'A' && ch <= 'Z')
                ch += 32;
        if (keys.contains(v))
            ++known;
    }
    if (numbers * 2 > int(n) || empty * 2 >= int(n) || unique.size() * 2 < n)
        return false;
    if (known > 0)
        return true;
    std::vector<unsigned> filled(n), numeric(n);
    for (Id r = 1; r < std::min<Id>(9, t.height()); ++r) {
        rd.select(r);
        for (Id c = 0; c < n; ++c) {
            auto v = rd.value(c);
            if (!v.empty()) {
                ++filled[c];
                if (typed(v))
                    ++numeric[c];
            }
        }
    }
    for (Id c = 0; c < n; ++c) {
        if (!typed(names[c]) && !names[c].empty() && filled[c] && numeric[c] * 2 > filled[c])
            ++hints;
    }
    return known > 0 || (hints > 0 && numbers == 0);
}
std::shared_ptr<Source> readData(std::shared_ptr<Source> src, Options o, const Cancel& cancel) {
    src->fileBytes = src->text.size();
    auto& f = src->format;
    decode(*src, o.encoding);
    poll(cancel);
    const auto data = src->text;
    size_t cursor = 0;
    if (o.recognizeDirective && data.size() >= 6 && (data[0] == 's' || data[0] == 'S') &&
        (data[1] == 'e' || data[1] == 'E') && (data[2] == 'p' || data[2] == 'P') && data[3] == '=' &&
        uint8_t(data[4]) < 128 && (data[5] == '\r' || data[5] == '\n')) {
        if (!o.separator)
            o.separator = uint8_t(data[4]);
        f.directive = true;
        cursor = (data[5] == '\r' && data.size() > 6 && data[6] == '\n') ? 7 : 6;
    }
    src->preamble = cursor;
    auto remaining = View(data).substr(cursor);
    size_t sample = std::min<size_t>(131072, remaining.size());
    if (remaining.size() > sample && remaining.substr(0, sample).find_first_of("\r\n") == View::npos) {
        // A very large first field can hide every delimiter past 128 KiB.
        // Include at least one full physical line before guessing.
        auto end = remaining.find_first_of("\r\n", sample);
        sample = end == View::npos ? remaining.size() : end + 1;
    }
    uint32_t dialect = pk_sniff(bytes(data) + cursor, sample, o.hint, o.separator, o.quote);
    checkBlood();
    f.separator = dialect & 255;
    f.quote = (dialect >> 8) & 255;
    if (!f.separator || f.separator == '\r' || f.separator == '\n' || f.separator >= 128 || f.separator == f.quote)
        throw std::runtime_error(pk::tr("Используйте разные символы для разделителя и кавычек."));
    if (data.size() == cursor && f.directive)
        f.line = cursor == 7 ? EOL::CRLF : data[5] == '\r' ? EOL::CR : EOL::LF;
    f.finalEOL = !data.empty() && (data.back() == '\n' || data.back() == '\r');
    std::array<Id, 3> breaks{};
    std::array<Id, 256> histogram{};
    std::unordered_map<Id, Id> wide;
    Id largest = 0, nonEmpty = 0;
    auto& records = src->records;
    constexpr size_t batch = 65536;
    while (cursor < data.size()) {
        poll(cancel);
        auto prev = records.size();
        size_t cap = std::min(batch, data.size() - cursor);
        if (prev == 0 && cap == batch) {
            records.reserve(std::max<size_t>(batch, std::min<size_t>(data.size() / 64 + 512, 16 * 1024 * 1024)));
        }
        records.resize(prev + cap);
        auto n = pk_index(bytes(data), data.size(), cursor, f.separator, f.quote, records.data() + prev, cap);
        checkBlood();
        if (n == 0 || n > cap)
            throw std::runtime_error(
                pk::tr("Не удалось построить индекс. Проверьте разделители и размер записи."));
        if (n + prev > maxRows)
            throw std::runtime_error(pk::tr("Слишком много строк."));
        records.resize(prev + n);
        for (size_t j = prev; j < prev + n; ++j) {
            auto& rec = records[j];
            if (rec.width & 0x80000000u) {
                src->malformed++;
                rec.width &= 0x7fffffff;
            }
            if (rec.width > maxColumns)
                throw std::runtime_error(pk::tr("Больше 1 048 576 полей в строке. Проверьте формат CSV."));
            if (!rec.width || rec.offset != cursor || rec.length > data.size() - cursor)
                throw std::runtime_error(pk::tr("Повреждён индекс CSV."));
            src->width = std::max(src->width, rec.width);
            if (rec.length) {
                ++nonEmpty;
                Id count = rec.width < 256 ? ++histogram[rec.width] : ++wide[rec.width];
                if (count > largest) {
                    largest = count;
                    src->modalWidth = rec.width;
                }
            }
            cursor = rec.offset + rec.length;
            if (cursor < data.size()) {
                if (data[cursor] == '\r') {
                    ++cursor;
                    if (cursor < data.size() && data[cursor] == '\n') {
                        ++cursor;
                        ++breaks[1];
                    } else
                        ++breaks[2];
                } else if (data[cursor] == '\n') {
                    ++cursor;
                    ++breaks[0];
                } else
                    throw std::runtime_error(pk::tr("Некорректная граница записи."));
            }
        }
        if (prev == 0 && cursor < data.size() && n > 1000) {
            size_t estimate = static_cast<size_t>(double(n) * data.size() / cursor);
            if (estimate > records.capacity() && estimate < maxRows)
                records.reserve(estimate + batch);
        }
    }
    src->irregular = nonEmpty - largest;
    src->mixedEOL = (int(breaks[0] > 0) + int(breaks[1] > 0) + int(breaks[2] > 0)) > 1;
    if (breaks[0] || breaks[1] || breaks[2])
        f.line = static_cast<EOL>(std::max_element(breaks.begin(), breaks.end()) - breaks.begin());
    src->header = detectHeader(src);
    return src;
}
} // namespace
Stamp statFile(const string& path) {
    struct stat s{};
    if (::stat(path.c_str(), &s))
        ioError(pk::tr("Не удалось проверить файл"));
    return stampOf(s);
}
View Source::originalBreak(Id row) const {
    if (row >= records.size())
        return {};
    auto& rec = records[row];
    size_t at = rec.offset + rec.length;
    return View(text).substr(at, (row + 1 == records.size() ? text.size() : records[row + 1].offset) - at);
}
std::shared_ptr<const Source> parse(string data, Options o, const Cancel& cancel) {
    auto src = std::make_shared<Source>();
    auto buffer = std::make_shared<const string>(std::move(data));
    src->text = *buffer;
    src->backing = std::move(buffer);
    return readData(std::move(src), o, cancel);
}
std::shared_ptr<const Source> load(const string& path, Options o, const Cancel& cancel) {
    File file(::open(path.c_str(), O_RDONLY | O_CLOEXEC | O_NONBLOCK));
    if (file.fd < 0)
        ioError(pk::tr("Не удалось открыть файл"));
    struct stat st{};
    if (fstat(file.fd, &st))
        ioError(pk::tr("Не удалось определить размер файла"));
    if (!S_ISREG(st.st_mode))
        throw std::runtime_error(pk::tr("Выберите обычный текстовый файл."));
    if (st.st_size < 0 || uint64_t(st.st_size) > string{}.max_size())
        throw std::runtime_error(pk::tr("Файл слишком большой."));
    auto original = stampOf(st);
    auto src = std::make_shared<Source>();
    const size_t size = original.size;
    char *buffer = nullptr;
    // Do not mmap the user's inode. Another editor can truncate it while it
    // is open, which would otherwise cause SIGBUS while scrolling or saving.
    if (size >= 1024 * 1024) {
        void *pages = mmap(nullptr, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (pages == MAP_FAILED)
            ioError(pk::tr("Не удалось выделить память для файла"));
        buffer = static_cast<char *>(pages);
        src->backing = std::shared_ptr<char>(buffer, [size](char *data) { munmap(data, size); });
    } else {
        auto small = std::make_shared<string>(size, '\0');
        buffer = small->data();
        src->backing = std::move(small);
    }
    size_t done = 0;
    while (done < size) {
        poll(cancel);
        auto n = read(file.fd, buffer + done, std::min<size_t>(size - done, 8 << 20));
        if (n < 0 && errno == EINTR)
            continue;
        if (n < 0)
            ioError(pk::tr("Не удалось прочитать файл"));
        if (!n)
            throw Conflict(pk::tr("Во время чтения файл изменился. Откройте его заново."));
        done += n;
    }
    if (fstat(file.fd, &st) || stampOf(st) != original)
        throw Conflict(pk::tr("Во время чтения файл изменился. Откройте его заново."));
    if (!o.hint) {
        auto ext = path.substr(path.rfind('.') == string::npos ? path.size() : path.rfind('.'));
        for (char& c : ext)
            if (c >= 'A' && c <= 'Z')
                c += 'a' - 'A';
        if (ext == ".tsv" || ext == ".tab")
            o.hint = '\t';
        if (ext == ".psv")
            o.hint = '|';
    }
    if (size >= 1024 * 1024 && mprotect(buffer, size, PROT_READ))
        ioError(pk::tr("Не удалось защитить память документа"));
    src->text = View(buffer, size);
    auto s = readData(std::move(src), o, cancel);
    s->stamp = original;
    return s;
}
void appendEncoded(string& dst, View value, const Format& f, bool force) {
    size_t offset = dst.size();
    if (value.size() > (dst.max_size() - offset - 2) / 2)
        throw std::length_error(pk::tr("Слишком большое значение."));
    dst.resize(offset + value.size() * 2 + 2);
    auto n = pk_encode(bytes(value), value.size(), f.separator, f.quote, force, storage(dst) + offset,
                       dst.size() - offset);
    checkBlood();
    if (n == UINT64_MAX)
        throw std::runtime_error(
            pk::tr("В ячейке есть разделитель или перенос строки. Включите кавычки при сохранении."));
    if (n > dst.size() - offset)
        throw std::runtime_error(pk::tr("Не удалось записать поле CSV."));
    dst.resize(offset + n);
}
string serialize(const Table& t, const Cancel& cancel) {
    auto& src = *t.source;
    auto f = t.output;
    if (f.separator == f.quote || !f.separator || f.separator >= 128 || f.separator == '\n' || f.separator == '\r')
        throw std::runtime_error(pk::tr("Недопустимый разделитель CSV."));
    bool same = f.separator == src.format.separator && f.quote == src.format.quote;
    bool rawRows = same && t.cols.identity() && t.width() == src.width;
    bool keepBreaks = !t.normalizeLines && f.line == src.format.line;
    string out;
    out.reserve(src.text.size() + 256);
    if (f.directive) {
        if (keepBreaks && src.preamble && src.text[4] == char(f.separator))
            out.append(src.text.substr(0, src.preamble));
        else {
            out += "sep=";
            out += char(f.separator);
            out += newline(f.line);
        }
    }
    const bool untouchedEmpty =
        src.backing && src.records.empty() && t.edits.empty() && t.height() == 1 && t.width() == 1;
    Reader rd(t);
    for (Id r = 0; !untouchedEmpty && r < t.height(); ++r) {
        if ((r & 8191) == 0)
            poll(cancel);
        Id id = t.rows[r];
        bool endLine = r + 1 < t.height() || f.finalEOL;
        auto at = out.size();
        if (rawRows && id < src.records.size() && !t.edits.lookup(id))
            out.append(src.raw(id));
        else {
            rd.select(r);
            Id width = rd.count();
            for (Id c = 0; c < width; ++c) {
                if (c)
                    out.push_back(f.separator);
                if (same && rd.original(c))
                    out.append(rd.raw(c));
                else
                    appendEncoded(out, rd.value(c), f);
            }
        }
        if (!r && !f.directive) {
            // Moving a data row to the top must not turn its first value into
            // a byte order mark or an Excel delimiter declaration on reopen.
            bool directive = endLine && out.size() == 5 && (out[0] == 's' || out[0] == 'S') &&
                             (out[1] == 'e' || out[1] == 'E') && (out[2] == 'p' || out[2] == 'P') &&
                             out[3] == '=' && uint8_t(out[4]) < 128;
            if (directive || (!f.bom && out.starts_with("\xef\xbb\xbf"))) {
                if (!f.quote)
                    throw std::runtime_error(
                        pk::tr("Первое значение похоже на служебный заголовок. Включите кавычки при сохранении."));
                out.clear();
                rd.select(r);
                for (Id c = 0; c < rd.count(); ++c) {
                    if (c)
                        out.push_back(f.separator);
                    if (c && same && rd.original(c))
                        out.append(rd.raw(c));
                    else
                        appendEncoded(out, rd.value(c), f, !c);
                }
            }
        }
        if (!endLine && at == out.size() && r > 0) {
            if (f.quote)
                appendEncoded(out, "", f, true);
            else
                endLine = true;
        }
        if (endLine) {
            View old = keepBreaks ? src.originalBreak(id) : View{};
            if (!old.empty())
                out.append(old);
            else
                out += newline(f.line);
        }
    }
    poll(cancel);
    encode(out, f);
    return out;
}

Stamp save(const Table& table, const string& path, std::optional<Stamp> expected, const Cancel& cancel) {
    auto out = serialize(table, cancel);
    return writeAtomic(out, path, expected, cancel);
}

Stamp writeAtomic(View out, const string& path, std::optional<Stamp> expected, const Cancel& cancel,
                  const string& stagingFolder) {
    poll(cancel);
    auto pos = path.rfind('/');
    string parent =
        stagingFolder.empty() ? (pos == string::npos ? "" : path.substr(0, pos + 1)) : stagingFolder + "/";
    string temp = parent + ".bloodcsv-XXXXXXXX";
    File target(mkstemp(temp.data()));
    if (target.fd < 0)
        ioError(pk::tr("Не удалось создать временный файл рядом с оригиналом"));
    struct Cleanup {
        const string& name;
        bool active = true;
        ~Cleanup() {
            if (active)
                ::unlink(name.c_str());
        }
    } cleanup{temp};
    size_t done = 0;
    while (done < out.size()) {
        poll(cancel);
        auto n = write(target.fd, out.data() + done, std::min<size_t>(out.size() - done, 8 << 20));
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            ioError(pk::tr("Ошибка записи на диск"));
        done += n;
    }
    struct stat existing{};
    bool exists = lstat(path.c_str(), &existing) == 0;
    if (exists && !S_ISREG(existing.st_mode))
        throw Conflict(pk::tr("Выберите другое имя для сохранения. Путь не является обычным файлом."));
    const bool mustBeNew = expected && *expected == Stamp{};
    if (expected && (mustBeNew ? exists : (!exists || stampOf(existing) != *expected)))
        throw Conflict(pk::tr("Файл изменён или удалён другой программой."));
    if (exists) {
        File old(::open(path.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW));
        if (old.fd >= 0)
            fcopyfile(old.fd, target.fd, nullptr, COPYFILE_XATTR | COPYFILE_ACL);
        if (fchmod(target.fd, existing.st_mode & 0777))
            ioError(pk::tr("Не удалось сохранить права доступа"));
    }
    if (fsync(target.fd))
        ioError(pk::tr("Не удалось завершить запись"));
    poll(cancel);
    if (expected && !mustBeNew && (lstat(path.c_str(), &existing) || stampOf(existing) != *expected))
        throw Conflict(pk::tr("Файл изменён или удалён другой программой."));
    if (mustBeNew) {
        if (renamex_np(temp.c_str(), path.c_str(), RENAME_EXCL)) {
            if (errno == EEXIST)
                throw Conflict(pk::tr("Рядом появился одноимённый файл. Выберите другое имя."));
            ioError(pk::tr("Не удалось создать файл"));
        }
    } else if (rename(temp.c_str(), path.c_str()))
        ioError(pk::tr("Не удалось заменить файл"));
    cleanup.active = false;
    struct stat actual{};
    if (fstat(target.fd, &actual))
        ioError(pk::tr("Не удалось проверить сохранённый файл"));
    return stampOf(actual);
}
} // namespace pk
