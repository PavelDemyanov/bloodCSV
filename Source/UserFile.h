#pragma once
#include "Table.hpp"

namespace pk {
// Direct destinations chosen in Finder or a save panel may have no access to sibling files.
Stamp writeUserFile(View bytes, const string& path, std::optional<Stamp> expected, const Cancel& cancel = {});
inline Stamp saveUserFile(const Table& table, const string& path, std::optional<Stamp> expected,
                          const Cancel& cancel) {
    auto bytes = serialize(table, cancel);
    return writeUserFile(bytes, path, expected, cancel);
}
} // namespace pk
