#include "Table.hpp"
#include <cmath>

namespace pk {
namespace {
struct ValueHash {
    using is_transparent = void;
    size_t operator()(View value) const noexcept { return std::hash<View>{}(value); }
};
} // namespace

// A column can be mostly unique identifiers. Keep an exact frequency for every
// displayed entry while bounding the extra memory such a column can consume.
// The summary of numeric and missing fields always covers the entire column.
Distribution distribution(const Table& table, Id column, Id firstRow, const Cancel& cancel,
                          const std::vector<Id> *rows, const ValueFilter *filter) {
    if (column >= table.width() || firstRow > table.height())
        throw std::out_of_range(pk::tr("Не найден столбец."));
    Distribution result;
    const Id entriesToScan = rows ? rows->size() : table.height() - firstRow;
    constexpr size_t maxItems = 100000;
    constexpr size_t maxBytes = 12 * 1024 * 1024;
    size_t used = 0;
    struct Counter {
        Id first;
        Id count;
    };
    std::unordered_map<string, Counter, ValueHash, std::equal_to<>> map;
    // Keep previously checked values in reach when reopening a column of
    // unique identifiers, even if they occur after the first 100,000 values.
    if (filter && filter->selected) {
        for (auto& key : *filter->selected) {
            if (!(map.size() & 511))
                poll(cancel);
            map.emplace(key, Counter{none, 0});
            used += key.size();
        }
    }
    Reader rd(table);
    for (Id index = 0; index < entriesToScan; ++index) {
        Id r = rows ? rows->at(index) : firstRow + index;
        if (r >= table.height())
            throw std::out_of_range(pk::tr("Проверьте диапазон строк."));
        if ((index & 1023) == 0)
            poll(cancel);
        auto field = rd.one(r, column);
        View v = field.value_or(View{});
        if (filter && filter->accept && !filter->accept(v))
            continue;
        ++result.total;
        if (!field) {
            ++result.absent;
            if (!filter)
                continue;
        }
        double value;
        if (v.empty())
            ++result.empty;
        else if (!filter && number(v, value)) {
            if (!result.numbers)
                result.minimum = result.maximum = value;
            else {
                result.minimum = std::min(result.minimum, value);
                result.maximum = std::max(result.maximum, value);
            }
            result.sum += value;
            ++result.numbers;
        }
        if (v.size() > 65536) {
            ++result.omitted;
            continue;
        }
        auto i = map.find(v);
        if (i != map.end()) {
            if (!i->second.count)
                i->second.first = r;
            ++i->second.count;
            continue;
        }
        if (!v.empty() && (map.size() >= maxItems || used + v.size() > maxBytes)) {
            ++result.omitted;
            continue;
        }
        map.emplace(string(v), Counter{r, 1});
        used += v.size();
    }
    poll(cancel);
    auto& entries = result.items;
    entries.reserve(map.size());
    while (!map.empty()) {
        auto node = map.extract(map.begin());
        if (node.mapped().count)
            entries.push_back({std::move(node.key()), node.mapped().first, node.mapped().count});
    }
    std::sort(entries.begin(), entries.end(),
              [](auto& a, auto& b) { return a.count != b.count ? a.count > b.count : a.first < b.first; });
    if (filter && filter->selected && !filter->selected->empty())
        std::stable_partition(entries.begin(), entries.end(),
                              [&](auto& entry) { return filter->selected->contains(entry.text); });
    poll(cancel);
    return result;
}
} // namespace pk
