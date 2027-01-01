#import "Preferences.h"
#include "Language.hpp"
#include <algorithm>

namespace {
NSString *const languageKey = @"InterfaceLanguage";
NSString *const historyKey = @"UndoHistoryLimit";
NSDictionary<NSString *, NSString *> *translationTable;
NSString *primaryLanguage;

void loadCatalog() {
    NSURL *url = [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"en.lproj/Localizable.strings"];
    NSString *source = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil];
    translationTable = [source propertyListFromStringsFileFormat] ?: @{};
}
void updateLanguage() {
    static pk::Translations catalog;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        loadCatalog();
        for (NSString *key in translationTable)
            catalog.emplace(key.UTF8String, translationTable[key].UTF8String);
    });
    bool en = [PKLanguageFor(PKLanguagePreference(), primaryLanguage) isEqual:@"en"];
    pk::activeTranslations.store(en ? &catalog : nullptr, std::memory_order_release);
}
} // namespace

NSString *PKL(NSString *source) {
    return pk::english() && source.length ? (translationTable[source] ?: source) : source;
}
NSString *PKLanguagePreference() {
    auto lang = [NSUserDefaults.standardUserDefaults stringForKey:languageKey];
    return ([lang isEqual:@"ru"] || [lang isEqual:@"en"]) ? lang : @"auto";
}
NSString *PKLanguageFor(NSString *preference, NSString *primary) {
    if ([preference isEqual:@"ru"] || [preference isEqual:@"en"])
        return preference;
    // Do not fall through to Russian if it is only a secondary language.
    NSString *tag = [primary.lowercaseString stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
    return [tag isEqual:@"ru"] || [tag hasPrefix:@"ru-"] ? @"ru" : @"en";
}
NSString *PKAutomaticLanguage() {
    return PKLanguageFor(@"auto", primaryLanguage);
}
void PKConfigureLanguage() {
    primaryLanguage = NSLocale.preferredLanguages.firstObject;
#ifdef BLOODCSV_TESTS
    auto env = NSProcessInfo.processInfo.environment;
    primaryLanguage = env[@"PK_PRIMARY"] ?: @"ru";
    PKResetPreferences();
    if (env[@"PK_LANGUAGE"])
        PKSetLanguage(env[@"PK_LANGUAGE"]);
#endif
    updateLanguage();
    // Only the running process gets this hint, before AppKit initializes its standard panels.
    auto defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *args =
        [[defaults volatileDomainForName:NSArgumentDomain] mutableCopy] ?: [NSMutableDictionary dictionary];
    args[@"AppleLanguages"] = @[ pk::english() ? @"en" : @"ru" ];
    [defaults setVolatileDomain:args forName:NSArgumentDomain];
}
NSInteger PKHistoryLimit() {
    id raw = [NSUserDefaults.standardUserDefaults objectForKey:historyKey];
    if (![raw isKindOfClass:NSNumber.class])
        return defaultHistoryLimit;
    NSInteger steps = [raw integerValue];
    return steps >= 1 && steps <= maximumHistoryLimit ? steps : defaultHistoryLimit;
}
void PKSetHistoryLimit(NSInteger steps) {
    [NSUserDefaults.standardUserDefaults setInteger:std::clamp<NSInteger>(steps, 1, maximumHistoryLimit)
                                             forKey:historyKey];
}
void PKSetLanguage(NSString *code) {
    if ([code isEqual:@"en"] || [code isEqual:@"ru"])
        [NSUserDefaults.standardUserDefaults setObject:code forKey:languageKey];
    else
        [NSUserDefaults.standardUserDefaults removeObjectForKey:languageKey];
    updateLanguage();
}
void PKResetPreferences() {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:historyKey];
    PKSetLanguage(@"auto");
}
