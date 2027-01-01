#pragma once
#import <Cocoa/Cocoa.h>

constexpr NSInteger defaultHistoryLimit = 100;
constexpr NSInteger maximumHistoryLimit = 1000;

NSString *PKL(NSString *source) __attribute__((format_arg(1)));
// Undo entries retain a stable source key even if the UI language changes later.
inline NSString *PKAction(NSString *sourceKey) {
    return sourceKey;
}
NSString *PKLanguagePreference();
NSString *PKAutomaticLanguage();
NSString *PKLanguageFor(NSString *preference, NSString *primary);
void PKConfigureLanguage();
NSInteger PKHistoryLimit();
void PKSetHistoryLimit(NSInteger steps);
void PKSetLanguage(NSString *code);
void PKResetPreferences();
