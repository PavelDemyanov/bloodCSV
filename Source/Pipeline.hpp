#pragma once
#include "Studio.hpp"

namespace pk::studio {
struct Step {
    Rule rule;
    std::map<Id, string> bindings;
    string name;
    bool header = true;
    Snapshot reference = {};
    bool referenceHeader = true;
    std::map<Id, string> refBindings = {};
};
struct Impact {
    string label, before, after, warning;
    uint64_t matched = 0, changed = 0, issues = 0;
};
struct Run {
    Snapshot result;
    std::vector<Impact> impact;
    uint64_t changed = 0, issues = 0;
};
struct BatchItem {
    string path, problem;
    Stamp stamp;
    uint64_t rows = 0, changed = 0, issues = 0;
};
struct Batch {
    std::vector<Step> steps;
    std::vector<BatchItem> items;
    bool header = true;
};
Rule bind(const Step&, const Table&, bool);
void loadDictionary(Rule&, Snapshot, bool, const Cancel& stop = {});
Run runSteps(Snapshot table, bool header, const std::vector<Step>&, const Cancel& stop = {},
             const Progress& notify = {});
Batch previewFolder(const string& path, std::vector<Step> steps, bool header, const Cancel& stop = {},
                    const Progress& notify = {});
string saveBatch(const Batch& batch, const string& path, const Cancel& stop = {}, const Progress& notify = {});
string saveParts(Snapshot table, bool header, const std::vector<Part>& parts, const string& path,
                 const Cancel& stop = {}, const Progress& notify = {});
} // namespace pk::studio
