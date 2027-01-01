#pragma once
#import "Editor.h"
#include "Pipeline.hpp"

namespace pk::ui {
using namespace pk::studio;
NSDictionary *object(id value);
NSArray *list(id value);
string text(id value);
Id column(id value);
bool flag(id value);
Fields indices(id value);
Rule ruleFrom(id value);
std::vector<Step> stepsFrom(id value);
NSDictionary *describe(Snapshot table, bool header, Id start = 0, Id active = none);
NSDictionary *page(const Plan& plan, View category, Id page);
NSDictionary *inspect(const Plan&, Id index, Id page, Id part);
NSDictionary *summary(const Plan& plan);
NSDictionary *runInfo(const Run& run);
NSDictionary *batchInfo(const Batch& batch);
NSArray *samples(const Table& t, bool header, Id limit = 5);
NSDictionary *frequencies(Snapshot table, const Scope& scope, Id col, View query, const Cancel& stop);
NSDictionary *series(Snapshot table, const Scope& scope, const Rule& rule, bool gps, const Cancel& stop);
struct Workspace {
    Snapshot base, ref, prepared;
    bool header = false, refHeader = false;
    Id first = 0, last = 0;
    Selection selection;
    std::shared_ptr<const Results> visible;
    string name, refName, basePath, refPath;
    std::vector<string> mergedPaths;
    Stamp destination(const string& target) const;
    std::vector<string> variants;
    std::shared_ptr<const Plan> plan;
    std::shared_ptr<const std::vector<Part>> parts;
    std::shared_ptr<const Batch> batch;
    size_t version = 0;
    string action;
    Scope scope(View type) const;
    void reset();
    void check(id expected) const;
    Rule read(NSDictionary *message, const Cancel& stop) const;
    NSDictionary *firstExamples(NSDictionary *message, const Cancel& stop) const;
    NSDictionary *perform(NSDictionary *message, NSArray<NSURL *> *urls, const Cancel& stop,
                          const Progress& notify);
};
} // namespace pk::ui
