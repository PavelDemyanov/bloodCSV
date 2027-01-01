#pragma once
#import "Editor.h"

@interface PKApp : NSObject <NSApplicationDelegate, PKOwner, NSMenuDelegate>
@property (nonatomic, strong) NSMutableArray<PKEditor *> *documents;
@property (nonatomic, strong) NSWindow *welcome;
@property (nonatomic, strong) NSMenu *recent;
- (void)openDemo:(id)sender;
- (void)openLog:(id)sender;
- (void)newDocument:(id)sender;
- (void)openDocument:(id)sender;
- (void)startScreen:(id)sender;
- (NSArray<NSURL *> *)recentURLs;
- (void)clearHistory:(id)sender;
- (void)openURL:(NSURL *)url sample:(BOOL)sample;
@end
@interface PKApp (Menus)
- (void)menus;
- (void)showShortcuts:(id)sender;
@end
#ifdef BLOODCSV_TESTS
void RunIntegration(PKApp *);
void EditorReady(PKEditor *);
#endif
