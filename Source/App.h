#pragma once
#import "CSVAssociation.h"
#import "Editor.h"

@class PKSettings;
@interface PKApp : NSObject <NSApplicationDelegate, PKOwner, NSMenuDelegate, NSMenuItemValidation>
@property (nonatomic, strong) NSMutableArray<PKEditor *> *documents;
@property (nonatomic, strong) NSWindow *welcome;
@property (nonatomic, strong) NSMenu *recent;
@property (nonatomic, strong) PKCSVAssociation *csvAssociation;
@property (nonatomic, strong) PKSettings *settings;
@property (nonatomic, strong) NSMenuItem *csvMenuItem;
@property (nonatomic, weak) PKTool *csvWelcomeButton;
- (void)openDemo:(id)sender;
- (void)openLog:(id)sender;
- (void)newDocument:(id)sender;
- (void)openDocument:(id)sender;
- (void)startScreen:(id)sender;
- (NSArray<NSURL *> *)recentURLs;
- (void)clearHistory:(id)sender;
- (void)openURL:(NSURL *)url sample:(BOOL)sample;
@end
@interface PKApp (CSVPreferences)
- (void)showSettings:(id)sender;
- (void)configureCSV:(id)sender;
- (void)refreshCSVPreference;
@end
@interface PKApp (Menus)
- (void)menus;
- (void)showShortcuts:(id)sender;
@end
#ifdef BLOODCSV_TESTS
void RunIntegration(PKApp *);
void EditorReady(PKEditor *);
#endif
