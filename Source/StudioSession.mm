#import "StudioJSON.h"
#import "UserFile.h"
#include <sys/stat.h>
using namespace pk;
using namespace pk::studio;
namespace pk::ui {
Scope Workspace::scope(View type) const {
    if (type == "all")
        return {header, 0, none, {}};
    if (type == "selection")
        return {header, first, last, visible};
    return {header, 0, none, visible};
}
void Workspace::reset() {
    plan.reset();
    prepared.reset();
    batch.reset();
    parts.reset();
    mergedPaths.clear();
    action.clear();
    ++version;
}
void Workspace::check(id expected) const {
    if (column(expected) != version)
        throw std::runtime_error(pk::tr("Данные изменились. Обновите предпросмотр."));
}
Rule Workspace::read(NSDictionary *m, const Cancel& stop) const {
    auto rule = ruleFrom(m[@"rule"]);
    if (rule.op == "dict" && rule.flag("fromRef"))
        loadDictionary(rule, ref, refHeader, stop);
    return rule;
}
NSDictionary *Workspace::firstExamples(NSDictionary *m, const Cancel& stop) const {
    if (base->height() < 100000)
        return nil;
    const auto r = ruleFrom(m[@"rule"]);
    static const std::set<string> allOrNothing = {
        "dedup", "compare", "sync", "dropEmptyCols", "dropColumns", "backward", "interpolate", "spikes", "uuid"};
    if (allOrNothing.contains(r.op) || r.flag("fromRef"))
        return nil;
    auto s = scope(text(m[@"scope"]));
    Id first = s.first();
    if (s.visible) {
        auto& rows = s.visible->rows;
        auto at = std::lower_bound(rows.begin(), rows.end(), first);
        if (size_t(rows.end() - at) <= 2048)
            return nil;
        auto part = std::make_shared<Results>();
        part->rows.assign(at, at + 2048);
        s.visible = part;
    } else {
        if (first >= base->height() || std::min(s.end, base->height()) <= first + 2048)
            return nil;
        s.end = first + 2048;
    }
    auto early = prepare(base, s, r, {}, true, stop);
    if (early.deltas.empty())
        return nil;
    return summary(early);
}
static NSDictionary *withVersion(NSDictionary *data, size_t version) {
    NSMutableDictionary *d = [data mutableCopy];
    d[@"version"] = @(version);
    return d;
}
static string path(NSArray<NSURL *> *urls) {
    auto u = urls.firstObject;
    if (!u || !u.fileURL || !u.fileSystemRepresentation)
        throw std::runtime_error(pk::tr("Укажите файл или папку."));
    return string(u.fileSystemRepresentation);
}
static RowSet exceptions(id array) {
    auto ids = indices(array);
    return RowSet(ids.begin(), ids.end());
}
Stamp Workspace::destination(const string& target) const {
    // The source's stamp can describe a previous save, or be empty after
    // compaction. Check the actual document and all input paths as well.
    struct stat status{};
    bool exists = ::lstat(target.c_str(), &status) == 0;
    if (!exists && errno != ENOENT)
        throw std::runtime_error(pk::tr("Не удалось проверить файл для сохранения."));
    if (exists && !S_ISREG(status.st_mode))
        throw std::runtime_error(pk::tr("Выберите обычный файл для сохранения."));
    auto matches = [&](const string& path) {
        if (path.empty())
            return false;
        if (path == target)
            return true;
        struct stat st{};
        return exists && !::stat(path.c_str(), &st) && st.st_ino == status.st_ino && st.st_dev == status.st_dev;
    };
    auto sameStamp = [&](Snapshot t) {
        if (!exists || !t)
            return false;
        const auto& stamp = t->source->stamp;
        return stamp.ino && stamp.ino == uint64_t(status.st_ino) && stamp.device == uint64_t(status.st_dev);
    };
    if (matches(basePath) || matches(refPath) || sameStamp(base) || sameStamp(ref) ||
        std::any_of(mergedPaths.begin(), mergedPaths.end(), matches))
        throw std::runtime_error(pk::tr("Для экспорта выберите новое имя. Оригинал останется без изменений."));
    if (!exists)
        return {};
    auto current = statFile(target);
    if (current.ino != uint64_t(status.st_ino) || current.device != uint64_t(status.st_dev))
        throw std::runtime_error(pk::tr("Файл изменился. Выберите его ещё раз."));
    return current;
}
NSDictionary *Workspace::perform(NSDictionary *m, NSArray<NSURL *> *urls, const Cancel& stop,
                                 const Progress& notify) {
    auto cmd = text(m[@"cmd"]);
    auto s = scope(text(m[@"scope"]));
    if (cmd == "describe")
        return describe(base, header, column(m[@"start"]), none);
    if (cmd == "values")
        return frequencies(base, s, column(m[@"column"]), text(m[@"query"]), stop);
    if (cmd == "reference" || cmd == "refHeader") {
        auto incoming = cmd == "reference" ? std::make_shared<const Table>(load(path(urls), {}, stop)) : ref;
        if (!incoming)
            throw std::runtime_error(pk::tr("Выберите второй файл."));
        bool h = cmd == "refHeader" ? flag(m[@"header"]) : incoming->source->header;
        NSMutableDictionary *d = [describe(incoming, h) mutableCopy];
        poll(stop);
        reset();
        ref = incoming;
        refHeader = h;
        if (cmd == "reference") {
            refName = UTF(urls.firstObject.lastPathComponent);
            refPath = path(urls);
        }
        d[@"name"] = NSStr(refName);
        d[@"sample"] = samples(*ref, refHeader);
        return d;
    }
    if (cmd == "preview") {
        auto rule = read(m, stop);
        reset();
        auto next = std::make_shared<Plan>(prepare(base, s, rule, ref, refHeader, stop));
        poll(stop);
        plan = next;
        action = text(m[@"label"]);
        return withVersion(summary(*plan), version);
    }
    if (cmd == "inspect") {
        check(m[@"version"]);
        if (!plan)
            throw std::runtime_error(pk::tr("Обновите предпросмотр."));
        return inspect(*plan, column(m[@"index"]), column(m[@"page"]), column(m[@"part"]));
    }
    if (cmd == "page") {
        check(m[@"version"]);
        if (!plan)
            throw std::runtime_error(pk::tr("Обновите предпросмотр."));
        return page(*plan, text(m[@"category"]), column(m[@"page"]));
    }
    auto recipe = [&] {
        auto steps = stepsFrom(m[@"steps"]);
        for (auto& step : steps)
            if (step.rule.op == "compare" || step.rule.op == "sync" || step.rule.flag("fromRef")) {
                if (!ref)
                    throw std::runtime_error(pk::tr("Выберите второй файл для рецепта."));
                if (refHeader != step.referenceHeader)
                    throw std::runtime_error(pk::tr("Проверьте режим заголовков во втором файле."));
                step.reference = ref;
            }
        return steps;
    };
    if (cmd == "recipe") {
        reset();
        auto run = runSteps(base, header, recipe(), stop, notify);
        prepared = run.result;
        action = "Рецепт";
        return withVersion(runInfo(run), version);
    }
    if (cmd == "batch") {
        reset();
        batch = std::make_shared<const Batch>(previewFolder(path(urls), recipe(), header, stop, notify));
        return withVersion(batchInfo(*batch), version);
    }
    if (cmd == "merge") {
        reset();
        std::vector<string> paths;
        for (NSURL *u in urls)
            paths.emplace_back(u.fileSystemRepresentation);
        prepared = mergeTables(base, paths, header, flag(m[@"origin"]), name, stop, notify);
        mergedPaths = std::move(paths);
        action = "Объединение файлов";
        return withVersion(
            @{
                @"type" : @"merge",
                @"files" : @(mergedPaths.size() + 1),
                @"added" : @(prepared->height() - base->height()),
                @"data" : describe(prepared, header),
                @"sample" : samples(*prepared, false, 6)
            },
            version);
    }
    if (cmd == "split") {
        reset();
        parts = std::make_shared<const std::vector<Part>>(
            partition(*base, header, column(m[@"column"]), column(m[@"size"]), stop));
        auto rows = [NSMutableArray array];
        for (auto& part : *parts)
            [rows addObject:@{@"title" : NSStr(part.name), @"matched" : @(part.rows.size())}];
        return withVersion(@{@"type" : @"split", @"rows" : rows}, version);
    }
    if (cmd == "writeBatch" || cmd == "writeParts") {
        check(m[@"version"]);
        auto folder = path(urls);
        string dest;
        if (cmd == "writeBatch" && batch)
            dest = saveBatch(*batch, folder, stop, notify);
        else if (cmd == "writeParts" && parts)
            dest = saveParts(base, header, *parts, folder, stop, notify);
        else
            throw std::runtime_error(pk::tr("Повторите предпросмотр."));
        return @{@"path" : NSStr(dest)};
    }
    if (cmd == "plot") {
        auto rule = read(m, stop);
        reset();
        return withVersion(series(base, s, rule, flag(m[@"gps"]), stop), version);
    }
    if (cmd == "export") {
        check(m[@"version"]);
        auto file = path(urls);
        auto expected = destination(file);
        auto category = text(m[@"category"]);
        auto exclude = exceptions(m[@"excluded"]);
        Snapshot output;
        if (plan) {
            if (flag(m[@"audit"]))
                output = audit(*plan, category, exclude, stop);
            else if (category == "result")
                output = materialize(*plan, exclude, stop);
            else {
                auto rows = plan->rowsFor(category, exclude);
                if (rows.empty())
                    throw std::runtime_error(pk::tr("В выбранной группе нет строк для экспорта."));
                output =
                    category == "extra" ? project(plan->ref, rows, plan->refHeader) : project(base, rows, header);
            }
        } else if (prepared)
            output = prepared;
        if (!output)
            throw std::runtime_error(pk::tr("Сначала обновите предпросмотр."));
        saveUserFile(*output, file, expected, stop);
        return @{@"path" : NSStr(file)};
    }
    throw std::runtime_error(pk::tr("Неизвестная команда."));
}
} // namespace pk::ui
