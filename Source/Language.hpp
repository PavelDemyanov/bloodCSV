#pragma once
#include <atomic>
#include <map>
#include <string>

namespace pk {
// Loaded once on the main thread. Model and background jobs never hold Cocoa objects.
// Only literal UI text is passed to tr(); data, expressions and column names are opaque.
using Translations = std::map<std::string, std::string, std::less<>>;
inline std::atomic<const Translations *> activeTranslations{nullptr};
inline bool english() {
    return activeTranslations.load(std::memory_order_acquire) != nullptr;
}
inline const char *tr(const char *key) {
    auto catalog = activeTranslations.load(std::memory_order_acquire);
    if (catalog) {
        auto it = catalog->find(key);
        if (it != catalog->end())
            return it->second.c_str();
    }
    return key;
}
} // namespace pk
