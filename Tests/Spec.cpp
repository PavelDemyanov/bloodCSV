#include "Table.hpp"
#include <iostream>
#include <fstream>
#include <random>
#include <set>
#include <unistd.h>
#include <thread>
#include <filesystem>

using namespace pk;
namespace fs = std::filesystem;
static size_t checks = 0;
#define REQUIRE(x)                                                                                                \
    do {                                                                                                          \
        ++checks;                                                                                                 \
        if (!(x))                                                                                                 \
            throw std::runtime_error(std::string(__FILE__) + ":" + std::to_string(__LINE__) + " " #x);            \
    } while (false)
template <class F> void mustFail(F f) {
    try {
        f();
    } catch (const std::exception&) {
        ++checks;
        return;
    }
    throw std::runtime_error("Expected failure");
}
static string quote(View v, char sep, char q, bool force) {
    if (force || v.find_first_of(string() + sep + q + "\n\r") != View::npos) {
        string out(1, q);
        for (char b : v) {
            out += b;
            if (b == q)
                out += q;
        }
        return out + q;
    }
    return string(v);
}
void randomRecords() {
    std::mt19937 gen(76543);
    std::vector<string> tokens = {"",   "A", "a",     "аб", "МОСКВА", "Ёжик",     "🐣", ";",
                                  "|",  ",", "\t",    "\r", "\n",     "\r\n",     "x",  "y",
                                  "\"", "'", "12345", " ",  "\n\n",   "e\xcc\x81"};
    for (int round = 0; round < 420; round++) {
        char sep = ",;|\t"[gen() % 4], q = (gen() % 2) ? '"' : 39;
        string out;
        std::vector<std::vector<string>> expected;
        int n = 1 + gen() % 40;
        for (int r = 0; r < n; r++) {
            int width = 1 + gen() % 12;
            std::vector<string> row;
            for (int c = 0; c < width; c++) {
                if (c)
                    out += sep;
                string val;
                int count = gen() % 9;
                if ((gen() % 13) == 0)
                    val = string(gen() % 200, 'a');
                for (int j = 0; j < count; ++j)
                    val += tokens[gen() % tokens.size()];
                row.push_back(val);
                out += quote(val, sep, q, (gen() % 5 == 0) || (width == 1 && val.empty()));
            }
            if (r + 1 < n || gen() % 2)
                out += newline(EOL(gen() % 3));
            expected.push_back(std::move(row));
        }
        Table t(parse(out, {Encoding::UTF8, (uint8_t)sep, (uint8_t)q}));
        REQUIRE(t.height() == expected.size());
        REQUIRE(serialize(t) == out);
        Reader reader(t);
        for (Id r = 0; r < t.height(); r++) {
            reader.select(r);
            REQUIRE(reader.count() == expected[r].size());
            for (Id c = 0; c < expected[r].size(); c++) {
                REQUIRE(reader.value(c) == expected[r][c]);
                REQUIRE(reader.one(r, c).value() == expected[r][c]);
            }
            REQUIRE(!reader.one(r, expected[r].size()).has_value());
        }
        for (const string& term : {string("a"), string("123"), string("аб"), string(1, sep), string(1, q),
                                   string("\n"), string("🐣"), string("xx"), string("e\xcc\x81")}) {
            Query query{term, true, bool(gen() % 3 == 0)};
            if (gen() % 3 == 0)
                query.column = gen() % t.width();
            auto actual = search(t, query);
            std::vector<Address> reference;
            for (Id r = 0; r < t.height(); ++r)
                for (Id c = 0; c < expected[r].size(); c++) {
                    if (query.column != none && query.column != c)
                        continue;
                    auto& v = expected[r][c];
                    if (query.whole ? v == term : v.find(term) != string::npos)
                        reference.push_back(addr(r, c));
                }
            REQUIRE(actual.cells == reference);
        }
    }
}
void formats() {
    for (auto raw :
         {"a;b;c\r\n1;2;3\r\n", "a,b,c\n1,2,3", "a\tb\tc\r1\t2\t3", "a|b|c\n1|2|3\n", "a^b^c\n1^2^3\n"}) {
        auto src = parse(raw);
        REQUIRE(src->width == 3);
        REQUIRE(src->format.separator == raw[1]);
        REQUIRE(serialize(Table(src)) == raw);
    }
    auto excel = "\xef\xbb\xbfsep=;\r\nID;Имя;Город\r\n1;\"Вася\";\"Казань\"\r\n"s;
    Table e(parse(excel));
    REQUIRE(e.output.bom && e.output.directive && e.output.separator == ';' && e.source->header);
    REQUIRE(serialize(e) == excel);
    Table literal(parse("sep=;\nid;name\n", {Encoding::UTF8, ';', '"', 0, false}));
    REQUIRE(!literal.output.directive && literal.height() == 2 && literal.cell(0, 0) == "sep=");
    e.put(1, 2, "Вологда");
    REQUIRE(serialize(e) == "\xef\xbb\xbfsep=;\r\nID;Имя;Город\r\n1;\"Вася\";Вологда\r\n");
    Table apost(parse("A;B\n'don''t';'x;y'\n"));
    REQUIRE(apost.output.quote == 39);
    REQUIRE(apost.cell(1, 0) == "don't" && apost.cell(1, 1) == "x;y");
    auto text = "Название;Город;Цена\r\nЧай;Москва;124\r\nЯблоко;Санкт-Петербург;235\r\n"s;
    for (auto enc : {Encoding::UTF8, Encoding::UTF16LE, Encoding::UTF16BE, Encoding::UTF32LE, Encoding::UTF32BE,
                     Encoding::Win1251, Encoding::KOI8R, Encoding::DOS866, Encoding::MacCyrillic}) {
        Table t(parse(text));
        t.output.encoding = enc;
        t.output.bom = hasBOM(enc);
        auto data = serialize(t);
        Table back(parse(data));
        if (back.output.encoding != enc)
            std::cerr << "guess " << name(back.output.encoding) << " instead of " << name(enc) << "\n";
        REQUIRE(back.output.encoding == enc);
        REQUIRE(back.cell(2, 1) == "Санкт-Петербург");
        REQUIRE(serialize(back) == data);
        if (t.output.bom) {
            t.output.bom = false;
            REQUIRE(Table(parse(serialize(t))).cell(1, 0) == "Чай");
        }
    }
    Table western(parse("Name;City\nJosé;München\nZoë;Zürich\n"));
    western.output.encoding = Encoding::Win1252;
    REQUIRE(Table(parse(serialize(western))).cell(1, 1) == "München");
    Table bad(parse("a,b\n1,\"broken\n2,3"));
    REQUIRE(bad.source->malformed == 1);
    REQUIRE(serialize(bad) == bad.source->text);
    Table empty(parse(""));
    REQUIRE(empty.width() == 1 && empty.height() == 1 && serialize(empty).empty());
    for (string sample :
         {"SEP=;\r\nID;Имя\n1;Анна\n", "SeP=|\n", "\xef\xbb\xbf", "\n", "\r\n", "A;B;C\r\n1;2\n\r3;4;5;6"}) {
        REQUIRE(serialize(Table(parse(sample))) == sample);
    }
    string large = string(1000000, 'a') + ";note\n";
    REQUIRE(Table(parse(large)).cell(0, 1) == "note");
    Table units(parse("id,name\n1,ok\n"));
    units.put(1, 1, string(1048565, 'x') + "🍎東京\n\r\"; тест");
    for (auto enc : {Encoding::UTF16LE, Encoding::UTF16BE}) {
        units.output.encoding = enc;
        units.output.bom = true;
        REQUIRE(Table(parse(serialize(units))).cell(1, 1) == units.cell(1, 1));
    }
    Table bom(parse("\xef\xbb\xbfHello\n"));
    REQUIRE(bom.output.bom);
    e.output.encoding = Encoding::Win1251;
    e.put(0, 0, "🚀");
    mustFail([&] { serialize(e); });
    e.output.encoding = Encoding::UTF8;
    e.output.quote = 0;
    e.put(0, 0, "a;b");
    mustFail([&] { serialize(e); });
}
void axes() {
    Axis ax(15);
    std::vector<Id> ref(15);
    std::iota(ref.begin(), ref.end(), 0);
    std::mt19937 gen(43);
    for (int i = 0; i < 3500; i++) {
        int n = 1 + gen() % 6;
        if (i % 37 == 0) {
            std::shuffle(ref.begin(), ref.end(), gen);
            ax.reorder(ref);
        }
        if (ref.size() < 10 || gen() % 2) {
            auto p = gen() % (ref.size() + 1);
            Id start = ax.insert(p, n);
            for (int j = 0; j < n; j++)
                ref.insert(ref.begin() + p + j, start + j);
        } else {
            auto p = gen() % (ref.size() - n + 1);
            ax.erase(p, n);
            ref.erase(ref.begin() + p, ref.begin() + p + n);
        }
        REQUIRE(ax.size() == ref.size());
        for (Id j = 0; j < ax.size(); ++j) {
            REQUIRE(ax[j] == ref[j]);
            REQUIRE(ax.inverse(ref[j]) == j);
        }
    }
}
void editAndFind() {
    Table leading(parse("code;name\n0000123;Майя\n007;Аня\n"));
    mustFail([&] { leading.put(1, 1, "a\0b"s); });
    REQUIRE(leading.cell(1, 1) == "Майя" && leading.cell(2, 0) == "007");
    Table a(parse("id,name,amount\n1,Анна,30\n2,Борис,4\n3,Анна,20\n"));
    auto t = a;
    t.put(2, 1, "Аня");
    Table b = t;
    t.put(2, 1, "Вера");
    REQUIRE(a.cell(2, 1) == "Борис" && b.cell(2, 1) == "Аня" && t.cell(2, 1) == "Вера");
    t.addRows(2);
    t.addColumns(1);
    t.put(2, 2, "Анна");
    REQUIRE(t.cell(3, 2) == "Вера" && t.cell(1, 3) == "30" && t.cell(2, 2) == "Анна");
    auto found = search(t, Query{"аНнА"});
    REQUIRE(found.cells.size() == 3 && found.cells[1] == addr(2, 2));
    REQUIRE(search(t, Query{"аНнА", true}).cells.empty());
    REQUIRE(search(t, Query{"Ан", false, true}).cells.empty());
    REQUIRE(search(t, Query{"Ан", false, false, false, 0}).cells.empty());
    auto subs = replace(t, found, "Ира");
    REQUIRE(subs.cell(4, 2) == "Ира" && t.cell(4, 2) == "Анна");
    t.removeRows(2);
    t.removeColumns(1);
    REQUIRE(t.cell(2, 1) == "Вера" && t.width() == 3);
    auto sorted1 = sorted(t, 2, true, 1);
    REQUIRE(sorted1.cell(1, 2) == "4" && sorted1.cell(2, 2) == "20" && sorted1.cell(3, 2) == "30");
    REQUIRE(search(sorted1, Query{"вера"}).cells[0] == addr(1, 1));
    auto re = search(a, Query{"^(Ан)(на)$", false, false, true});
    REQUIRE(re.cells.size() == 2);
    auto renamed = replace(a, re, "$1ита");
    REQUIRE(renamed.cell(3, 1) == "Анита");
    mustFail([&] { search(t, Query{"[", false, false, true}); });
    t.shift(1, 1, 1, true);
    REQUIRE(t.width() == 4 && t.cell(1, 1) == "" && t.cell(1, 2) == "Анна");
    REQUIRE(serialize(t) == "id,name,amount\n1,,Анна,30\n2,Вера,4\n3,Анна,20\n");
    t.shift(1, 1, 1, false);
    REQUIRE(serialize(t) == "id,name,amount\n1,Анна,30\n2,Вера,4\n3,Анна,20\n");
    a.addColumns(3);
    REQUIRE(serialize(a).starts_with("id,name,amount,\n"));
    a.removeColumns(3);
    a.paste(2, 1, Table(parse("Кот\t5\nЁж\t17\nЛис\t7")));
    REQUIRE(a.height() == 5 && a.cell(4, 1) == "Лис" && a.cell(3, 2) == "17");
    a.output.separator = ';';
    a.output.line = EOL::CRLF;
    REQUIRE(serialize(a).find("Лис;7\r\n") != string::npos);
    for (Id i : {0u, 25u, 26u, 51u, 52u, 777u, 65535u, 999999u})
        REQUIRE(columnIndex(columnName(i)) == i);
    auto cancel = std::make_shared<std::atomic_bool>(true);
    try {
        search(a, Query{"Кот"}, cancel);
        REQUIRE(false);
    } catch (const Cancelled&) {
        ++checks;
    }
}
void fileIO() {
    char path[] = ".build/check-XXXXXX";
    int f = mkstemp(path);
    close(f);
    Table a(parse("имя,город\nПавел,Москва\n"));
    mustFail([&] { save(a, path, Stamp{}); });
    auto stamp = save(a, path);
    auto d = load(path);
    REQUIRE(d->stamp == stamp && d->text == a.source->text);
    std::ofstream(path) << "replacement";
    mustFail([&] { save(a, path, stamp); });
    REQUIRE(load(path)->text == "replacement");
    a.output.encoding = Encoding::Win1251;
    a.put(1, 1, "🍏");
    mustFail([&] { save(a, path); });
    REQUIRE(load(path)->text == "replacement");
    fs::remove(path);
}
void values() {
    Table t(parse("id,name,n\n1,Лес,10\n2,Море,4\n3,Лес,1\n4,,100\n5,Море,2\n6\n"));
    auto names = distribution(t, 1, 1);
    REQUIRE(names.total == 6 && names.empty == 1 && names.absent == 1 && names.items.size() == 3);
    REQUIRE(names.items[0].first == 1 && names.items[0].count == 2 && names.items[0].text == "Лес");
    REQUIRE(names.items[1].first == 2 && names.items[1].count == 2 && names.items[1].text == "Море");
    REQUIRE(matchingValues(names, "Ор") == std::vector<Id>{1});
    // A quick filter treats a missing trailing field as empty. A blank choice
    // must count and select the same rows as the row predicate.
    ValueFilter blanks{[](View v) { return v.empty(); }};
    auto blankNames = distribution(t, 1, 1, {}, nullptr, &blanks);
    REQUIRE(blankNames.total == 2 && blankNames.items.size() == 1 && blankNames.items[0].count == 2);
    std::vector<Id> within{1, 3, 5, 6};
    auto sparse = distribution(t, 1, 1, {}, &within, &blanks);
    REQUIRE(sparse.total == 1 && sparse.items.size() == 1 && sparse.items[0].first == 6);
    auto numbers = distribution(t, 2, 1);
    REQUIRE(numbers.maximum == 100 && numbers.minimum == 1 && numbers.numbers == 5 && numbers.sum == 117);
    t.removeRows(1);
    t.put(1, 1, "Лес");
    auto changed = distribution(t, 1, 1);
    REQUIRE(changed.items[0].count == 2 && changed.items[0].first == 1);
    t.put(1, 1, string(70000, 'z'));
    REQUIRE(distribution(t, 1, 1).omitted == 1);
    ValueFilter longText{[](View v) { return v.size() > 65536; }};
    auto large = distribution(t, 1, 1, {}, nullptr, &longText);
    REQUIRE(large.total == 1 && large.omitted == 1 && large.items.empty());
}
void leadingData() {
    const string sign = "\xef\xbb\xbf";
    Table t(parse("first,more\n" + sign + "text,42\n"));
    t.removeRows(0);
    REQUIRE(Table(parse(serialize(t))).cell(0, 0) == sign + "text");
    t.output.quote = 0;
    mustFail([&] { serialize(t); });
    t.output.bom = true;
    REQUIRE(Table(parse(serialize(t))).cell(0, 0) == sign + "text");
    t.output.bom = false;
    t.output.quote = '"';
    t.put(0, 0, "sep=");
    t.put(0, 1, "");
    auto rebound = Table(parse(serialize(t), {Encoding::UTF8, ',', '"'}));
    REQUIRE(!rebound.output.directive && rebound.cell(0, 0) == "sep=" && rebound.width() == 2);
    string data;
    for (int i = 0; i < 12001; ++i)
        data += "x\"y\n";
    Table unquoted(parse(data, {Encoding::UTF8, '"', 0}));
    auto all = search(unquoted, Query{"x"});
    REQUIRE(all.cells.size() == 12001);
    auto changed = replace(unquoted, all, sign + "1");
    REQUIRE(changed.height() == 12001 && changed.width() == 2 && changed.cell(0, 0) == sign + "1");
    REQUIRE(changed.cell(12000, 0) == sign + "1" && changed.cell(0, 1) == "y");
    changed.output.quote = 39;
    Table saved(parse(serialize(changed), {Encoding::UTF8, '"', 39}));
    REQUIRE(saved.cell(0, 0) == sign + "1" && saved.cell(0, 1) == "y");
}
void many() {
    string s = "id;name;note\n";
    for (int i = 0; i < 100000; ++i)
        s += std::to_string(i) + ";Кит;Кит\n";
    Table t(parse(s));
    auto result = search(t, Query{"кит"});
    REQUIRE(result.cells.size() == 200000 && result.rows.size() == 100000);
    Table replaced = replace(t, result, "Лиса;\"x\"\n");
    REQUIRE(replaced.height() == 100001 && replaced.cell(99999, 2) == "Лиса;\"x\"\n");
    REQUIRE(search(replaced, Query{"Кит"}).cells.empty());
    REQUIRE(t.cell(12345, 1) == "Кит");
    auto byName = distribution(t, 1, 1);
    REQUIRE(byName.total == 100000 && byName.items.size() == 1 && byName.items[0].count == 100000);
    auto byId = distribution(t, 0, 0);
    REQUIRE(byId.omitted == 1 && byId.items.size() == 100000 && byId.numbers == 100000);
    std::set<string, std::less<>> selected{"99999"};
    ValueFilter chosen{{}, &selected};
    auto nearEnd = distribution(t, 0, 0, {}, nullptr, &chosen);
    REQUIRE(nearEnd.items.size() == 100000 && nearEnd.items.front().text == "99999");
    REQUIRE(nearEnd.items.front().count == 1 && nearEnd.items.front().first == 100000);
    ValueFilter tail{[](View v) { return v == "99999" || v == "99998"; }};
    auto conditioned = distribution(t, 0, 0, {}, nullptr, &tail);
    REQUIRE(conditioned.total == 2 && conditioned.items.size() == 2 && !conditioned.omitted);
    REQUIRE(conditioned.items.back().text == "99999" && conditioned.items.back().count == 1);
    std::vector<Id> first{1, 2, 3};
    auto early = distribution(t, 0, 0, {}, &first, &chosen);
    REQUIRE(early.items.size() == 3 && early.items.front().first == 1);
    std::vector<std::thread> threads;
    std::atomic_int success{};
    for (int n = 0; n < 6; ++n)
        threads.emplace_back([&] {
            if (search(t, Query{"кит"}).cells.size() == 200000)
                success++;
        });
    for (auto& thread : threads)
        thread.join();
    REQUIRE(success == 6);
}
int main() {
    try {
        formats();
        leadingData();
        std::cout << "formats OK\n";
        axes();
        std::cout << "axes OK\n";
        editAndFind();
        std::cout << "edit/search/sort OK\n";
        fileIO();
        std::cout << "atomic save OK\n";
        randomRecords();
        std::cout << "randomized records OK\n";
        values();
        std::cout << "column distribution OK\n";
        many();
        std::cout << "parallel search/replace OK\n";
        std::cout << checks << " checks passed\n";
    } catch (const std::exception& e) {
        std::cerr << "FAIL " << e.what() << "\n";
        return 1;
    }
}
