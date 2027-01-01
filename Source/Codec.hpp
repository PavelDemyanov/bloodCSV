#pragma once
#include "Table.hpp"

namespace pk {
void decode(Source& source, Encoding requested);
void encode(string& data, const Format& format);
} // namespace pk
