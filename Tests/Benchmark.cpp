#include "Table.hpp"
#include <iostream>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <numeric>
#include <cmath>

using namespace pk;
namespace fs = std::filesystem;
using Time = std::chrono::steady_clock;
static auto now() {
    return Time::now();
}
static double elapsed(Time::time_point start) {
    return std::chrono::duration<double, std::milli>(now() - start).count();
}
static void verify(bool ok, const char *label) {
    if (!ok)
        throw std::runtime_error(label);
}
int main(int argc, char **argv) {
    if (argc != 2) {
        std::cerr << "usage: benchmark DIRECTORY_WITH_FIXTURES\n";
        return 2;
    }
    fs::path directory = argv[1];
    try {
        std::cout << std::fixed << std::setprecision(3);
        std::cout << "size_MB,pass,rows,open_ms,find_end_ms,find_moscow_ms,moscow_count,find_digit_ms,digit_count,"
                     "save_ms,reopen_ms\n";
        for (int mb : {30, 50, 100}) {
            fs::path file = directory / ("orders-" + std::to_string(mb) + ".csv");
            fs::path out = directory / ("benchmark-copy-" + std::to_string(mb) + ".csv");
            auto targetRows = mb == 30 ? 337029u : mb == 50 ? 561714u : 1123421u;
            for (int i = 1; i <= 7; ++i) {
                auto start = now();
                Table t(load(file.string()));
                double open = elapsed(start);
                verify(t.height() == targetRows + 1 && t.width() == 8 && t.source->header, "row count/header");
                verify(t.output.separator == ';' && t.output.quote == '"' && t.output.line == EOL::CRLF,
                       "dialect");
                start = now();
                auto r = search(t, Query{"needle-end"});
                double find = elapsed(start);
                verify(r.cells.size() == 1 && r.cells[0] == addr(t.height() - 1, 7), "anchor");
                start = now();
                auto m = search(t, Query{"москва"});
                double many = elapsed(start);
                verify(m.cells.size() == (targetRows - 1 + 4) / 11, "moscow hits");
                start = now();
                auto d = search(t, Query{"1"});
                double dense = elapsed(start);
                verify(d.cells.size() > targetRows, "dense results");
                auto copy = t;
                copy.put(t.height() - 1, 7, "ручная правка; \"цитата\"\r\nготово");
                start = now();
                auto written = save(copy, out.string());
                double write = elapsed(start);
                start = now();
                Table back(load(out.string()));
                double reload = elapsed(start);
                verify(back.source->stamp == written && back.height() == t.height() && back.width() == 8, "save");
                verify(back.cell(back.height() - 1, 7) == copy.cell(t.height() - 1, 7), "round trip");
                size_t unchanged = t.source->records.back().offset;
                verify(back.source->text.substr(0, unchanged) == t.source->text.substr(0, unchanged),
                       "unmodified prefix");
                std::cout << mb << ',' << i << ',' << targetRows << ',' << open << ',' << find << ',' << many
                          << ',' << m.cells.size() << ',' << dense << ',' << d.cells.size() << ',' << write << ','
                          << reload << std::endl;
            }
            if (mb != 100)
                continue;
            Table table(load(file.string()));
            auto begin = now();
            auto cities = distribution(table, 1, 1);
            auto freq = elapsed(begin);
            verify(cities.total == targetRows && cities.items.size() == 12 && cities.items.back().text == "Пермь",
                   "frequencies");
            auto hits = matchingValues(cities, "моск");
            verify(hits.size() == 1 && cities.items[hits.front()].count == 102129, "exact frequency");
            std::cerr << "100 MB | count cities in " << freq << " ms | 12 distinct | 102129 Moscow rows\n";
            auto found = search(table, Query{"москва"});
            auto start = now();
            auto replaced = replace(table, found, "Город; \"Тула\"");
            double bulk = elapsed(start);
            auto checked = search(replaced, Query{"Город; \"Тула\""});
            verify(checked.cells == found.cells, "bulk match set");
            start = now();
            Table sortedTable = sorted(table, 4, true, 1);
            double sort = elapsed(start);
            Reader reader(sortedTable);
            double prev = 0;
            for (Id i = 1; i < table.height(); ++i) {
                reader.select(i);
                double n;
                verify(number(reader.value(4), n) && n >= prev, "numeric sort");
                prev = n;
            }
            std::cerr << "100 MB | replace " << found.cells.size() << " cells in " << bulk
                      << " ms | stable numeric sort in " << sort << " ms | verified full result\n";
        }
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
