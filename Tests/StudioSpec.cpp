#include "Pipeline.hpp"
#include <algorithm>
#include <filesystem>
#include <iostream>
#include <unistd.h>
#include <random>
#include <sys/resource.h>
using namespace pk;
using namespace pk::studio;
using Clock = std::chrono::steady_clock;
namespace {
int checked = 0;
#define OK(...)                                                                                                   \
    do {                                                                                                          \
        if (!(__VA_ARGS__))                                                                                       \
            throw std::runtime_error(string("Failed at line ") + std::to_string(__LINE__) + ": " + #__VA_ARGS__); \
        ++checked;                                                                                                \
    } while (false)
template <class F> void rejects(F fn) {
    bool failed = false;
    try {
        fn();
    } catch (const std::exception&) {
        failed = true;
    }
    OK(failed);
}
Snapshot dataCSV(string s, char sep = ';') {
    return std::make_shared<Table>(parse(std::move(s), {Encoding::UTF8, uint8_t(sep), '"', 0, false}));
}
Rule operation(string name, Fields columns = {}, string value = "", string extra = "") {
    Rule r;
    r.op = std::move(name);
    r.columns = std::move(columns);
    r.params = {{"value", value}, {"extra", extra}};
    return r;
}
Snapshot runRule(Snapshot t, const Rule& rule, const Scope& s = {}) {
    return materialize(prepare(t, s, rule));
}
void testScalar() {
    OK(blank(" \t\r\n\u00a0\u200b") && !blank(" Я"));
    OK(clean(" \u200bМо\u00adсква  \u202f сити ", true) == "Москва сити");
    OK(clean("\nа  б\t") == "а  б");
    OK(changeCase("МЁД и ЯБЛОКО", "lower") == "мёд и яблоко");
    OK(changeCase("анНА-мАриЯ", "title") == "Анна-Мария");
    OK(normalizeKey("м  Ы\u00a0Ло", true, true) == "мыло");
    Numeric x;
    OK(decimal(" +001,050 ", x) && x.scale == 3 && x.comma && x.value == 1.05);
    OK(decimal("1.234e3", x) && x.value == 1234);
    for (auto invalid : {"-", "1.2.3", "NaN", "100a", "1,0,1", "1223334444555556", "++1", "1,0e800"})
        OK(!decimal(invalid, x));
    OK(renderNumber(1.005, 2) == "1.01" && renderNumber(-1.005, 2) == "-1.01");
    OK(renderNumber(1.56001, 2, true, .1, true) == "1,60");
    OK(renderNumber(-.01, 0) == "0");
    OK(unitFactor("ms-kmh") == 3.6);
    Moment m;
    OK(timestamp("29.02.2024 23:59:59.875", m));
    m.seconds += .25;
    OK(renderTime(m) == "01.03.2024 00:00:00.125");
    OK(!timestamp("31.04.2025", m) && !timestamp("2023-02-29", m) && !timestamp("25:10:00", m));
    OK(timestamp("12/31/2024", m, true) && renderTime(m, "iso") == "2024-12-31");
    OK(timestamp("2026-09-11T22:13:55.005+03:00", m));
    OK(renderTime(m) == "2026-09-11T22:13:55.005+03:00");
    auto epoch = m.seconds;
    OK(timestamp("2026-09-11T19:13:55.005Z", m) && epoch == m.seconds);
    OK(timestamp("1710000000123", m) && renderTime(m, "millis") == "1710000000123");
    OK(timestamp("12:31:45,230", m) && renderTime(m) == "12:31:45,230");
    std::mt19937 rand(44);
    for (int i = 0; i < 20000; ++i) {
        double z = (int(rand() % 2000001) - 1000000) / 1000.;
        auto value = renderNumber(z, 3, (i & 1), 0, true);
        OK(decimal(value, x) && x.value == z);
    }
}
void testSearchScope() {
    string data = "code;value\n";
    for (size_t i = 0; i < 10000; ++i)
        data += std::to_string(i) + ";" + (i % 3 ? "Екатеринбург" : "Москва") + "\n";
    Table t(*dataCSV(std::move(data)));
    t.put(13, 1, "Екатеринбург");
    t.put(17, 1, "Москва");
    t.put(19, 1, "Екатеринбург");
    auto verify = [&] {
        for (auto step : {2, 101, 30000}) {
            Fields rows;
            for (Id i = 1; i < t.height(); i += step)
                rows.push_back(i);
            for (auto q :
                 {Query{"Москва"}, Query{"^Ек", false, false, true}, Query{"1", false, false, false, 0}}) {
                auto all = search(t, q), selected = search(t, q, {}, &rows);
                std::erase_if(all.cells,
                              [&](auto a) { return !std::binary_search(rows.begin(), rows.end(), rowOf(a)); });
                std::erase_if(all.rows, [&](Id n) { return !std::binary_search(rows.begin(), rows.end(), n); });
                OK(all.cells == selected.cells && all.rows == selected.rows);
            }
        }
    };
    verify();
    t = sorted(t, 0, false, 1, {});
    verify();
}
void testEdit() {
    testSearchScope();
    auto t = dataCSV("Имя;Город;Цена;Шт;Код\r\n  иВАН  "
                     ";Москва;99,5;2;MR-1201\r\nАлина;Москва;100;4;MR-1215\r\nЯн;Омск;ошибка;2;XX-12\r\nВася;Омск;"
                     "200;3;MR-1300\r\n");
    Rule r = operation("percent", {2}, "12.5");
    r.params["precision"] = "2";
    r.conditions = {quickCondition(1, "Москва"), quickCondition(2, ">= 100")};
    auto p = prepare(t, {}, r);
    OK(p.matched == Fields{2} && p.changed == 1 && p.issues == 0);
    OK(p.numericCount == 1 && p.difference == 12.5);
    auto out = materialize(p);
    OK(t->cell(2, 2) == "100" && out->cell(2, 2) == "112.5" && out->cell(1, 2) == "99,5");
    OK(materialize(p, {0}) == t);
    r.any = true;
    p = prepare(t, {}, r);
    OK(p.matched == Fields{1, 2, 4} && materialize(p)->cell(1, 2) == "111,94");
    auto shown = std::make_shared<Results>();
    shown->rows = {1, 3, 4};
    p = prepare(t, {true, 2, 5, shown}, r);
    OK(p.matched == Fields{4});
    r.conditions.clear();
    p = prepare(t, {}, r);
    OK(p.issues == 1 && p.rowsFor("issues") == Fields{3});
    OK(materialize(p)->cell(3, 2) == "ошибка");
    OK(audit(p, "issues")->height() == 2 && audit(p, "changes")->height() == 4);
    OK(project(t, {3}, true)->cell(1, 0) == "Ян");
    OK(runRule(t, operation("clean", {0}))->cell(1, 0) == "иВАН");
    OK(runRule(t, operation("upper", {0, 1}))->cell(2, 1) == "МОСКВА");
    r = operation("percent", {3, 2}, "10");
    r.params["new"] = "Итог";
    p = prepare(t, {}, r);
    OK(p.addedSources == Fields{3, 2} && p.originalColumn(5) == 3 && p.originalColumn(6) == 2);
    OK(p.added.size() == 2 && p.numericCount == 7 && p.issues == 1);
    out = materialize(p);
    OK(out->width() == 7 && out->cell(0, 5) == "Итог · D Шт" && out->cell(0, 6) == "Итог · C Цена");
    OK(out->cell(2, 5) == "4.4" && out->cell(2, 6) == "110" && out->cell(2, 2) == "100");
    OK(out->cell(3, 6).empty() && out->cell(3, 2) == "ошибка");
    r = operation("fill", {1}, "Не задано");
    r.params["new"] = "Город 2";
    out = runRule(t, r);
    OK(out->cell(4, 5) == "Омск");
    r = operation("formula", {}, "[Цена] * [Шт] + max(1,abs(-2))");
    r.params["new"] = "Итого";
    out = runRule(t, r);
    OK(out->width() == 6 && out->cell(0, 5) == "Итого" && out->cell(1, 5) == "201" && out->cell(3, 5).empty());
    r.params["value"] = "(C + 1) * D";
    OK(runRule(t, r)->cell(2, 5) == "404");
    r.params["value"] = "1 / (D - 2)";
    OK(prepare(t, {}, r).issues == 2);
    r.params["value"] = "system(1)";
    rejects([&] { runRule(t, r); });
    r = operation("template", {}, "{Код} • {#B} {{ok}}");
    r.params["new"] = "Карточка";
    OK(runRule(t, r)->cell(1, 5) == "MR-1201 • Москва {ok}");
    r = operation("example", {4});
    r.examples = {{"MR-1201", "1201"}, {"MR-1215", "1215"}};
    p = prepare(t, {}, r);
    out = materialize(p);
    OK(out->cell(4, 4) == "1300" && out->cell(3, 4) == "XX-12" && p.issues == 1 && !p.hint.empty());
    r = operation("dict", {1});
    r.mapping = {{"Москва", "Омск"}, {"Омск", "Томск"}};
    out = runRule(t, r);
    OK(out->cell(1, 1) == "Омск" && out->cell(3, 1) == "Томск");
    r.mapping.emplace_back("Омск", "Москва");
    rejects([&] { runRule(t, r); });
    r = operation("split", {4}, "-");
    out = runRule(t, r);
    OK(out->cell(2, 5) == "MR" && out->cell(2, 6) == "1215");
    r = operation("substitute", {4}, "^MR-(\\d+)$", "ID-$1");
    r.params["regex"] = "true";
    OK(runRule(t, r)->cell(2, 4) == "ID-1215");
    r = operation("sequence", {}, "101", "ID-");
    r.params["new"] = "№";
    r.params["increment"] = "2";
    OK(runRule(t, r)->cell(3, 5) == "ID-105");
    r.op = "uuid";
    out = runRule(t, r);
    OK(out->cell(1, 5).size() == 36 && out->cell(1, 5) != out->cell(2, 5));
    r = operation("dropColumns", {3, 0});
    OK(runRule(t, r)->width() == 3 && runRule(t, r)->cell(1, 2) == "MR-1201");
    r = operation("keepRows");
    r.conditions = {quickCondition(1, "Омск")};
    OK(runRule(t, r)->height() == 3 && runRule(t, r)->cell(1, 0) == "Ян");
    r.op = "removeRows";
    OK(runRule(t, r)->height() == 3 && runRule(t, r)->cell(1, 1) == "Москва");
    auto c = std::make_shared<std::atomic_bool>(true);
    try {
        prepare(t, {}, r, {}, true, c);
        OK(false);
    } catch (const Cancelled&) {
        OK(true);
    }
    auto lines =
        dataCSV("A;B;C;D;E\n8 (999) 000-00-01;\"<b>текст</b>&nbsp;ещё\";mail@EXAMPLE.ORG;x[first]y;24.12.2026\n");
    OK(runRule(lines, operation("phone", {0}))->cell(1, 0) == "+79990000001");
    OK(runRule(lines, operation("html", {1}))->cell(1, 1) == "текст ещё");
    auto values = dataCSV("Телефон;Текст;Число\n0079001234567;<p "
                          "lang='я'>А</p><sCrIpT>1+2</script>Б<!--В-->;-1,200.20\n90+01234567;x < "
                          "3;123456,789\n+79001234567;\"А &amp; Б\";1 234,567\n");
    auto tel = operation("phone", {0});
    tel.params["country"] = "+7";
    auto telPlan = prepare(values, {}, tel);
    OK(telPlan.issues == 1 && materialize(telPlan)->cell(1, 0) == "+79001234567");
    tel.params["country"] = "9a";
    rejects([&] { prepare(values, {}, tel); });
    auto markup = runRule(values, operation("html", {1}));
    OK(markup->cell(1, 1) == "А Б" && markup->cell(2, 1) == "x < 3" && markup->cell(3, 1) == "А & Б");
    auto dec = operation("decimal", {2});
    dec.params["style"] = "thousands";
    dec.params["decimal"] = "dot";
    auto dp = prepare(values, {}, dec);
    OK(dp.issues == 2 && materialize(dp)->cell(1, 2) == "-1200.20");
    OK(runRule(lines, operation("domain", {2}))->cell(1, 2) == "example.org");
    OK(runRule(lines, operation("between", {3}, "[", "]"))->cell(1, 3) == "first");
    OK(runRule(lines, operation("date", {4}))->cell(1, 4) == "2026-12-24");
    OK(runRule(lines, operation("shift", {4}, "86400"))->cell(1, 4) == "25.12.2026");
}
void testQuality() {
    auto t = dataCSV("Время;A;B;Пусто\n0;0;0;\n1;;;\n3;;12;\n4;20;;\n5;;;\n6;10;12;\n7;100;12;\n8;9;12;\n9;;;\n");
    Rule r = operation("interpolate", {1});
    r.keys = {0};
    auto p = prepare(t, {}, r);
    auto out = materialize(p);
    OK(out->cell(2, 1) == "5" && out->cell(3, 1) == "15" && out->cell(5, 1) == "15" && p.issues == 1);
    r.params["new"] = "Ряд";
    auto trace = runRule(t, r);
    OK(trace->width() == 5 && trace->cell(0, 4) == "Ряд" && trace->cell(2, 4) == "5" &&
       trace->cell(4, 4) == "20" && trace->cell(2, 1) == "");
    r.params.erase("new");
    r.params["limit"] = "1";
    OK(prepare(t, {}, r).changed == 1);
    auto gaps = dataCSV("Time;Signal\n01:00:00;1\n01:00:01;2\n01:00:01;3\n01:00:05;4\n;5\n");
    auto times = operation("validate", {0}, "2");
    times.params["style"] = "time";
    OK(prepare(gaps, {}, times).rowsFor("issues") == Fields{3, 4, 5});
    r = operation("spikes", {1}, "50");
    OK(prepare(t, {}, r).rowsFor("issues") == Fields{7});
    r.params["style"] = "replace";
    OK(runRule(t, r)->cell(7, 1) == "9.5");
    OK(runRule(t, operation("forward", {1, 2}))->cell(3, 1) == "0");
    OK(runRule(t, operation("backward", {1, 2}))->cell(2, 1) == "20");
    OK(runRule(t, operation("dropEmptyCols"), {true, 2, 3, {}})->width() == 3);
    auto uneven = dataCSV("ID;Дата\na;29.02.2024\nb;31.11.2025\n;\nc\n");
    OK(runRule(uneven, operation("dropEmptyRows"))->height() == 4);
    r = operation("validate");
    OK(prepare(uneven, {}, r).issues == 1);
    r.params["style"] = "date";
    r.columns = {1};
    r.params["skipEmpty"] = "true";
    OK(prepare(uneven, {}, r).rowsFor("issues") == Fields{2});
    r.params["style"] = "empty";
    OK(prepare(uneven, {}, r).issues == 2);
    r.params["style"] = "regex";
    r.params["value"] = "[a-z]";
    r.columns = {0};
    OK(prepare(uneven, {}, r).issues == 0);
}

void testMatch() {
    auto t = dataCSV("Код;Город;Имя;Телефон;Метка\n AB;Уфа;Алиса;;первая\nab "
                     ";уфа;;12;вторая\nX;Москва;Илья;;нет\nX;Москва;Илья;43;да\n;Омск;;;нет\n");
    Rule r = operation("dedup");
    r.keys = {0, 1};
    r.params = {{"style", "complete"}, {"ignoreSpace", "1"}, {"ignoreCase", "1"}};
    auto p = prepare(t, {}, r);
    OK(p.groupCount == 2 && p.issues == 1 && p.rowsFor("remove") == Fields{2, 3});
    auto out = materialize(p);
    OK(out->height() == 4 && out->cell(2, 3) == "43" && out->cell(1, 2) == "Алиса");
    r.params["merge"] = "1";
    r.params["combine"] = "1";
    p = prepare(t, {}, r);
    out = materialize(p);
    OK(p.rowsFor("duplicates") == Fields{1, 2, 3, 4});
    OK(out->cell(1, 3) == "12" && out->cell(1, 4) == "первая / вторая");
    rejects([&] { materialize(p, {1}); });
    r.params["style"] = "last";
    OK(runRule(t, r)->cell(1, 0) == "ab ");
    auto dates = dataCSV("Код;Дата\n1;03.05.2024\n1;03.05.2025\n1;01.01.2020\n2;\n2;02.05.2023\n");
    auto pick = operation("dedup");
    pick.keys = {0};
    pick.order = 1;
    pick.params["style"] = "latest";
    auto byDate = prepare(dates, {}, pick);
    OK(byDate.rowsFor("keep") == Fields{2} && byDate.rowsFor("conflict") == Fields{4, 5});
    pick.preferred = {3, 4};
    byDate = prepare(dates, {}, pick);
    OK(byDate.rowsFor("keep") == Fields{3, 4} && !byDate.issues);
    auto a = dataCSV("ID;Цена;Статус\nA;10;запас\nB;20;заказ\nC;30;норма\nD;40;дубль\nD;45;дубль\nE;10;норма\n");
    auto b = dataCSV("Цена2;ключ\n10;A\n30;B\n70;C\n80;C\n100;F\n");
    r = operation("compare", {1});
    r.keys = {0};
    r.rightKeys = {1};
    r.rightColumns = {0};
    p = prepare(a, {}, r, b, true);
    out = materialize(p);
    OK(out->cell(2, 1) == "30" && out->cell(3, 1) == "30" && p.changed == 1);
    OK(p.rowsFor("same") == Fields{1} && p.rowsFor("missing") == Fields{6} && p.rowsFor("extra") == Fields{5});
    OK(p.rowsFor("conflict") == Fields{3, 4, 5});
    r.params["conflicts"] = "last";
    OK(materialize(prepare(a, {}, r, b))->cell(3, 1) == "80");
    r.params["conflicts"] = "first";
    OK(materialize(prepare(a, {}, r, b))->cell(3, 1) == "70");
    r.columns = {none};
    OK(materialize(prepare(a, {}, r, b))->cell(0, 3) == "Цена2");
    auto log = dataCSV("Время;Скорость\n10:05:01.100;2\n10:05:02.201;4\n10:05:03.600;0\n");
    auto ref = dataCSV("T;GPS\n10:05:01.000;1\n10:05:02.000;3\n10:05:03.000;5\n");
    r = operation("sync", {none});
    r.keys = {0};
    r.rightKeys = {0};
    r.rightColumns = {1};
    p = prepare(log, {}, r, ref);
    out = materialize(p);
    OK(p.changed == 2 && out->cell(1, 2) == "1" && out->cell(2, 2) == "3" && out->cell(3, 2) == "");
    r.params["offset"] = "0.5";
    r.params["tolerance"] = "100";
    p = prepare(log, {}, r, ref);
    OK(p.rowsFor("changes") == Fields{3});
}
void testExport() {
    auto t = dataCSV("id;название;цена\nABC;Москва;99,5\nZ;../../..;45\nX;Москва;30\n");
    auto parts = partition(*t, true, 1, 0);
    OK(parts.size() == 2 && parts[0].rows == Fields{1, 3} && parts[1].name.find('/') == string::npos);
    OK(partition(*t, true, none, 2).size() == 2);
    auto other = dataCSV("цена;id;вес\n36;D;150\n");
    auto file =
        (std::filesystem::temp_directory_path() / ("bloodcsv-combine-" + std::to_string(getpid()) + ".csv"))
            .string();
    auto stamp = save(*other, file, Stamp{});
    auto combined = mergeTables(t, {file}, true, true, "Пример", {}, nullptr);
    OK(statFile(file) == stamp);
    OK(combined->width() == 5 && combined->height() == 5 && combined->cell(4, 0) == "D" &&
       combined->cell(4, 1) == "");
    OK(combined->cell(4, 2) == "36" && combined->cell(4, 3) == "150" && combined->cell(1, 4) == "Пример");
    std::filesystem::remove(file);
    auto log = dataCSV("T;Y;GPS\n2024-01-02;0;22\n2024-01-03;1;23\n2024-01-04;;24\n2024-01-05;5;25\n");
    auto all = selectRows(*log, {}, Rule{});
    auto chart = plot(*log, all, 0, 1, false, 2048);
    OK(chart.y1 == 5 && chart.time && chart.points.size() == 3 && chart.points.back().start);
    OK(timeRange(*log, all, 0, chart.x0, chart.x0 + 86400) == Fields{1, 2});
    OK(plot(*log, all, 2, 1, true, 100).points.size() == 3);
}
void testPipeline() {
    auto t = dataCSV("Имя;Цена;Ненужный\n  А ;100;1\nА;25;2\nБ;10;3\n");
    auto reversed = dataCSV("Цена;Ненужный;Имя\n55;1; В \n40;2;Г\n");
    auto bad = dataCSV("Имя;Цена\nД;20\n");
    auto r = operation("dedup");
    r.keys = {0};
    r.params["style"] = "last";
    std::vector<Step> steps = {{operation("dropColumns", {2}), {{2, "Ненужный"}}, "Убрать столбец"},
                               {operation("trim", {0}), {{0, "Имя"}}, "Пробелы"},
                               {r, {{0, "Имя"}}, "Повторы"},
                               {operation("percent", {1}, "20"), {{1, "Цена"}}, "Наценка"},
                               {operation("output", {}, "tab", "crlf"), {}, "Вывод"}};
    auto prices = dataCSV("Цена;Код\n999;Б\n700;А\n");
    Step update;
    update.rule = operation("compare", {1});
    update.rule.keys = {0};
    update.rule.rightKeys = {0};
    update.rule.rightColumns = {1};
    update.bindings = {{1, "Цена"}, {0, "Имя"}};
    update.refBindings = {{1, "Цена"}, {0, "Код"}};
    update.name = "Сверка";
    auto appended = steps;
    appended.push_back(update);
    rejects([&] { runSteps(t, true, appended); });
    appended.back().reference = prices;
    OK(runSteps(t, true, appended).result->cell(2, 1) == "999");
    auto run = runSteps(t, true, steps);
    OK(run.result->height() == 3 && run.result->width() == 2 && run.impact.size() == 5);
    OK(run.result->cell(1, 1) == "30" && run.result->output.separator == '\t' &&
       run.result->output.line == EOL::CRLF);
    OK(runSteps(reversed, true, steps).result->cell(2, 0) == "48");
    rejects([&] { runSteps(bad, true, steps); });
    string folder = (std::filesystem::temp_directory_path() / "bloodcsv-test-XXXXXXXX").string();
    OK(mkdtemp(folder.data()));
    struct Cleanup {
        string path;
        ~Cleanup() { std::filesystem::remove_all(path); }
    } cleanup{folder};
    auto first = save(*t, folder + "/a.csv", Stamp{});
    auto second = save(*reversed, folder + "/b.csv", Stamp{});
    save(*bad, folder + "/c.csv", Stamp{});
    auto batch = previewFolder(folder, steps, true);
    OK(batch.items.size() == 3 && batch.items.front().problem.empty() && !batch.items.back().problem.empty());
    auto stop = std::make_shared<std::atomic_bool>(false);
    try {
        saveBatch(batch, folder, stop, [&](size_t n, size_t) {
            if (n == 1)
                stop->store(true);
        });
        OK(false);
    } catch (const Cancelled&) {
        OK(true);
    }
    for (auto& child : std::filesystem::directory_iterator(folder))
        OK(!child.is_directory());
    auto dest = saveBatch(batch, folder);
    OK(std::filesystem::exists(dest + "/Отчёт bloodCSV.csv"));
    OK(!std::filesystem::exists(dest + "/c.csv"));
    OK(Table(load(dest + "/b.csv")).cell(1, 0) == "66");
    OK(statFile(folder + "/a.csv") == first && statFile(folder + "/b.csv") == second);
    auto parts = partition(*t, true, none, 2);
    string partPath = saveParts(t, true, parts, folder);
    OK(Table(load(partPath + "/" + parts.back().name)).cell(1, 0) == "Б");
    save(*bad, folder + "/b.csv", second);
    rejects([&] { saveBatch(batch, folder); });
    for (auto& child : std::filesystem::directory_iterator(folder))
        OK(!child.path().filename().string().starts_with(".bloodcsv-"));
}
void testBroad() {
    string data = "код;сумма;текст\r\n";
    for (unsigned i = 0; i < 20000; ++i)
        data += std::to_string(i) + ";20;\"один;два \"\"три\"\"\"" + (i % 2 ? "\n" : "\r\n");
    auto t = dataCSV(data);
    auto r = operation("multiply", {1}, "2");
    auto p = prepare(t, {}, r);
    auto out = materialize(p, {1, 15389});
    OK(p.changed == 20000 && out->cell(2, 1) == "20" && out->cell(15390, 1) == "20" &&
       out->cell(20000, 1) == "40");
    auto original = serialize(*out);
    for (size_t i = 0; (i = original.find(";40;", i)) != string::npos; i += 4)
        original[i + 1] = '2';
    OK(original == data);
    r = operation("template", {}, "{код};{текст}\n");
    r.params["new"] = "Итог";
    out = runRule(t, r);
    OK(out->height() == 20001 && out->cell(20000, 3) == "19999;один;два \"три\"\n" && out->cell(0, 3) == "Итог");
    auto series = selectRows(*t, {}, Rule{});
    auto plotData = plot(*t, series, 0, 1, false, 100);
    OK(plotData.valid == 20000 && plotData.x0 == 0 && plotData.x1 == 19999 && plotData.points.size() <= 600);
}
void test100(const string& path) {
    auto t = std::make_shared<Table>(load(path));
    OK(t->height() == 1123422);
    auto r = operation("percent", {4}, "12.5");
    r.params["precision"] = "2";
    auto start = Clock::now();
    auto p = prepare(t, {}, r);
    auto mid = Clock::now();
    auto out = materialize(p);
    auto end = Clock::now();
    OK(p.changed == 1123421 && p.issues == 0 && out->height() == t->height() && out->width() == t->width());
    OK(t->cell(1123421, 4) == "149,99" && out->cell(1123421, 4) == "168,74");
    for (Id row = 1; row < t->height(); row += 177) {
        for (Id c = 0; c < t->width(); ++c)
            if (c != 4)
                OK(out->cell(row, c) == t->cell(row, c));
    }
    auto encoded = serialize(*out);
    auto reopened = dataCSV(encoded);
    OK(reopened->cell(1, 4) == "113,77" && reopened->height() == out->height());
    std::cout << "100 MB / " << p.changed << " prices / preview "
              << std::chrono::duration<double>(mid - start).count() << " s / apply "
              << std::chrono::duration<double>(end - mid).count() << " s / output " << encoded.size()
              << " bytes\n";
}
} // namespace
int main(int argc, char **argv) {
    try {
        testScalar();
        testEdit();
        testQuality();
        testMatch();
        testExport();
        testPipeline();
        testBroad();
        if (argc > 1)
            test100(argv[1]);
        std::cout << "PASS " << checked << " checks in the bulk editor\n";
    } catch (const std::exception& e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
}
