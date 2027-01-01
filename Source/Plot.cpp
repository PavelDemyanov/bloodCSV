#include "Studio.hpp"

namespace pk::studio {
namespace {
bool axisValue(Reader& rd, Id row, Id c, double& out, bool& date) {
    if (c == none) {
        out = row;
        return true;
    }
    auto v = rd.one(row, c);
    if (!v)
        return false;
    Numeric n;
    if (decimal(*v, n)) {
        out = n.value;
        return true;
    }
    Moment m;
    if (!timestamp(*v, m))
        return false;
    out = m.seconds;
    date = true;
    return true;
}
} // namespace
// Bucket by sample index, preserving extrema and gaps. Point.row always
// refers back to the real row even when the displayed path is decimated.
Plot plot(const Table& t, const Fields& rows, Id x, Id y, bool gps, size_t buckets, const Cancel& cancel) {
    if ((x != none && x >= t.width()) || y >= t.width() || (gps && x == none))
        throw std::runtime_error(pk::tr("Проверьте оси графика."));
    Reader rd(t);
    Plot out;
    buckets = std::clamp<size_t>(buckets, 16, 32768);
    size_t step = std::max<size_t>(1, (rows.size() + buckets - 1) / buckets);
    struct Candidate {
        Point point;
        size_t segment = 0;
    };
    size_t segment = 0, previous = 0;
    bool gap = true;
    for (size_t i = 0; i < rows.size(); i += step) {
        poll(cancel);
        std::array<Candidate, 6> chosen;
        size_t valid = 0;
        for (size_t j = i; j < rows.size() && j < i + step; ++j) {
            if (!(j & 2047))
                poll(cancel);
            Id row = rows[j];
            double a = 0;
            Numeric b;
            if (!axisValue(rd, row, x, a, out.time) || !decimal(rd.one(row, y).value_or(View{}), b) ||
                (gps && (std::abs(a) > 180 || std::abs(b.value) > 90 || (a == 0 && b.value == 0)))) {
                ++out.bad;
                gap = true;
                continue;
            }
            if (gap) {
                ++segment;
                gap = false;
            }
            Candidate sample{{row, a, b.value, false}, segment};
            if (!out.valid) {
                out.x0 = out.x1 = a;
                out.y0 = out.y1 = b.value;
            }
            ++out.valid;
            out.x0 = std::min(out.x0, a);
            out.x1 = std::max(out.x1, a);
            out.y0 = std::min(out.y0, b.value);
            out.y1 = std::max(out.y1, b.value);
            if (!valid)
                chosen.fill(sample);
            chosen[1] = sample;
            if (b.value < chosen[2].point.y)
                chosen[2] = sample;
            if (b.value > chosen[3].point.y)
                chosen[3] = sample;
            if (a < chosen[4].point.x)
                chosen[4] = sample;
            if (a > chosen[5].point.x)
                chosen[5] = sample;
            ++valid;
        }
        if (!valid)
            continue;
        std::sort(chosen.begin(), chosen.end(), [](auto& a, auto& b) { return a.point.row < b.point.row; });
        for (auto& c : chosen) {
            auto sample = c.point;
            if (!out.points.empty() && sample.row == out.points.back().row)
                continue;
            sample.start = c.segment != previous;
            previous = c.segment;
            out.points.push_back(sample);
        }
    }
    return out;
}
Fields timeRange(const Table& t, const Fields& rows, Id x, double a, double b, const Cancel& cancel) {
    if (x != none && x >= t.width())
        throw std::runtime_error(pk::tr("Нет оси времени."));
    Reader rd(t);
    Fields result;
    bool date = false;
    if (a > b)
        std::swap(a, b);
    for (size_t i = 0; i < rows.size(); ++i) {
        if (!(i & 1023))
            poll(cancel);
        double value;
        if (axisValue(rd, rows[i], x, value, date) && value >= a && value <= b)
            result.push_back(rows[i]);
    }
    return result;
}
} // namespace pk::studio
