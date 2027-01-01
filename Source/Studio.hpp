#pragma once
#include "Table.hpp"
#include <array>
#include <cmath>
#include <set>
#include <span>

namespace pk::studio {

using Fields = std::vector<Id>;
using Pairs = std::vector<std::pair<string, string>>;
using OptionsMap = std::map<string, string, std::less<>>;
using RowSet = std::unordered_set<Id>;

struct Condition {
    Id col = none;
    string op, value;
    bool sensitive = false;
    std::set<string, std::less<>> choices;
};
struct Rule {
    string op;
    Fields columns, keys, rightKeys, rightColumns, preferred;
    Id order = none;
    OptionsMap params;
    std::vector<Condition> conditions;
    bool any = false;
    Pairs mapping, examples;
    string get(View name, View fallback = {}) const;
    bool flag(View name) const;
    double numeric(View name, double fallback = 0) const;
    Id primary() const;
};
struct Scope {
    bool header = true;
    Id start = 0, end = none; // [start, end) in current table coordinates
    std::shared_ptr<const Results> visible;
    Id first() const { return std::max<Id>(header, start); }
};

struct Numeric {
    double value = 0;
    int scale = 0;
    bool comma = false;
};
bool decimal(View text, Numeric& out);
string renderNumber(double value, int precision = -1, bool comma = false, double step = 0, bool pad = false);
bool blank(View);
string clean(View text, bool squeeze = false, bool stripInvisible = true);
string changeCase(View text, View style);
string normalizeKey(View text, bool noCase, bool noSpace);
string canonicalHeader(View text);
struct Moment {
    double seconds = 0;
    enum Kind { Seconds, Milliseconds, Clock, DayFirst, YearFirst, MonthFirst } kind = Seconds;
    bool time = false;
    char sep = '-';
    char join = ' ';
    char point = '.';
    int fraction = 0;
    int offset = 0;
    string zone;
};
bool timestamp(View, Moment&, bool monthFirst = false);
string renderTime(Moment, View style = "keep");
struct ResultValue {
    string text;
    string problem;
    bool unchanged = false;
    ResultValue(string text = {}) : text(std::move(text)) {}
    static ResultValue invalid(View problem);
    static ResultValue skip();
};
struct ExampleRule {
    string kind, a, b, label;
    ResultValue apply(View value) const;
};
ExampleRule infer(const Pairs&);
class Expression {
    struct Token {
        char op;
        Id column;
        double number;
    };
    std::vector<Token> tokens;
    mutable std::vector<double> stack;

  public:
    Expression(const Table&, bool, View);
    bool evaluate(Reader&, double&) const;
};
Id resolve(const Table&, bool header, View reference);
std::vector<string> titles(const Table&, bool);
class Transformer {
    struct Impl;
    std::shared_ptr<Impl> impl;

  public:
    Transformer(const Rule&, const Table&, bool header);
    ResultValue operator()(Reader&, Id col, Id index) const;
    std::vector<string> split(View) const;
    string hint() const;
};

enum class Kind : uint8_t { Change, Remove, Error, Keep, Missing, Extra, Conflict, Match, Column, Total };
constexpr size_t kinds = static_cast<size_t>(Kind::Total);
const char *kindName(Kind);
const char *kindId(Kind);
struct Write {
    Id column, length;
    size_t pos;
};
struct Delta {
    Id row = none, other = none, first = 0, count = 0;
    Kind kind = Kind::Change;
    uint16_t note = 0;
    bool changes() const { return kind == Kind::Change || kind == Kind::Remove || kind == Kind::Column; }
};
struct Plan {
    Snapshot base, ref;
    bool header = false, refHeader = false;
    string op, hint;
    Fields matched;
    std::vector<string> added;
    Fields addedSources; // Optional original columns for before/after comparison.
    Id originalColumn(Id target) const {
        auto width = base->width();
        if (target < width)
            return target;
        return target - width < addedSources.size() ? addedSources[target - width] : none;
    }
    std::vector<Delta> deltas;
    std::vector<Write> writes;
    string pool;
    std::vector<string> notes{""};
    std::array<Fields, kinds> byKind;
    std::map<string, uint16_t, std::less<>> noteIDs;
    uint64_t changed = 0, issues = 0, skippedEmpty = 0, emptyInputs = 0, repeatedKeys = 0;
    double difference = 0;
    uint64_t numericCount = 0;
    Id groupCount = 0;
    bool canExclude = true;
    explicit Plan(Snapshot t, bool h) : base(std::move(t)), header(h) {}
    Delta at(Id row, Id other = none) const;
    void put(Delta&, Id col, View text);
    void finish(Delta, Kind, View note = {});
    void problem(Id row, View note, Kind kind = Kind::Error, Id other = none);
    View value(const Write&) const;
    std::span<const Write> edits(const Delta&) const;
    void index(const Cancel& = {});
    Fields rowsFor(View category, const RowSet& excluded = {}) const;
};
using Progress = std::function<void(size_t, size_t)>;
Condition quickCondition(Id col, View text);
std::function<bool(View)> conditionTest(const Condition&);
Fields selectRows(const Table&, const Scope&, const Rule&, const Cancel& = {});
Plan prepare(Snapshot, const Scope&, const Rule&, Snapshot other = {}, bool otherHeader = true,
             const Cancel& = {});
Snapshot materialize(const Plan&, const RowSet& excluded = {}, const Cancel& = {});
Snapshot project(Snapshot t, const Fields& rows, bool header);
Snapshot audit(const Plan&, View category, const RowSet& excluded = {}, const Cancel& = {});
Snapshot makeTable(const std::vector<string>& header, const std::function<bool(std::vector<string>&)>& next,
                   const Cancel& = {});
void group(Plan&, const Rule&, const Cancel&);
void compare(Plan&, const Rule&, const Cancel&);
void sync(Plan&, const Rule&, const Cancel&);
void special(Plan&, const Rule&, const Cancel&);
Snapshot mergeTables(Snapshot first, const std::vector<string>& paths, bool header, bool sourceColumn,
                     View firstName, const Cancel& cancel = {}, const Progress& progress = {});
struct Part {
    string name;
    Fields rows;
};
std::vector<Part> partition(const Table&, bool header, Id col, Id perPart, const Cancel& cancel = {});
struct Point {
    Id row;
    double x, y;
    bool start = false;
};
struct Plot {
    std::vector<Point> points;
    double x0 = 0, x1 = 0, y0 = 0, y1 = 0;
    size_t valid = 0, bad = 0;
    bool time = false;
};
Plot plot(const Table&, const Fields& rows, Id x, Id y, bool gps, size_t buckets, const Cancel& cancel = {});
Fields timeRange(const Table&, const Fields&, Id x, double a, double b, const Cancel& cancel = {});
double unitFactor(View name);
} // namespace pk::studio
