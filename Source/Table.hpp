#pragma once
#include "bloodCSVCore.h"
#include "Language.hpp"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace pk {
using namespace std::literals;
using std::string;
using View = std::string_view;
using Id = uint32_t;
using Address = uint64_t;
using Record = bloodcsv_PKRecord;
using Field = bloodcsv_PKField;
constexpr Id none = UINT32_MAX;
constexpr Id maxColumns = 1u << 20;
constexpr Id maxRows = 1u << 30;
inline View preview(View value, size_t limit) {
    if (value.size() <= limit)
        return value;
    while (limit && (uint8_t(value[limit]) & 0xc0) == 0x80)
        --limit;
    return value.substr(0, limit);
}
inline Address addr(Id row, Id col) {
    return (Address(row) << 32) | col;
}
inline Id rowOf(Address a) {
    return a >> 32;
}
inline Id colOf(Address a) {
    return a & UINT32_MAX;
}
inline const uint8_t *bytes(View s) {
    return reinterpret_cast<const uint8_t *>(s.data());
}
inline uint8_t *storage(string& s) {
    return reinterpret_cast<uint8_t *>(s.data());
}
inline void checkBlood() {
    if (blood_last_trap_code())
        throw std::runtime_error(pk::tr("Ошибка ядра Blood. Операция прервана."));
}

struct Cancelled {};
using Cancel = std::shared_ptr<std::atomic_bool>;
inline void poll(const Cancel& flag) {
    if (flag && flag->load(std::memory_order_relaxed))
        throw Cancelled{};
}

enum class Encoding : uint8_t {
    Auto,
    UTF8,
    Win1251,
    UTF16LE,
    UTF16BE,
    Win1252,
    KOI8R,
    DOS866,
    Latin1,
    UTF32LE,
    UTF32BE,
    MacCyrillic,
    ShiftJIS,
    GB18030,
    Count
};
enum class EOL : uint8_t { LF, CRLF, CR };
const char *name(Encoding);
const char *name(EOL);
const char *newline(EOL);
bool hasBOM(Encoding);
struct Format {
    Encoding encoding = Encoding::UTF8;
    uint8_t separator = ',';
    uint8_t quote = '"';
    EOL line = EOL::LF;
    bool bom = false, directive = false, finalEOL = true;
    bool operator==(const Format&) const = default;
};
struct Options {
    Encoding encoding = Encoding::Auto;
    uint8_t separator = 0, quote = 255, hint = 0;
    bool recognizeDirective = true;
};
struct Stamp {
    uint64_t device = 0, ino = 0, size = 0;
    int64_t seconds = 0, nanos = 0;
    bool operator==(const Stamp&) const = default;
};
Stamp statFile(const string& path);
struct Source {
    // Stable memory, independent of the original path and its size. Large files
    // use a read-only anonymous mapping; clipboard text owns a std::string.
    std::shared_ptr<const void> backing;
    View text;
    size_t preamble = 0;
    std::vector<Record> records;
    Format format;
    Id width = 1, modalWidth = 1, irregular = 0, malformed = 0;
    bool mixedEOL = false;
    bool header = false;
    uint64_t fileBytes = 0;
    Stamp stamp;
    View raw(Id row) const {
        if (row >= records.size())
            return {};
        auto& r = records[row];
        return View(text).substr(r.offset, r.length);
    }
    View originalBreak(Id row) const;
};
std::shared_ptr<const Source> parse(string data, Options options = {}, const Cancel& cancel = {});
std::shared_ptr<const Source> load(const string& path, Options options = {}, const Cancel& cancel = {});

// A piece table for structural edits. A million untouched rows occupy a single
// run; sorted runs hold their ID permutation by shared ownership.
class Axis {
    struct Run {
        Id end, start;
        std::shared_ptr<const std::vector<Id>> permutation;
    };
    std::vector<Run> runs;
    Id next = 0;
    size_t split(Id pos);

  public:
    explicit Axis(Id count = 0);
    Id size() const { return runs.empty() ? 0 : runs.back().end; }
    Id operator[](Id pos) const;
    bool identity() const;
    Id insert(Id pos, Id count);
    void erase(Id pos, Id count);
    void reorder(std::vector<Id> ids);
    void project(std::vector<Id> ids);
    Id inverse(Id id) const;
    std::vector<Id> reverseMap(Id size) const;
};

using Cell = std::optional<string>; // nullopt means an absent cell in a ragged record
using Patch = std::map<Id, Cell>;
class Edits {
    using Page = std::unordered_map<Id, Patch>;
    std::unordered_map<Id, std::shared_ptr<Page>> pages;

  public:
    const Patch *lookup(Id id) const;
    Patch& edit(Id id);
    bool empty() const { return pages.empty(); }
    void each(const std::function<void(Id)>& cb) const;
};
struct Table {
    std::shared_ptr<const Source> source;
    Axis rows, cols;
    Edits edits;
    std::unordered_set<Id> virtualCols;
    Format output;
    bool normalizeLines = false;
    Id sortColumn = none;
    bool ascending = true;
    explicit Table(std::shared_ptr<const Source> source);
    static Table blank(Id height = 12, Id width = 6);
    Id height() const { return rows.size(); }
    Id width() const { return cols.size(); }
    string cell(Id r, Id c) const;
    void put(Id r, Id c, Cell value);
    void addRows(Id at, Id n = 1);
    void addColumns(Id at, Id n = 1, bool implicit = false);
    void removeRows(Id at, Id n = 1);
    void removeColumns(Id at, Id n = 1);
    void shift(Id row, Id col, Id count, bool right);
    void paste(Id row, Id col, const Table& from, const Cancel& cancel = {});
    size_t estimateBytes() const;
};
using Snapshot = std::shared_ptr<const Table>;

// Scratch spans for exactly one logical record. Decoding doubled quotes is
// lazy; a returned view is valid until the next call on this reader.
class Reader {
    const Table& table;
    std::vector<Field> fields;
    string scratch;
    const Patch *patch = nullptr;
    View rawLine;
    Id rowID = none;
    View decoded(View raw);

  public:
    explicit Reader(const Table& t) : table(t) {}
    void select(Id row);
    std::optional<View> one(Id row, Id col);
    bool original(Id col) const;
    View raw(Id col) const;
    View value(Id col);
    Id count() const;
    bool present(Id col) const;
};

struct Frequency {
    string text;
    Id first = 0, count = 0;
};
struct Distribution {
    std::vector<Frequency> items;
    Id total = 0, empty = 0, absent = 0, numbers = 0, omitted = 0;
    double minimum = 0, maximum = 0, sum = 0;
};
// The inspector distinguishes absent fields from empty ones. A filter
// instead compares both as empty and can restrict the values before the cap.
struct ValueFilter {
    std::function<bool(View)> accept;
    const std::set<string, std::less<>> *selected = nullptr;
};
Distribution distribution(const Table&, Id column, Id firstRow, const Cancel& cancel = {},
                          const std::vector<Id> *rows = nullptr, const ValueFilter *filter = nullptr);
std::vector<Id> matchingValues(const Distribution&, View needle, const Cancel& cancel = {});

struct Query {
    string text;
    bool sensitive = false, whole = false, regex = false;
    Id column = none, firstRow = 0;
    bool operator==(const Query&) const = default;
};
struct Results {
    Query query;
    std::vector<Address> cells;
    std::vector<Id> rows;
    bool contains(Id r, Id c) const { return std::binary_search(cells.begin(), cells.end(), addr(r, c)); }
};
std::function<bool(View)> predicate(const Query&);
std::function<string(View)> substitution(const Query&, string);
Results search(const Table&, const Query&, const Cancel& cancel = {}, const std::vector<Id> *visible = nullptr);
Table replace(const Table&, const Results&, View replacement, const Cancel& cancel = {});
string replaceValue(const Query&, View value, View replacement);
Table sorted(const Table&, Id column, bool ascending, Id firstRow, const Cancel& cancel = {});
bool number(View v, double& result);
string columnName(Id col);
std::optional<Id> columnIndex(View letters);

// For the clipboard and for export. The normal save path preserves the raw
// spans and original line breaks of untouched cells whenever possible.
void appendEncoded(string& dst, View value, const Format& format, bool force = false);
string serialize(const Table&, const Cancel& cancel = {});
Stamp writeAtomic(View bytes, const string& path, std::optional<Stamp> expected, const Cancel& cancel = {},
                  const string& stagingFolder = {});
Stamp save(const Table& table, const string& path, std::optional<Stamp> expected = {}, const Cancel& cancel = {});
struct Conflict : std::runtime_error {
    using std::runtime_error::runtime_error;
};
} // namespace pk
