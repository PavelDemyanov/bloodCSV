#pragma once
#import "Editor.h"
#import <WebKit/WebKit.h>
@interface PKStudio : NSWindowController <WKScriptMessageHandlerWithReply, WKNavigationDelegate, NSWindowDelegate>
@property (nonatomic, readonly) WKWebView *web;
#ifdef BLOODCSV_TESTS
// Use synthetic paths for file workflow tests without dismissing system dialogs.
@property (nonatomic, copy) NSArray<NSURL *> * (^testSelection)(NSString *command);
#endif
@end
