#import "StudioJSON.h"
#include <filesystem>
using namespace pk;
using namespace pk::studio;
namespace pk::ui {
NSDictionary *object(id value) {
    if (!value || value == NSNull.null)
        return @{};
    if (![value isKindOfClass:NSDictionary.class])
        throw std::runtime_error(pk::tr("Ожидается набор параметров."));
    return (NSDictionary *)value;
}
NSArray *list(id value) {
    if (!value || value == NSNull.null)
        return @[];
    if (![value isKindOfClass:NSArray.class])
        throw std::runtime_error(pk::tr("Ожидается список параметров."));
    return (NSArray *)value;
}
string text(id value) {
    if (!value || value == NSNull.null)
        return {};
    if ([value isKindOfClass:NSString.class])
        return UTF(value);
    if ([value isKindOfClass:NSNumber.class])
        return UTF([value stringValue]);
    throw std::runtime_error(pk::tr("Некорректное значение."));
}
Id column(id value) {
    if (!value || value == NSNull.null)
        return none;
    if (![value isKindOfClass:NSNumber.class])
        throw std::runtime_error(pk::tr("Проверьте номер столбца."));
    double n = [value doubleValue];
    if (n == -1)
        return none;
    if (n < 0 || n > none || n != floor(n))
        throw std::runtime_error(pk::tr("Проверьте номер столбца."));
    return Id(n);
}
bool flag(id value) {
    if ([value isKindOfClass:NSNumber.class])
        return [value boolValue];
    return text(value) == "true" || text(value) == "1";
}
Fields indices(id value) {
    Fields fields;
    for (id item in list(value))
        fields.push_back(column(item));
    return fields;
}
static Pairs pairs(id value) {
    Pairs result;
    for (id pair in list(value)) {
        auto items = list(pair);
        if (items.count != 2)
            throw std::runtime_error(pk::tr("Укажите обе части замены."));
        result.emplace_back(text(items[0]), text(items[1]));
    }
    return result;
}
Rule ruleFrom(id value) {
    NSDictionary *o = object(value);
    Rule rule;
    rule.op = text(o[@"op"]);
    if (rule.op.empty())
        throw std::runtime_error(pk::tr("Выберите действие."));
    rule.order = column(o[@"order"]);
    rule.preferred = indices(o[@"preferred"]);
    rule.columns = indices(o[@"columns"]);
    rule.keys = indices(o[@"keys"]);
    rule.rightKeys = indices(o[@"rightKeys"]);
    rule.rightColumns = indices(o[@"rightColumns"]);
    rule.any = flag(o[@"any"]);
    auto params = object(o[@"params"]);
    for (id k in params)
        rule.params[text(k)] = text(params[k]);
    rule.examples = pairs(o[@"examples"]);
    rule.mapping = pairs(o[@"mapping"]);
    for (id item in list(o[@"conditions"])) {
        auto obj = object(item);
        Condition c;
        c.col = column(obj[@"col"]);
        c.op = text(obj[@"op"]);
        c.value = text(obj[@"value"]);
        c.sensitive = flag(obj[@"sensitive"]);
        for (id v in list(obj[@"choices"]))
            c.choices.insert(text(v));
        rule.conditions.push_back(std::move(c));
        if (rule.conditions.size() > 128)
            throw std::runtime_error(pk::tr("Слишком много условий."));
    }
    return rule;
}
std::vector<Step> stepsFrom(id value) {
    std::vector<Step> steps;
    for (id entry in list(value)) {
        auto d = object(entry);
        Step step;
        step.header = flag(d[@"header"]);
        step.name = text(d[@"name"]);
        step.rule = ruleFrom(d[@"rule"]);
        for (id v in list(d[@"bindings"])) {
            auto item = list(v);
            if (item.count != 2)
                throw std::runtime_error(pk::tr("Нарушена привязка столбцов в рецепте."));
            step.bindings[column(item[0])] = text(item[1]);
        }
        step.referenceHeader = flag(d[@"referenceHeader"]);
        for (id v in list(d[@"refBindings"])) {
            auto item = list(v);
            if (item.count != 2)
                throw std::runtime_error(pk::tr("Нарушена привязка полей второго файла."));
            step.refBindings[column(item[0])] = text(item[1]);
        }
        steps.push_back(std::move(step));
    }
    if (steps.empty() || steps.size() > 100)
        throw std::runtime_error(pk::tr("Добавьте от 1 до 100 шагов."));
    return steps;
}
NSDictionary *describe(Snapshot t, bool header, Id start, Id active) {
    auto result = [NSMutableArray array];
    Reader rd(*t);
    Id end = std::min(t->width(), start + std::min<Id>(t->width(), 4096));
    if (start > t->width())
        throw std::runtime_error(pk::tr("Неверный диапазон столбцов."));
    Fields cols;
    for (Id c = start; c < end; ++c)
        cols.push_back(c);
    if (active < t->width() && active >= end)
        cols.push_back(active);
    struct Sample {
        string title, value;
        Id count = 0, numbers = 0, dates = 0;
    };
    std::vector<Sample> samples(cols.size());
    if (header) {
        rd.select(0);
        for (Id j = 0; j < cols.size(); ++j)
            samples[j].title = preview(rd.value(cols[j]), 2048);
    }
    Id rows = std::min<Id>(t->height(), t->width() > 16384 ? 4 : 48);
    for (Id r = header; r < rows; ++r) {
        rd.select(r);
        for (Id j = 0; j < cols.size(); ++j) {
            auto v = rd.value(cols[j]);
            if (v.empty())
                continue;
            auto& s = samples[j];
            if (!s.count)
                s.value = preview(v, 128);
            s.count++;
            Numeric n;
            Moment m;
            if (decimal(v, n))
                s.numbers++;
            else if (timestamp(v, m))
                s.dates++;
        }
    }
    for (Id j = 0; j < cols.size(); ++j) {
        auto& s = samples[j];
        [result addObject:@{
            @"id" : @(cols[j]),
            @"letter" : NSStr(columnName(cols[j])),
            @"title" : NSStr(s.title),
            @"sample" : NSStr(s.value),
            @"type" : s.numbers && s.numbers * 2 >= s.count ? @"number"
            : s.dates && s.dates * 2 >= s.count             ? @"date"
                                                            : @"text"
        }];
    }
    return @{
        @"columns" : result,
        @"width" : @(t->width()),
        @"height" : @(t->height() - Id(header)),
        @"header" : @(header),
        @"encoding" : NSStr(name(t->output.encoding)),
        @"delimiter" : SepName(t->output.separator)
    };
}
NSArray *samples(const Table& t, bool header, Id limit) {
    auto rows = [NSMutableArray array];
    Reader rd(t);
    for (Id i = header; i < std::min<Id>(t.height(), Id(header) + limit); ++i) {
        rd.select(i);
        auto values = [NSMutableArray array];
        for (Id c = 0; c < std::min<Id>(t.width(), 24); ++c)
            [values addObject:NSStr(preview(rd.value(c), 192))];
        [rows addObject:values];
    }
    return rows;
}
NSDictionary *page(const Plan& p, View category, Id offset) {
    constexpr Id limit = 60;
    const Fields *subset = nullptr;
    for (size_t j = 0; j < kinds; ++j)
        if (category == kindId(Kind(j)))
            subset = &p.byKind[j];
    auto rows = [NSMutableArray array];
    size_t n = subset ? subset->size() : p.deltas.size();
    size_t start = size_t(offset) * limit;
    Reader rd(*p.base);
    for (size_t j = start; j < std::min(n, start + limit); ++j) {
        Id idx = subset ? (*subset)[j] : Id(j);
        auto& d = p.deltas[idx];
        auto edits = [NSMutableArray array];
        Id r = d.row;
        bool col = d.kind == Kind::Column;
        if (r != none && d.count)
            rd.select(r);
        double difference = 0;
        for (auto& w : p.edits(d)) {
            if (edits.count == 4 && !p.numericCount)
                break;
            Id source = p.originalColumn(w.column);
            View before = source != none ? rd.value(source) : View{};
            if (p.numericCount) {
                Numeric a, b;
                if (decimal(before, a) && decimal(p.value(w), b))
                    difference += b.value - a.value;
            }
            if (edits.count == 4)
                continue;
            [edits addObject:@[
                @(w.column), NSStr(preview(before, 512)), NSStr(preview(p.value(w), 512)), @(before.size() > 512),
                @(w.length > 512), @(source == none ? -1 : int(source))
            ]];
        }
        NSString *context = @"";
        if (col)
            context = NSStr(columnName(d.other));
        else if (!d.count) {
            auto t = r == none ? p.ref : p.base;
            Id row = r == none ? d.other : r;
            if (t && row < t->height()) {
                Reader rr(*t);
                rr.select(row);
                auto parts = [NSMutableArray array];
                for (Id c = 0; c < t->width() && parts.count < 5; ++c) {
                    auto v = rr.value(c);
                    if (!v.empty())
                        [parts addObject:NSStr(preview(v, 90))];
                }
                context = [parts componentsJoinedByString:@"  ·  "];
            }
        }
        [rows addObject:@{
            @"id" : @(idx),
            @"kind" : NSStr(kindId(d.kind)),
            @"canChange" : @(d.changes() && p.canExclude),
            @"row" : r == none ? @(-1) : @(r + !p.header),
            @"other" : d.other == none || col ? @(-1) : @(d.other + !(p.ref ? p.refHeader : p.header)),
            @"column" : col ? @(d.other) : @(-1),
            @"note" : NSStr(p.notes.at(d.note)),
            @"edits" : edits,
            @"count" : @(d.count),
            @"context" : context,
            @"difference" : @(std::isfinite(difference) ? difference : 0)
        }];
    }
    return @{@"rows" : rows, @"page" : @(offset), @"pages" : @((n + limit - 1) / limit), @"total" : @(n)};
}
// Read long values on demand. A wide row is never sent to WebKit in full.
// UTF-8 fragments meet at code point boundaries even for a four-byte scalar.
NSDictionary *inspect(const Plan& p, Id index, Id pageNumber, Id part) {
    constexpr size_t fields = 12, chunk = 32768;
    if (index >= p.deltas.size())
        throw std::runtime_error(pk::tr("Строка недоступна."));
    auto& d = p.deltas[index];
    auto table = d.row == none ? p.ref : p.base;
    auto row = d.row == none ? d.other : d.row;
    if (!table || row >= table->height())
        throw std::runtime_error(pk::tr("Нет значений для просмотра."));
    auto writes = p.edits(d);
    size_t total = d.count ? d.count : table->width();
    size_t first = size_t(pageNumber) * fields;
    if (first >= total)
        throw std::runtime_error(pk::tr("Нет такого столбца."));
    bool hasHeader = d.row == none ? p.refHeader : p.header;
    Reader rd(*table), names(*table);
    rd.select(row);
    if (hasHeader)
        names.select(0);
    size_t parts = 1;
    auto fragment = [&](View s) -> NSString * {
        parts = std::max(parts, (s.size() + chunk - 1) / chunk);
        auto boundary = [&](size_t k) {
            size_t pos = std::min(s.size(), k * chunk);
            while (pos > 0 && pos < s.size() && (uint8_t(s[pos]) & 0xc0) == 0x80)
                --pos;
            return pos;
        };
        auto start = boundary(part), end = boundary(size_t(part) + 1);
        return NSStr(s.substr(start, end - start));
    };
    auto list = [NSMutableArray array];
    for (size_t i = first; i < std::min(total, first + fields); ++i) {
        Id target = d.count ? writes[i].column : Id(i);
        Id src = d.count ? p.originalColumn(target) : target;
        auto name = columnName(target);
        if (target >= table->width())
            name += "  " + string(preview(p.added.at(target - table->width()), 1024));
        else if (hasHeader)
            name += "  " + string(preview(names.value(target), 1024));
        auto before = src == none ? View{} : rd.value(src);
        View after = d.count ? p.value(writes[i]) : View{};
        [list addObject:@{
            @"name" : NSStr(name),
            @"old" : fragment(before),
            @"next" : fragment(after),
            @"oldSize" : @(before.size()),
            @"newSize" : @(after.size())
        }];
    }
    if (part >= parts)
        throw std::runtime_error(pk::tr("Фрагмент недоступен."));
    return @{
        @"cells" : list,
        @"fields" : @(total),
        @"from" : @(first + 1),
        @"pages" : @((total + fields - 1) / fields),
        @"parts" : @(parts),
        @"page" : @(pageNumber),
        @"part" : @(part)
    };
}
NSDictionary *summary(const Plan& p) {
    auto counts = [NSMutableDictionary dictionary];
    auto names = [NSMutableArray array];
    for (size_t k = 0; k < kinds; ++k)
        counts[NSStr(kindId(Kind(k)))] = @(p.byKind[k].size());
    for (auto& s : p.added)
        [names addObject:NSStr(preview(s, 256))];
    return @{
        @"type" : @"plan",
        @"counts" : counts,
        @"matched" : @(p.matched.size()),
        @"changed" : @(p.changed),
        @"issues" : @(p.issues),
        @"empty" : @(p.skippedEmpty),
        @"emptyInputs" : @(p.emptyInputs),
        @"repeated" : @(p.repeatedKeys),
        @"hint" : NSStr(p.hint),
        @"groups" : @(p.groupCount),
        @"added" : names,
        @"writes" : @(p.writes.size()),
        @"numeric" : @(p.numericCount),
        @"difference" : @(std::isfinite(p.difference) ? p.difference : 0),
        @"page" : page(p, "all", 0),
        @"exclude" : @(p.canExclude)
    };
}
NSDictionary *runInfo(const Run& run) {
    auto rows = [NSMutableArray array];
    for (auto& v : run.impact)
        [rows addObject:@{
            @"title" : NSStr(v.label),
            @"matched" : @(v.matched),
            @"changed" : @(v.changed),
            @"issues" : @(v.issues),
            @"before" : NSStr(v.before),
            @"after" : NSStr(v.after),
            @"note" : NSStr(v.warning)
        }];
    return @{
        @"type" : @"recipe",
        @"rows" : rows,
        @"changed" : @(run.changed),
        @"issues" : @(run.issues),
        @"height" : @(run.result->height()),
        @"width" : @(run.result->width())
    };
}
NSDictionary *batchInfo(const Batch& batch) {
    auto rows = [NSMutableArray array];
    size_t valid = 0;
    for (auto& v : batch.items) {
        if (v.problem.empty())
            ++valid;
        [rows addObject:@{
            @"title" : NSStr(std::filesystem::path(v.path).filename().string()),
            @"matched" : @(v.rows),
            @"changed" : @(v.changed),
            @"issues" : @(v.issues),
            @"note" : NSStr(v.problem)
        }];
    }
    return @{@"type" : @"batch", @"rows" : rows, @"valid" : @(valid)};
}
NSDictionary *frequencies(Snapshot table, const Scope& scope, Id col, View query, const Cancel& stop) {
    auto rows = selectRows(*table, scope, Rule{}, stop);
    auto values = distribution(*table, col, scope.header, stop, &rows);
    auto found = matchingValues(values, query, stop);
    auto entries = [NSMutableArray array];
    for (auto i : found) {
        if (entries.count >= 160)
            break;
        auto& f = values.items[i];
        if (f.text.size() > 8192)
            continue;
        [entries addObject:@[ NSStr(f.text), @(f.count) ]];
    }
    return @{@"values" : entries, @"count" : @(found.size()), @"omitted" : @(values.omitted)};
}
NSDictionary *series(Snapshot table, const Scope& scope, const Rule& rule, bool gps, const Cancel& stop) {
    auto rows = selectRows(*table, scope, rule, stop);
    Id x = rule.keys.empty() ? none : rule.keys.front();
    auto graphs = [NSMutableArray array];
    if (rule.columns.empty() || rule.columns.size() > 6)
        throw std::runtime_error(pk::tr("Выберите от одного до шести рядов."));
    for (Id c : rule.columns) {
        auto info = plot(*table, rows, x, c, gps, gps ? 5600 : 1250, stop);
        auto pts = [NSMutableArray arrayWithCapacity:info.points.size()];
        for (auto& sample : info.points) {
            [pts addObject:@[
                @(sample.row + !scope.header), @(sample.x + (x == none && !scope.header)), @(sample.y),
                @(sample.start)
            ]];
        }
        [graphs addObject:@{
            @"column" : @(c),
            @"points" : pts,
            @"valid" : @(info.valid),
            @"bad" : @(info.bad),
            @"time" : @(info.time),
            @"x0" : @(info.x0 + (x == none && !scope.header)),
            @"x1" : @(info.x1 + (x == none && !scope.header)),
            @"y0" : @(info.y0),
            @"y1" : @(info.y1)
        }];
    }
    return @{@"type" : gps ? @"map" : @"charts", @"matched" : @(rows.size()), @"graphs" : graphs};
}
} // namespace pk::ui
