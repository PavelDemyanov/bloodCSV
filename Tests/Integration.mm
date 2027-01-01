#import "App.h"
#import "Format.h"
#import "StudioPanel.h"
#import <mach/mach.h>
#include <fstream>
#include <ctime>

using namespace pk;
using Clock = std::chrono::steady_clock;
static unsigned assertions = 0;
static PKApp *session;
static NSString *directory;
static NSString *mode;
static NSURL *filesRoot;
static NSURL *fileInTest(NSString *path) {
    return [filesRoot URLByAppendingPathComponent:path];
}
static NSData *contents(NSString *name) {
    return [NSData dataWithContentsOfURL:fileInTest(name)];
}
static const char *priceData = "Артикул,Цена,Склад,Описание\nA,100,Север,\"1,2\"\nB,200,Юг,Класс\nC,200,Север,"
                               "Лист\nD,300,Юг,Товар\nE,400,Восток,\"две\nстроки\"\n";
static const char *incoming = "Цена;Артикул\n125;A\n;B\n280;C\n290;C\n550;F\n";
static Clock::time_point opened;
static uint64_t rss();
static int sequence = 0;
static std::weak_ptr<const Source> oldSource;
static __weak PKEditor *oldController;
static __weak NSWindow *oldWindow;
static double millis(Clock::time_point a) {
    return std::chrono::duration<double, std::milli>(Clock::now() - a).count();
}
static uint64_t rss() {
    mach_task_basic_info info = {};
    mach_msg_type_number_t size = MACH_TASK_BASIC_INFO_COUNT;
    task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &size);
    return info.resident_size;
}
static void fail(const char *file, int line, const char *expr) {
    fprintf(stderr, "FAIL %s:%d %s\n", file, line, expr);
    fflush(stderr);
    exit(2);
}
#define CHECK(...)                                                                                                \
    do {                                                                                                          \
        if (!(__VA_ARGS__))                                                                                       \
            fail(__FILE__, __LINE__, #__VA_ARGS__);                                                               \
        ++assertions;                                                                                             \
    } while (false)
static void checkRelease() {
    if (!sequence)
        return;
    CHECK(oldSource.expired() && !oldWindow && !oldController && !session.documents.count);
    printf("After close | docs %lu | old refs %ld | controller %d | window %d | RSS %.2f MB\n",
           (unsigned long)session.documents.count, oldSource.use_count(), oldController ? 1 : 0, oldWindow ? 1 : 0,
           rss() / 1e6);
}
static void done() {
    printf("PASS %u UI checks\n", assertions);
    fflush(stdout);
    exit(0);
}
static NSURL *url(NSString *file) {
    return [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:file]];
}
static void shot(NSWindow *window, NSString *name) {
    if (!getenv("PK_CAPTURE"))
        return;
    [window.contentView layoutSubtreeIfNeeded];
    [window displayIfNeeded];
    [CATransaction flush];
    NSView *v = window.contentView;
    auto b = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:b];
    NSData *data = [b representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    CHECK([data writeToURL:url([name stringByAppendingPathExtension:@"png"]) atomically:YES]);
}
static void until(BOOL (^condition)(), void (^then)(), int limit = 800) {
    if (condition()) {
        Main(then);
        return;
    }
    if (limit <= 0)
        fail(__FILE__, __LINE__, "timed out waiting for an async change");
    Later(.015, ^{
        until(condition, then, limit - 1);
    });
}
static void draw(PKEditor *editor) {
    [editor.window.contentView layoutSubtreeIfNeeded];
    [editor.window displayIfNeeded];
    [CATransaction flush];
}
static NSEvent *key(PKEditor *editor, unsigned short code, NSString *chars, NSEventModifierFlags flags = 0) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                            location:NSZeroPoint
                       modifierFlags:flags
                           timestamp:NSProcessInfo.processInfo.systemUptime
                        windowNumber:editor.window.windowNumber
                             context:nil
                          characters:chars
         charactersIgnoringModifiers:chars
                           isARepeat:NO
                             keyCode:code];
}
static void go(PKEditor *editor, unsigned short code, NSEventModifierFlags flags = 0) {
    [editor.grid handleKey:key(editor, code, @"", flags)];
}
static void menu(PKEditor *editor, unsigned short keyCode, NSString *letter,
                 NSEventModifierFlags flags = NSEventModifierFlagCommand) {
    BOOL ok = NO;
    if (editor.window.isKeyWindow) {
        // AppKit's charactersIgnoringModifiers preserves Shift, including for Command-Shift-Z.
        NSString *chars = (flags & NSEventModifierFlagShift) ? letter.uppercaseString : letter;
        ok = [NSApp.mainMenu performKeyEquivalent:key(editor, keyCode, chars, flags)];
    } else {
        // A background app has no key window. Run the same menu action against this
        // document explicitly so the test cannot send keystrokes to a different app.
        for (NSMenuItem *top in NSApp.mainMenu.itemArray) {
            for (NSMenuItem *item in top.submenu.itemArray) {
                BOOL shifted = (flags & NSEventModifierFlagShift) && ![letter isEqual:letter.uppercaseString];
                NSString *chars = shifted ? letter.uppercaseString : letter;
                NSEventModifierFlags mask = shifted ? (flags & ~NSEventModifierFlagShift) : flags;
                if ([item.keyEquivalent isEqual:chars] && item.keyEquivalentModifierMask == mask) {
                    CHECK([editor respondsToSelector:item.action] && [editor validateMenuItem:item]);
                    ok = [NSApp sendAction:item.action to:editor from:item];
                    break;
                }
            }
            if (ok)
                break;
        }
    }
    if (!ok)
        fprintf(stderr, "Menu key not routed: %s (%s)\n", letter.UTF8String,
                editor.window.firstResponder.className.UTF8String);
    CHECK(ok);
}
static void writeText(NSTextField *v, NSString *s) {
    NSTextView *ed = (NSTextView *)v.currentEditor;
    CHECK(ed);
    [ed insertText:s replacementRange:NSMakeRange(0, ed.string.length)];
}
static void single(PKEditor *editor, Id r, Id c, NSInteger clicks = 1) {
    auto rect = [editor.grid boundsOf:r column:c];
    auto p = [editor.grid.body convertPoint:NSMakePoint(NSMidX(rect), NSMidY(rect)) toView:nil];
    NSEvent *e = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                    location:p
                               modifierFlags:0
                                   timestamp:NSProcessInfo.processInfo.systemUptime
                                windowNumber:editor.window.windowNumber
                                     context:nil
                                 eventNumber:2
                                  clickCount:clicks
                                    pressure:1];
    [editor.grid.body mouseDown:e];
    [editor.grid.body mouseUp:e];
}
static NSView *findView(NSView *v, Class type) {
    if ([v isKindOfClass:type])
        return v;
    for (NSView *child in v.subviews)
        if (auto found = findView(child, type))
            return found;
    return nil;
}
static void openNext();
static void openRepeatedly();
static void openShape();
@interface PKEditor (StudioQA)
- (void)verifyToolbar;
- (void)verifyStudio;
- (void)verifyLog;
- (void)verifyStudioOptions;
- (void)verifyStudioCancellation:(WKWebView *)web;
- (void)verifyStudioLayout:(WKWebView *)web;
- (void)verifyStudioDetail:(WKWebView *)web;
- (void)verifyStudioTools:(WKWebView *)web;
- (void)verifyVariants;
- (void)verifyFiles;
- (void)verifyBulk:(double)openMs;
@end
@interface PKEditor (PreferencesQA)
- (void)verifyPreferences;
- (void)verifyPinch;
- (void)verifyEnglish;
- (void)verifyStoreScreens;
@end
static void verifyCSVAssociation();
@interface PKEditor (QA)
- (void)verifyEditing;
- (void)verifyQuick;
- (void)verifyCount;
- (void)verifyFilteredNavigation;
- (void)verifyQuickKeys;
- (void)verifyTypingDuringFind;
- (void)verifyValues;
- (void)verifyPanels;
- (void)verifyShape:(double)openMs;
- (void)verifyLarge:(double)openMs;
@end
static NSTextField *filterCount(NSView *panel) {
    for (NSView *child in panel.subviews)
        if ([child.identifier isEqualToString:@"filterCount"])
            return (NSTextField *)child;
    return nil;
}
@implementation PKEditor (QA)
- (void)verifyFilteredNavigation {
    [self.window makeKeyAndOrderFront:nil];
    self.window.appearance =
        [NSAppearance appearanceNamed:[mode hasSuffix:@"light"] ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    CHECK(_sample && _header && _grid.rowCount == 1200 && _table->cell(5, 3) == "230.64");
    CHECK(_grid.selection.row == 4 && _grid.selection.col == 3);
    [self focusGrid];
    [self filterAtRow:5 column:3];
    until(
        ^BOOL {
            return !self.busy;
        },
        ^{
            PKGrid *grid = self.grid;
            CHECK(grid.rowCount == 3 && [grid physical:grid.selection.row] == 5);
            CHECK([grid physical:1] == 16 && [grid physical:2] == 156);
            for (auto z : {0.7, 1., 1.5, 2.0}) {
                [grid setZoom:z];
                CGFloat numberWidth =
                    [@"1200" sizeWithAttributes:@{NSFontAttributeName : Digits(11.5 * z, NSFontWeightMedium)}]
                        .width;
                CHECK(NSWidth(grid.subviews[1].frame) >= ceil(numberWidth) + 18);
                [grid selectPhysical:5 column:3];
                [grid handleKey:key(self, kVK_ANSI_7, @"7")];
                NSTextView *ed = (NSTextView *)self.window.firstResponder;
                CHECK(grid.editing && [ed.string isEqual:@"7"] && [self->_value.stringValue isEqual:@"7"]);
                [ed insertText:@"89" replacementRange:ed.selectedRange];
                CHECK([ed.string isEqual:@"789"] && [self->_value.stringValue isEqual:@"789"]);
                shot(self.window, [NSString stringWithFormat:@"nav-%d", (int)(z * 100)]);
                [ed doCommandBySelector:@selector(cancelOperation:)];
                CHECK(!grid.editing && !self.dirty && [self->_value.stringValue isEqual:@"230.64"]);
            }
            [grid setZoom:1];
            [grid selectPhysical:16 column:3];
            [grid edit:nil];
            CHECK(grid.editing);
            [NSApp postEvent:key(self, kVK_Return, @"\r", NSEventModifierFlagShift) atStart:YES];
            until(
                ^BOOL {
                    return !grid.editing;
                },
                ^{
                    CHECK([grid physical:grid.selection.row] == 5);
                    [grid selectPhysical:16 column:3];
                    [self.window makeFirstResponder:self->_value];
                    writeText(self->_value, @"230.64");
                    CHECK(self->_editingBar);
                    [NSApp postEvent:key(self, kVK_Return, @"\r", NSEventModifierFlagShift) atStart:YES];
                    until(
                        ^BOOL {
                            return !self->_editingBar;
                        },
                        ^{
                            CHECK([grid physical:grid.selection.row] == 5 && !self.dirty);
                            [grid edit:@"8"];
                            [(NSTextView *)self.window.firstResponder
                                doCommandBySelector:@selector(insertNewline:)];
                            until(
                                ^BOOL {
                                    return !self->_pendingRows && !self.busy;
                                },
                                ^{
                                    CHECK(grid.rowCount == 2 && [grid physical:grid.selection.row] == 16);
                                    CHECK(self.table->cell(5, 3) == "8" && self.table->cell(16, 3) == "230.64");
                                    [grid edit:@"7"];
                                    [(NSTextView *)self.window.firstResponder
                                        doCommandBySelector:@selector(insertTab:)];
                                    until(
                                        ^BOOL {
                                            return !self->_pendingRows && !self.busy;
                                        },
                                        ^{
                                            CHECK(grid.rowCount == 1 &&
                                                  [grid physical:grid.selection.row] == 156 &&
                                                  grid.selection.col == 4);
                                            [self undoChange:nil];
                                            until(
                                                ^BOOL {
                                                    return !self.busy;
                                                },
                                                ^{
                                                    CHECK(grid.rowCount == 2 &&
                                                          [grid physical:grid.selection.row] == 16 &&
                                                          grid.selection.col == 3);
                                                    [self undoChange:nil];
                                                    until(
                                                        ^BOOL {
                                                            return !self.busy;
                                                        },
                                                        ^{
                                                            CHECK(grid.rowCount == 3 &&
                                                                  [grid physical:grid.selection.row] == 5 &&
                                                                  grid.selection.col == 3 && !self.dirty);
                                                            [self clearFilters:nil];
                                                            CHECK(grid.rowCount == 1200 &&
                                                                  [grid physical:grid.selection.row] == 5);
                                                            done();
                                                        });
                                                });
                                        });
                                });
                        });
                });
        });
}
- (void)verifyCount {
    [self.window makeKeyAndOrderFront:nil];
    CHECK(_header && _grid.rowCount == 1123421);
    [self focusGrid];
    [_grid selectPhysical:5 column:0];
    [self filterCurrentColumn:nil];
    auto panel = _quickPopover.contentViewController.view;
    auto list = (NSTableView *)findView(panel, NSTableView.class);
    auto input = (NSSearchField *)findView(panel, NSSearchField.class);
    auto count = filterCount(panel);
    CHECK(count && list && input);
    until(
        ^BOOL {
            return list.numberOfRows == 100000;
        },
        ^{
            // Both matches are beyond the bounded value list. The first
            // calculation must be cancelled when the query changes.
            CHECK([count.stringValue containsString:@"сокращён"]);
            writeText(input, @">= 1");
            Later(.04, ^{
                writeText(input, @"> 1123419");
                until(
                    ^BOOL {
                        return [count.stringValue hasPrefix:@"2 строки из "];
                    },
                    ^{
                        CHECK([count.stringValue containsString:Count(1123421)]);
                        CHECK(list.numberOfRows == 2);
                        auto last = [list viewAtColumn:0 row:1 makeIfNecessary:YES];
                        NSButton *option = (NSButton *)last.subviews.lastObject;
                        CHECK([option.title isEqual:@"01123421"]);
                        shot(panel.window, @"count-outside-list");
                        // Multi-select both values beyond the initial cap.
                        for (NSInteger i = 0; i < list.numberOfRows; ++i) {
                            auto row = [list viewAtColumn:0 row:i makeIfNecessary:YES];
                            [(NSButton *)row.subviews.firstObject performClick:nil];
                        }
                        CHECK([count.stringValue hasPrefix:@"2 строки из "]);
                        [(NSTextView *)input.currentEditor doCommandBySelector:@selector(insertNewline:)];
                        until(
                            ^BOOL {
                                return !self.busy && !self->_quickPopover.shown;
                            },
                            ^{
                                CHECK(self.grid.rowCount == 2 && [self.grid physical:0] == 1123420);
                                CHECK([self.grid physical:1] == 1123421);
                                CHECK(self->_columnFilters.at(0).choices.contains("01123421"));
                                CHECK(self->_columnFilters.at(0).choices.contains("01123420"));
                                [self.grid selectPhysical:1123420 column:1];
                                [self findInColumn:nil];
                                self->_filter.selected = YES;
                                writeText(self->_search, @"Пермь");
                                [self focusGrid];
                                until(
                                    ^BOOL {
                                        return !self->_waitingFind && self.grid.rowCount == 1;
                                    },
                                    ^{
                                        CHECK([self.grid physical:0] == 1123421);
                                        [self filterCurrentColumn:nil];
                                        auto second = self->_quickPopover.contentViewController.view;
                                        auto options = (NSTableView *)findView(second, NSTableView.class);
                                        until(
                                            ^BOOL {
                                                return options.numberOfRows > 0;
                                            },
                                            ^{
                                                CHECK(options.numberOfRows == 1);
                                                [self->_quickPopover close];
                                                [self.grid selectPhysical:1123421 column:0];
                                                [self filterCurrentColumn:nil];
                                                auto third = self->_quickPopover.contentViewController.view;
                                                auto note = filterCount(third);
                                                until(
                                                    ^BOOL {
                                                        return [note.stringValue hasPrefix:@"1 строка из "];
                                                    },
                                                    ^{
                                                        CHECK([note.stringValue isEqual:@"1 строка из 1"]);
                                                        [self->_quickPopover close];
                                                        [self closeFind:nil];
                                                        CHECK(self.grid.rowCount == 2);
                                                        [self clearFilters:nil];
                                                        CHECK(!self.dirty && self.grid.rowCount == 1123421);
                                                        done();
                                                    });
                                            });
                                    });
                            });
                    });
            });
        });
}

- (void)verifyTypingDuringFind {
    [self.window makeKeyAndOrderFront:nil];
    [_grid select:Selection::cell(4, 3) reveal:YES];
    [self findInColumn:nil];
    _filter.selected = YES;
    writeText(_search, @"230.64");
    [self focusGrid];
    [_grid edit:@"8"];
    CHECK(_grid.editing && _waitingFind && !self.dirty);
    until(
        ^BOOL {
            return !self->_waitingFind;
        },
        ^{
            CHECK(self->_pendingRows && self.grid.editing && !self.dirty);
            NSTextView *ed = (NSTextView *)self.window.firstResponder;
            [ed insertText:@"9" replacementRange:ed.selectedRange];
            CHECK([ed.string isEqual:@"89"] && [self->_value.stringValue isEqual:@"89"]);
            [ed doCommandBySelector:@selector(cancelOperation:)];
            until(
                ^BOOL {
                    return self.grid.filtered && !self->_pendingRows;
                },
                ^{
                    CHECK(!self.dirty && self.grid.rowCount == 73 &&
                          [self.grid physical:self.grid.selection.row] == 5);
                    [self closeFind:nil];
                    [self filterWith:pk::studio::quickCondition(3, ">230")];
                    until(
                        ^BOOL {
                            return !self.busy;
                        },
                        ^{
                            auto visible = self.grid.rowCount;
                            CHECK([self.grid physical:self.grid.selection.row] == 5);
                            [self.grid edit:@"231.88"];
                            auto field = (NSTextView *)self.window.firstResponder;
                            [field doCommandBySelector:@selector(insertTab:)];
                            CHECK(self.grid.rowCount == visible && self.grid.selection.col == 4 && !self.busy);
                            [self.grid selectPhysical:5 column:3];
                            [self.grid edit:@"9"];
                            [(NSTextView *)self.window.firstResponder
                                doCommandBySelector:@selector(insertNewline:)];
                            CHECK(!self.busy && self.table->cell(5, 3) == "9");
                            // The next edit can begin before a deferred visibility update.
                            [self.grid edit:@"8"];
                            Later(.1, ^{
                                CHECK(self.grid.editing && [self->_value.stringValue isEqual:@"8"]);
                                [self.grid finishEditing:NO];
                                until(
                                    ^BOOL {
                                        return !self->_pendingRows;
                                    },
                                    ^{
                                        CHECK(self.grid.rowCount == visible - 1 &&
                                              [self.grid physical:self.grid.selection.row] == 402);
                                        CHECK(self.table->cell(402, 3) == "230.01");
                                        [self undoChange:nil];
                                        until(
                                            ^BOOL {
                                                return !self.busy;
                                            },
                                            ^{
                                                CHECK(self.grid.rowCount == visible &&
                                                      self.table->cell(5, 3) == "231.88");
                                                [self undoChange:nil];
                                                until(
                                                    ^BOOL {
                                                        return !self.busy;
                                                    },
                                                    ^{
                                                        CHECK(!self.dirty && self.grid.rowCount == visible);
                                                        done();
                                                    });
                                            });
                                    });
                            });
                        });
                });
        });
}
- (void)verifyQuickKeys {
    [self.window makeKeyAndOrderFront:nil];
    [_grid select:Selection::cell(4, 3) reveal:YES];
    NSRect rect = [_grid boundsOf:0 column:3];
    NSView *head = _grid.subviews[2];
    auto arrow = ^{
        NSPoint pos = [head convertPoint:NSMakePoint(NSMaxX(rect) - 13, 15) toView:nil];
        auto e = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                    location:pos
                               modifierFlags:NSEventModifierFlagOption
                                   timestamp:NSProcessInfo.processInfo.systemUptime
                                windowNumber:self.window.windowNumber
                                     context:nil
                                 eventNumber:3
                                  clickCount:1
                                    pressure:1];
        [head mouseDown:e];
        [head mouseUp:e];
    };
    arrow();
    until(
        ^BOOL {
            return !self.busy;
        },
        ^{
            CHECK(!self->_quickPopover && self.grid.rowCount == 73 &&
                  [self->_clearFilters.title containsString:@"230.64"]);
            CHECK([self.grid physical:self.grid.selection.row] == 5);
            arrow();
            CHECK(!self.grid.filtered && self.grid.rowCount == 57879);
            [self->_quickTool performClick:nil];
            auto content = self->_quickPopover.contentViewController.view;
            auto list = (NSTableView *)findView(content, NSTableView.class);
            until(
                ^BOOL {
                    return list.numberOfRows == 800;
                },
                ^{
                    auto input = (NSSearchField *)findView(content, NSSearchField.class);
                    [(NSTextView *)input.currentEditor doCommandBySelector:@selector(moveDown:)];
                    CHECK(list.selectedRow == 0);
                    [list keyDown:key(self, kVK_Space, @" ")];
                    [list selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
                    [list keyDown:key(self, kVK_Space, @" ")];
                    CHECK(self->_quickPopover.shown);
                    CHECK([filterCount(content).stringValue hasPrefix:@"146 строк из "]);
                    [list keyDown:key(self, kVK_Return, @"\r")];
                    until(
                        ^BOOL {
                            return !self.busy;
                        },
                        ^{
                            CHECK(!self->_quickPopover.shown && self.grid.rowCount == 146 &&
                                  self->_columnFilters.at(3).choices.size() == 2);
                            [self clearFilters:nil];
                            [self filterCurrentColumn:nil];
                            auto panel = self->_quickPopover.contentViewController.view;
                            auto values = (NSTableView *)findView(panel, NSTableView.class);
                            until(
                                ^BOOL {
                                    return values.numberOfRows == 800;
                                },
                                ^{
                                    auto box = (NSButton *)findView(
                                        [values viewAtColumn:0 row:0 makeIfNecessary:YES], NSButton.class);
                                    CHECK(box);
                                    [box performClick:nil];
                                    CHECK(self->_quickPopover.shown);
                                    [box performClick:nil];
                                    auto row = [values viewAtColumn:0 row:0 makeIfNecessary:YES];
                                    NSButton *value = (NSButton *)row.subviews.lastObject;
                                    CHECK([value isKindOfClass:NSButton.class] && [value.title isEqual:@"226.00"]);
                                    [value performClick:nil];
                                    until(
                                        ^BOOL {
                                            return !self.busy;
                                        },
                                        ^{
                                            CHECK(self.grid.rowCount == 73 &&
                                                  self->_columnFilters.at(3).choices.contains("226.00"));
                                            [self clearFilters:nil];
                                            CHECK(self.grid.rowCount == 57879 && !self.dirty);
                                            done();
                                        });
                                });
                        });
                });
        });
}
- (void)verifyQuick {
    [self.window makeKeyAndOrderFront:nil];
    self.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    CHECK(_header && _grid.rowCount == 57879 && _table->width() == 63);
    draw(self);
    single(self, 4, 3, 2);
    CHECK(_grid.editing && _table->cell(5, 3) == "230.64");
    NSTextView *ed = (NSTextView *)self.window.firstResponder;
    CHECK([ed isKindOfClass:NSTextView.class] && ed.alignment == NSTextAlignmentRight);
    CHECK(ed.selectedRange.length == 6);
    shot(self.window, @"edit-start");
    [ed insertText:@"7" replacementRange:ed.selectedRange];
    CHECK([_value.stringValue isEqualToString:@"7"]);
    shot(self.window, @"edit-seven");
    [ed doCommandBySelector:@selector(cancelOperation:)];
    CHECK(!_grid.editing && !self.dirty && [_value.stringValue isEqualToString:@"230.64"]);
    shot(self.window, @"edit-cancel");
    CHECK(_confirmDraft.hidden && _discardDraft.hidden && !_expand.hidden);
    [_grid handleKey:key(self, kVK_ANSI_7, @"7")];
    CHECK(!_confirmDraft.hidden && !_discardDraft.hidden && _expand.hidden);
    [_discardDraft performClick:nil];
    CHECK(!_grid.editing && !self.dirty && _confirmDraft.hidden && _table->cell(5, 3) == "230.64");
    [_grid handleKey:key(self, kVK_ANSI_7, @"7")];
    [_confirmDraft performClick:nil];
    CHECK(!_grid.editing && self.dirty && _confirmDraft.hidden && _table->cell(5, 3) == "7");
    CHECK(_grid.selection.row == 4 && _grid.selection.col == 3);
    [self undoChange:nil];
    CHECK(!self.dirty && _table->cell(5, 3) == "230.64");
    [self.window makeFirstResponder:_value];
    writeText(_value, @"888");
    draw(self);
    CHECK(_editingBar && !_confirmDraft.hidden && _expand.hidden);
    shot(self.window, @"edit-bar");
    [_discardDraft performClick:nil];
    CHECK(!_editingBar && !self.dirty && _table->cell(5, 3) == "230.64" && [_value.stringValue isEqual:@"230.64"]);
    [self.window makeFirstResponder:_value];
    writeText(_value, @"999");
    [_confirmDraft performClick:nil];
    CHECK(!_editingBar && self.dirty && _confirmDraft.hidden && _table->cell(5, 3) == "999");
    [self undoChange:nil];
    CHECK(!self.dirty && _table->cell(5, 3) == "230.64");
    [_grid handleKey:key(self, kVK_ANSI_1, @"1")];
    ed = (NSTextView *)self.window.firstResponder;
    CHECK(_grid.editing && [ed.string isEqualToString:@"1"]);
    [ed insertText:@"40.5" replacementRange:ed.selectedRange];
    shot(self.window, @"edit-typed");
    [ed doCommandBySelector:@selector(insertTab:)];
    CHECK(self.dirty && _table->cell(5, 3) == "140.5" && _grid.selection.col == 4);
    [self undoChange:nil];
    CHECK(!self.dirty && _table->cell(5, 3) == "230.64");
    [_grid select:Selection::cell(4, 3) reveal:YES];
    NSRect rect = [_grid boundsOf:0 column:3];
    NSView *head = _grid.subviews[2];
    CHECK(head.frame.origin.y == 0 && NSWidth(head.bounds) > 800);
    NSPoint pos = [head convertPoint:NSMakePoint(NSMaxX(rect) - 13, 15) toView:nil];
    auto e = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                location:pos
                           modifierFlags:0
                               timestamp:NSProcessInfo.processInfo.systemUptime
                            windowNumber:self.window.windowNumber
                                 context:nil
                             eventNumber:3
                              clickCount:1
                                pressure:1];
    [head mouseDown:e];
    [head mouseUp:e];
    CHECK(_quickPopover.shown);
    auto panel = _quickPopover.contentViewController.view;
    until(
        ^BOOL {
            return [(NSTableView *)findView(panel, NSTableView.class) numberOfRows] > 1;
        },
        ^{
            auto input = (NSSearchField *)findView(panel, NSSearchField.class);
            CHECK(input && input.currentEditor);
            shot(panel.window, @"filter-open");
            writeText(input, @"> 230");
            auto list = (NSTableView *)findView(panel, NSTableView.class);
            until(
                ^BOOL {
                    return list.numberOfRows == 399;
                },
                ^{
                    CHECK(
                        [filterCount(panel).stringValue hasPrefix:[Rows(28729) stringByAppendingString:@" из "]]);
                    shot(panel.window, @"filter-numbers");
                    [(NSTextView *)input.currentEditor doCommandBySelector:@selector(insertNewline:)];
                    until(
                        ^BOOL {
                            return !self.busy && !self->_quickPopover.shown && self.grid.filtered;
                        },
                        ^{
                            CHECK(self.grid.rowCount == 72 * 399 + 1);
                            CHECK(!self->_clearFilters.hidden && [self.grid.filterColumns containsIndex:3]);
                            shot(self.window, @"filter-on");
                            [self filterWith:pk::studio::quickCondition(6, "=98")];
                            until(
                                ^BOOL {
                                    return !self.busy;
                                },
                                ^{
                                    CHECK(self.grid.filterColumns.count == 2);
                                    auto visible = self.grid.rowCount;
                                    CHECK(visible == 9576);
                                    [self findText:nil];
                                    CHECK(self->_scope.numberOfItems <= 3);
                                    writeText(self->_search, @"230.64");
                                    until(
                                        ^BOOL {
                                            return !self->_waitingFind;
                                        },
                                        ^{
                                            CHECK(self->_results && self->_results->cells.size() > 0);
                                            for (auto hit : self->_results->cells)
                                                CHECK([self.grid display:rowOf(hit)] != none);
                                            [self closeFind:nil];
                                            CHECK(self.grid.rowCount == visible);
                                            [self->_clearFilters performClick:nil];
                                            CHECK(!self.grid.filtered && self.grid.rowCount == 57879);
                                            self.window.appearance =
                                                [NSAppearance appearanceNamed:NSAppearanceNameAqua];
                                            [self.window setContentSize:NSMakeSize(890, 510)];
                                            [self.grid select:Selection::cell(4, 3) reveal:YES];
                                            [self.grid edit:@"9"];
                                            shot(self.window, @"edit-light");
                                            [self.grid finishEditing:NO];
                                            [self focusGrid];
                                            go(self, kVK_DownArrow, NSEventModifierFlagOption);
                                            CHECK(self->_quickPopover.shown);
                                            [self->_quickPopover close];
                                            CHECK(!self.dirty);
                                            done();
                                        });
                                });
                        });
                });
        });
}
- (void)verifyValues {
    [_grid select:Selection::cell(2, 2) reveal:YES];
    [self focusGrid];
    [_frequencies performClick:nil];
    until(
        ^BOOL {
            return self.window.attachedSheet != nil;
        },
        ^{
            Later(.4, ^{
                auto sheet = self.window.attachedSheet;
                CHECK([sheet.title isEqual:@"Значения столбца"]);
                NSSearchField *search = (NSSearchField *)findView(sheet.contentView, NSSearchField.class);
                NSTableView *table = (NSTableView *)findView(sheet.contentView, NSTableView.class);
                CHECK(search && table && table.numberOfRows > 10);
                CHECK(table.selectedRow == 0);
                shot(sheet, @"07-values");
                if ([mode isEqualToString:@"values"]) {
                    done();
                    return;
                }
                [sheet makeFirstResponder:search];
                writeText(search, @"кАрЕл");
                until(
                    ^BOOL {
                        return table.numberOfRows == 1;
                    },
                    ^{
                        [(NSTextView *)search.currentEditor doCommandBySelector:@selector(insertNewline:)];
                        until(
                            ^BOOL {
                                return !self.window.attachedSheet && !self->_waitingFind && self.grid.filtered;
                            },
                            ^{
                                CHECK(self.grid.rowCount == 12 && self.grid.selection.col == 2);
                                CHECK([self->_value.stringValue isEqual:@"Карелия"]);
                                [self closeFind:nil];
                                [self testQuery];
                            });
                    });
            });
        });
}
- (void)verifyRoundTrip:(double)openMs {
    CHECK(self.grid.rowCount == 1123421 && _table->width() == 8 && _header);
    go(self, kVK_End);
    draw(self);
    CHECK(self.grid.selection.row == 1123420 && self.grid.selection.col == 7);
    if (sequence == 2) {
        CHECK(self.fileURL.lastPathComponent && [self.fileURL.lastPathComponent hasPrefix:@"roundtrip-"]);
        CHECK(self->_table->cell(1123421, 7) == "Принято; \"кавычки\"\r\nвторая строка");
        CHECK(self->_table->cell(1, 0) == "00000001");
        CHECK(self->_table->cell(1123420, 0) == "01123420");
        CHECK(!self.dirty && self->_table->output.line == EOL::CRLF && self->_table->output.separator == ';');
        printf("UI reopen 100 MB in %.2f ms | field H1123421 and first/penultimate IDs verified\n", openMs);
        done();
    }
    CHECK(sequence == 1 && [_value.stringValue containsString:@"NEEDLE-END"]);
    auto original = self.fileURL;
    auto stamp = statFile(original.fileSystemRepresentation);
    auto output = url([NSString stringWithFormat:@"roundtrip-%@.csv", NSUUID.UUID.UUIDString]);
    CHECK(![NSFileManager.defaultManager fileExistsAtPath:output.path]);
    auto t = Clock::now();
    [_grid edit:nil];
    CHECK(_grid.editing && [self.window.firstResponder isKindOfClass:NSTextView.class]);
    auto field = (NSTextView *)self.window.firstResponder;
    [field insertText:@"Правка 1" replacementRange:NSMakeRange(0, field.string.length)];
    [field doCommandBySelector:@selector(insertNewline:)];
    draw(self);
    auto editMs = millis(t);
    CHECK(self.dirty && _table->cell(1123421, 7) == "Правка 1");
    auto start = Clock::now();
    [self write:output table:_table exportOnly:NO check:NO];
    until(
        ^BOOL {
            return !self.busy;
        },
        ^{
            draw(self);
            double writeMs = millis(start);
            CHECK([self.fileURL isEqual:output] && !self.dirty);
            CHECK(Table(load(output.fileSystemRepresentation)).cell(1123421, 7) == "Правка 1");
            [self editValue:@"Принято; \"кавычки\"\r\nвторая строка" row:1123421 col:7];
            [self focusGrid];
            auto again = Clock::now();
            menu(self, kVK_ANSI_S, @"s");
            until(
                ^BOOL {
                    return !self.busy;
                },
                ^{
                    draw(self);
                    auto saveMs = millis(again);
                    CHECK(!self.dirty && statFile(original.fileSystemRepresentation) == stamp);
                    printf("UI 100 MB | initial open %.2fms | inline edit with commit %.2fms | write new %.2fms | "
                           "save modified %.2fms\n",
                           openMs, editMs, writeMs, saveMs);
                    [self close];
                    Later(.2, ^{
                        checkRelease();
                        ++sequence;
                        opened = Clock::now();
                        [session openURL:output sample:NO];
                    });
                });
        });
}
- (void)verifyPanels {
    [_grid select:Selection::cell(0, 2) reveal:YES];
    [self focusGrid];
    menu(self, kVK_ANSI_E, @"e");
    until(
        ^BOOL {
            return !self->_waitingFind;
        },
        ^{
            CHECK(self->_results && self->_results->cells.size() == 12);
            [self filterResults:nil];
            CHECK(self.grid.filtered && self.grid.rowCount == 12);
            [self exportVisible:nil];
            Later(.9, ^{
                [self respondToSave];
            });
        });
}
- (void)respondToSave {
    auto sheet = self.window.attachedSheet;
    CHECK([sheet isKindOfClass:NSSavePanel.class]);
    NSSavePanel *panel = (NSSavePanel *)sheet;
    CHECK(
        [panel.directoryURL.URLByResolvingSymlinksInPath.path isEqual:url(@"").URLByResolvingSymlinksInPath.path]);
    NSString *filename = panel.nameFieldStringValue;
    CHECK([filename hasPrefix:@"export-"] && ![NSFileManager.defaultManager fileExistsAtPath:url(filename).path]);
    printf("Confirm the export to the test directory in the save panel.\n");
    until(
        ^BOOL {
            return self.window.attachedSheet == nil && !self.busy &&
                   [NSFileManager.defaultManager fileExistsAtPath:url(filename).path];
        },
        ^{
            Table saved(load(url(filename).fileSystemRepresentation));
            CHECK(saved.height() == 13 && saved.width() == 10 && saved.source->header);
            for (Id r = 1; r < saved.height(); ++r)
                CHECK(saved.cell(r, 2) == "Карелия");
            CHECK(!self.dirty && self.sample);
            [self closeFind:nil];
            [self.grid select:Selection::cell(19, 9) reveal:YES];
            [self openCellSheet:nil];
            Later(.5, ^{
                auto edit = (NSTextView *)self.window.attachedSheet.firstResponder;
                CHECK([edit isKindOfClass:NSTextView.class]);
                CHECK([edit.string containsString:@"лагерь"]);
                edit.string = @"Изменено в редакторе\nвторая строка";
                [self.window endSheet:self.window.attachedSheet returnCode:NSAlertFirstButtonReturn];
                Later(.15, ^{
                    CHECK(self->_table->cell(20, 9) == "Изменено в редакторе\nвторая строка");
                    done();
                });
            });
        },
        4000);
}
- (void)verifyEditing {
    CHECK(_grid.rowCount == 96 && _table->width() == 10 && _grid.header && _grid.window.isVisible);
    CHECK(_grid.selection.row == 0 && [_value.stringValue isEqualToString:@"MR-1201"]);
    shot(self.window, @"01-table");
    [self focusGrid];
    CHECK(self.window.firstResponder == _grid.body);
    single(self, 2, 1);
    CHECK(_grid.selection.row == 2 && _grid.selection.col == 1);
    single(self, 2, 1, 2);
    CHECK(_grid.editing);
    NSTextView *ed = (NSTextView *)self.window.firstResponder;
    CHECK([ed isKindOfClass:NSTextView.class]);
    [ed insertText:@"Тест; «А»" replacementRange:NSMakeRange(0, ed.string.length)];
    [ed doCommandBySelector:@selector(insertTab:)];
    CHECK(!_grid.editing && _grid.selection.col == 2);
    CHECK(_table->cell(3, 1) == "Тест; «А»" && self.dirty && _undo.size() == 1);
    menu(self, kVK_ANSI_Z, @"z");
    CHECK(_table->cell(3, 1) == "Куршская коса" && !self.dirty);
    [self redoChange:nil];
    CHECK(_table->cell(3, 1) == "Тест; «А»");
    [self undoChange:nil];
    go(self, kVK_RightArrow, NSEventModifierFlagShift);
    CHECK(_grid.selection.count() == 2);
    [self insertCells:nil];
    CHECK(_table->width() == 12 && _table->cell(3, 1).empty() && _table->cell(3, 3) == "Куршская коса");
    [self removeCells:nil];
    CHECK(_table->cell(3, 1) == "Куршская коса");
    [self undoChange:nil];
    [self undoChange:nil];
    CHECK(!self.dirty);
    [self rowBelow:nil];
    CHECK(_table->height() == 98);
    [self columnRight:nil];
    CHECK(_table->width() == 11);
    [self undoChange:nil];
    [self undoChange:nil];
    [_grid select:{1, 1, 2, 3} reveal:YES];
    menu(self, kVK_ANSI_C, @"c");
    [_grid select:Selection::cell(4, 4) reveal:YES];
    menu(self, kVK_ANSI_V, @"v");
    CHECK(_table->cell(5, 4) == "К подножию Белухи" && _table->cell(6, 5) == "Балтика");
    [self undoChange:nil];
    CHECK(!self.dirty);
    menu(self, kVK_ANSI_L, @"l");
    writeText(_address, @"H54");
    [(NSTextView *)_address.currentEditor doCommandBySelector:@selector(insertNewline:)];
    CHECK(_grid.selection.row == 53 && _grid.selection.col == 7);
    [self.window makeFirstResponder:_value];
    writeText(_value, @"62626");
    [(NSTextView *)_value.currentEditor doCommandBySelector:@selector(insertNewline:)];
    CHECK(_table->cell(54, 7) == "62626");
    [self undoChange:nil];
    CHECK(!self.dirty);
    [_grid select:Selection::cell(11, 2) reveal:YES];
    [self focusGrid];
    [self filterValue:nil];
    until(
        ^BOOL {
            return !self->_waitingFind;
        },
        ^{
            CHECK(self->_grid.rowCount == 12 && self->_grid.filtered);
            CHECK([self.grid physical:self.grid.selection.row] == 12);
            [self closeFind:nil];
            [self.grid select:Selection::cell(19, 9) reveal:YES];
            [self filterValue:nil];
            until(
                ^BOOL {
                    return !self->_waitingFind;
                },
                ^{
                    CHECK(self.grid.filtered && self.grid.rowCount == 3);
                    [self closeFind:nil];
                    [self verifyValues];
                });
        });
}
- (void)testQuery {
    [self focusGrid];
    menu(self, kVK_ANSI_F, @"f");
    CHECK(_isFind && _search.currentEditor);
    writeText(_search, @"карелия");
    until(
        ^BOOL {
            return !self->_waitingFind;
        },
        ^{
            [self verifyFind];
        });
}
- (void)verifyFind {
    CHECK(_results && _results->cells.size() == 12);
    CHECK(_grid.selection.row == 0 && _grid.selection.col == 2);
    [self nextMatch:nil];
    CHECK(_grid.selection.row == 11);
    [self previousMatch:nil];
    CHECK(_grid.selection.row == 0);
    [_filter performClick:nil];
    CHECK(_grid.filtered && _grid.rowCount == 12);
    [self activateFind:YES];
    draw(self);
    shot(self.window, @"02-search");
    _newText.stringValue = @"Север";
    [self replaceOne:nil];
    until(
        ^BOOL {
            return !self->_waitingFind;
        },
        ^{
            CHECK(self->_table->cell(1, 2) == "Север");
            CHECK(self->_grid.rowCount == 11);
            [self focusGrid];
            [self undoChange:nil];
            until(
                ^BOOL {
                    return !self->_waitingFind;
                },
                ^{
                    [self verifyFilter];
                });
        });
}
- (void)verifyFilter {
    CHECK(_grid.rowCount == 12 && _grid.filtered);
    [_grid select:{0, 2, 1, 2} reveal:YES];
    [self clearCells:nil];
    CHECK(_table->cell(1, 2).empty() && _table->cell(12, 2).empty() && _table->cell(2, 2) == "Алтай");
    [self closeFind:nil];
    [self undoChange:nil];
    CHECK(!self.dirty);
    [_grid select:Selection::cell(4, 7) reveal:YES];
    [self sortAscending:nil];
    until(
        ^BOOL {
            return !self.busy;
        },
        ^{
            CHECK(self->_table->cell(0, 7) == "Цена, ₽" && self->_table->cell(1, 7) == "16400");
            [self undoChange:nil];
            CHECK(!self.dirty);
            [self changeHeader:nil];
            CHECK(self.grid.rowCount == 97);
            [self changeHeader:nil];
            CHECK(self.grid.rowCount == 96);
            [self zoomIn:nil];
            [self zoomOut:nil];
            CHECK(fabs(self.grid.zoom - 1) < .01);
            self.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
            [self.window setContentSize:NSMakeSize(900, 520)];
            [self.grid select:Selection::cell(2, 1) reveal:YES];
            draw(self);
            Later(.15, ^{
                shot(self.window, @"03-compact");
                [self verifySave];
            });
        });
}
- (void)verifySave {
    [self editValue:@"Море; \"Шельф\"\r\nБерег" row:3 col:1];
    auto file = url(@"test-output.csv");
    [self write:file table:_table exportOnly:NO check:NO];
    until(
        ^BOOL {
            return !self.busy;
        },
        ^{
            CHECK(!self.dirty && !self.sample);
            Table back(load(file.fileSystemRepresentation));
            CHECK(back.cell(3, 1) == "Море; \"Шельф\"\r\nБерег");
            [self editValue:@"Петропавловск" row:4 col:2];
            [self focusGrid];
            menu(self, kVK_ANSI_S, @"s");
            until(
                ^BOOL {
                    return !self.busy;
                },
                ^{
                    CHECK(!self.dirty);
                    Table b(load(file.fileSystemRepresentation));
                    CHECK(b.cell(4, 2) == "Петропавловск");
                    [self reopenFile:nil];
                    Later(.55, ^{
                        CHECK(self.window.attachedSheet);
                        shot(self.window.attachedSheet, @"04-reader");
                        [self.window endSheet:self.window.attachedSheet returnCode:NSAlertSecondButtonReturn];
                        Later(.15, ^{
                            [self testSettings];
                        });
                    });
                });
        });
}
- (void)testSettings {
    [self outputSettings:nil];
    Later(.5, ^{
        CHECK(self.window.attachedSheet);
        shot(self.window.attachedSheet, @"05-writer");
        [self.window endSheet:self.window.attachedSheet returnCode:NSAlertSecondButtonReturn];
        Later(.15, ^{
            [self testConflict];
        });
    });
}
- (void)testConflict {
    auto path = self.fileURL;
    [self editValue:@"Моя версия" row:3 col:1];
    CHECK(self.dirty);
    NSString *external = @"id,city\n1,Томск\n";
    CHECK([external writeToURL:path atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    [self saveFile:nil];
    until(
        ^BOOL {
            return !self.busy && self.window.attachedSheet != nil;
        },
        ^{
            CHECK(self.dirty);
            CHECK(load(path.fileSystemRepresentation)->text == UTF(external));
            CHECK(self->_table->cell(3, 1) == "Моя версия");
            [self.window endSheet:self.window.attachedSheet returnCode:NSAlertSecondButtonReturn];
            Later(.25, ^{
                CHECK(self.dirty && !self.busy);
                [self requestClose:^(BOOL allowed) {
                    CHECK(!allowed && self.dirty && self.window.isVisible);
                    CHECK(load(path.fileSystemRepresentation)->text == UTF(external));
                    [self undoChange:nil];
                    CHECK(!self.dirty);
                    [self close];
                    [session startScreen:nil];
                    Later(.2, ^{
                        shot(session.welcome, @"06-welcome");
                        done();
                    });
                }];
                Later(.25, ^{
                    CHECK(self.window.attachedSheet != nil);
                    [self.window endSheet:self.window.attachedSheet returnCode:NSAlertSecondButtonReturn];
                });
            });
        });
}
- (void)verifyShape:(double)openMs {
    auto t = Clock::now();
    [_grid select:Selection::cell(_grid.rowCount - 1, _table->width() - 1) reveal:YES];
    draw(self);
    auto jumpMs = millis(t);
    auto vp = _grid.scroll.contentView.bounds;
    NSString *actual = _value.stringValue;
    auto h = _grid.rowCount;
    printf("%s %ux%u | open %.2fms | last %.2fms | y%.1f gap%.1f | len%lu | RSS %.2fMB\n",
           self.fileURL.lastPathComponent.UTF8String, h, _table->width(), openMs, jumpMs, NSMaxY(vp),
           h * 30. - NSMaxY(vp), (unsigned long)actual.length, rss() / 1e6);
    static constexpr unsigned shapes[][2] = {{1466053, 8}, {733030, 8},   {10000, 2000},
                                             {99, 2},      {5000000, 10}, {25000000, 2}};
    CHECK(h == shapes[sequence - 1][0] && _table->width() == shapes[sequence - 1][1]);
    CHECK(fabs(h * 30. - NSMaxY(vp)) < 1);
    if (sequence == 1)
        CHECK(_table->output.encoding == Encoding::Win1251);
    if (sequence == 2)
        CHECK(_table->output.encoding == Encoding::UTF16LE);
    if (sequence == 3)
        CHECK([actual isEqual:@"cell"]);
    if (sequence == 4)
        CHECK([actual isEqual:@"value"]);
    shot(self.window, [NSString stringWithFormat:@"shape-%d", sequence]);
    go(self, kVK_UpArrow);
    CHECK(_grid.selection.row == h - 2);
    [self close];
    Later(.12, ^{
        openShape();
    });
}
- (void)verifyScroll {
    CHECK(_grid.rowCount == 1123421 && _table->width() == 8);
    auto clip = _grid.scroll.contentView;
    double initialY = 30.0 * 570000;
    [clip scrollToPoint:NSMakePoint(0, initialY)];
    draw(self);
    std::vector<double> times;
    for (int i = 1; i <= 240; ++i) {
        @autoreleasepool {
            auto t = Clock::now();
            CGFloat y = initialY + i * 19.;
            [clip scrollToPoint:NSMakePoint(0, y)];
            [_grid.scroll reflectScrolledClipView:clip];
            draw(self);
            times.push_back(millis(t));
            CHECK(fabs(clip.bounds.origin.y - y) < 1);
        }
    }
    std::sort(times.begin(), times.end());
    printf("100 MB | 240 incremental scroll steps of 19 points starting at data row 570001 | p50 %.2fms | p95 "
           "%.2fms | maximum %.2fms\n",
           (times[119] + times[120]) * .5, times[227], times.back());
    single(self, 570154, 2);
    CHECK(_grid.selection.row == 570154 && _grid.selection.col == 2);
    CHECK([_address.stringValue isEqual:@"C570155"]);
    CHECK([_value.stringValue hasPrefix:@"SKU-"]);
    [self selectAll:nil];
    draw(self);
    CHECK(_grid.selection.count() == 1123421 * 8ull);
    go(self, kVK_End);
    CHECK([_value.stringValue containsString:@"NEEDLE-END"]);
    done();
}
- (void)verifyLarge:(double)openMs {
    CHECK(_grid.header && _table->width() == 8 && _grid.rowCount > 300000);
    auto height = _grid.rowCount;
    auto last = height - 1;
    auto t = Clock::now();
    [_grid select:Selection::cell(last, 7) reveal:YES];
    draw(self);
    double jumpMs = millis(t);
    CHECK([_value.stringValue containsString:@"NEEDLE-END"]);
    NSRect vp = _grid.scroll.contentView.bounds;
    CHECK(NSMaxY(vp) >= height * 30.0 - 1);
    shot(self.window, [NSString stringWithFormat:@"end-%d", sequence]);
    std::vector<double> times;
    for (int i = 1; i <= 80; i++) {
        auto start = Clock::now();
        Id r = uint64_t(i * 37811u) % height;
        [_grid select:Selection::cell(r, 2) reveal:YES];
        draw(self);
        times.push_back(millis(start));
    }
    std::sort(times.begin(), times.end());
    [_grid select:Selection::cell(last, 7) reveal:YES];
    draw(self);
    t = Clock::now();
    [self editValue:@"Тест большого файла" row:last + 1 col:7];
    draw(self);
    double editMs = millis(t);
    CHECK(_table->cell(last + 1, 7) == "Тест большого файла" &&
          [_value.stringValue isEqualToString:@"Тест большого файла"]);
    [self undoChange:nil];
    CHECK(!self.dirty);
    go(self, kVK_Home);
    draw(self);
    CHECK(_grid.selection.row == 0 && _grid.selection.col == 0 && NSMinY(_grid.scroll.contentView.bounds) < 1);
    [self findText:nil];
    draw(self);
    auto start = Clock::now();
    writeText(_search, @"needle-end");
    until(
        ^BOOL {
            return !self->_waitingFind;
        },
        ^{
            draw(self);
            double findMs = millis(start);
            CHECK(self->_results && self->_results->cells.size() == 1 && self.grid.selection.row == last);
            CHECK(NSMaxY(self.grid.scroll.contentView.bounds) >= height * 30.0 - 1);
            shot(self.window, [NSString stringWithFormat:@"find-%d", sequence]);
            printf("UI %d %u MB %u rows | open %.2fms | jump %.2fms | edit %.2fms | 80 random jumps p50 %.2fms "
                   "p95 %.2fms | input+search+paint %.2fms | RSS %.2f MB\n",
                   sequence, unsigned(self->_table->source->fileBytes / 1000000), height, openMs, jumpMs, editMs,
                   (times[39] + times[40]) / 2, times[75], findMs, rss() / 1e6);
            fflush(stdout);
            [self closeFind:nil];
            [self close];
            Later(.1, ^{
                openNext();
            });
        });
}
@end
static void openRepeatedly() {
    checkRelease();
    if (sequence == 12) {
        done();
        return;
    }
    sequence++;
    opened = Clock::now();
    [session openURL:url(@"orders-100.csv") sample:NO];
}
static void openShape() {
    auto names = @[ @"cp1251.csv", @"utf-16.csv", @"wide.csv", @"single.csv", @"dense.csv", @"short.csv" ];
    if (size_t(sequence) == names.count) {
        done();
        return;
    }
    auto file = url(names[sequence++]);
    opened = Clock::now();
    [session openURL:file sample:NO];
}
static void openNext() {
    checkRelease();
    static int sizes[] = {30, 50, 100};
    static int series[] = {100, 30, 50, 100, 50, 100, 30, 100, 30, 50, 30, 100, 50, 100, 50, 30};
    BOOL repeated = [mode isEqualToString:@"series"];
    if (size_t(sequence) == (repeated ? std::size(series) : std::size(sizes))) {
        done();
        return;
    }
    int size = (repeated ? series : sizes)[sequence++];
    auto file = url([NSString stringWithFormat:@"orders-%d.csv", size]);
    opened = Clock::now();
    [session openURL:file sample:NO];
}
void RunIntegration(PKApp *app) {
    setbuf(stdout, nullptr);
    session = app;
    directory = NSProcessInfo.processInfo.environment[@"PK_FIXTURES"];
    mode = NSProcessInfo.processInfo.environment[@"PK_MODE"] ?: @"edit";
    CHECK(directory.length);
    if ([mode isEqual:@"studio-files"]) {
        filesRoot = url([@"flow-" stringByAppendingString:NSUUID.UUID.UUIDString]);
        CHECK([NSFileManager.defaultManager createDirectoryAtURL:fileInTest(@"batch")
                                     withIntermediateDirectories:YES
                                                      attributes:nil
                                                           error:nullptr]);
        auto put = [](NSString *name, View text) {
            writeAtomic(text, fileInTest(name).fileSystemRepresentation, Stamp{});
        };
        put(@"book.csv", priceData);
        put(@"prices.csv", incoming);
        put(@"batch/one.csv", priceData);
        put(@"batch/two.csv", "Цена,Артикул\n20,A\n60,C\n");
        put(@"batch/bad.csv", "Артикул,Сумма\nA,12\n");
        put(@"dict.csv", "Было,Стало\n100,200\n200,300\n");
        CHECK([NSFileManager.defaultManager linkItemAtURL:fileInTest(@"book.csv")
                                                    toURL:fileInTest(@"book-copy.csv")
                                                    error:nullptr]);
        [session openURL:fileInTest(@"book.csv") sample:NO];
        return;
    }
    if ([mode isEqual:@"association"]) {
        verifyCSVAssociation();
        return;
    }
    if ([mode isEqualToString:@"history"]) {
        auto prefs = NSUserDefaults.standardUserDefaults;
        NSString *key = @"ImportedRecentDocumentPaths";
        NSURL *link = [NSURL fileURLWithPath:@"/test-data/Таблица 01.csv" isDirectory:NO];
        [app clearHistory:nil];
        CHECK(!app.recentURLs.count);
        [prefs setObject:@[ link.path, link.path, @"relative.csv" ] forKey:key];
        [app menuNeedsUpdate:app.recent];
        if (NSDocumentController.sharedDocumentController.maximumRecentDocumentCount > 0) {
            CHECK(app.recentURLs.count == 1 && [app.recentURLs.firstObject isEqual:link]);
            CHECK([app.recent.itemArray.firstObject.representedObject isEqual:link]);
            [app startScreen:nil];
            CHECK(app.welcome.isVisible && app.documents.count == 0);
        }
        [app clearHistory:nil];
        CHECK(!app.recentURLs.count && ![prefs objectForKey:key]);
        [prefs setObject:@[ link.path ] forKey:key];
        [app rememberURL:link];
        CHECK(![prefs objectForKey:key]);
        done();
        return;
    }
    Later(80, ^{
        fail(__FILE__, __LINE__, "integration watchdog timeout");
    });
    if ([mode hasPrefix:@"bulk-"]) {
        opened = Clock::now();
        [session openURL:url([NSString stringWithFormat:@"orders-%@.csv", [mode substringFromIndex:5]]) sample:NO];
        return;
    }
    if ([mode hasPrefix:@"studio-log"] || [mode isEqual:@"quick-nav"]) {
        [app openLog:nil];
        return;
    }
    if ([mode isEqualToString:@"studio-cancel"] || [mode isEqual:@"quick-count"]) {
        [session openURL:url(@"orders-100.csv") sample:NO];
        return;
    }
    if ([mode hasPrefix:@"quick"] || [mode hasPrefix:@"studio"]) {
        [session openURL:url(@"Telemetry.csv") sample:NO];
        return;
    }
    if ([mode isEqualToString:@"roundtrip"] || [mode isEqualToString:@"scroll"] || [mode isEqual:@"pinch"]) {
        sequence = 1;
        opened = Clock::now();
        [session openURL:url(@"orders-100.csv") sample:NO];
        return;
    }
    if ([mode isEqualToString:@"repeat"])
        openRepeatedly();
    else if (([mode isEqualToString:@"large"] || [mode isEqualToString:@"series"]))
        openNext();
    else if ([mode isEqualToString:@"matrix"])
        openShape();
    else
        [app openDemo:nil];
}
void EditorReady(PKEditor *editor) {
    oldSource = editor.table->source;
    oldController = editor;
    oldWindow = editor.window;
    draw(editor);
    double openMs = millis(opened);
    if ([mode isEqualToString:@"panels"] || [mode isEqualToString:@"edit"]) {
        [editor.window makeKeyAndOrderFront:nil];
    }
    Later(([mode isEqualToString:@"panels"] || [mode isEqualToString:@"edit"]) ? .3 : .15, ^{
        if ([mode isEqualToString:@"repeat"]) {
            printf("repeat %d %.2fms %.2f MB\n", sequence, openMs, rss() / 1e6);
            [editor close];
            Later(.1, ^{
                openRepeatedly();
            });
        } else if (([mode isEqualToString:@"large"] || [mode isEqualToString:@"series"]))
            [editor verifyLarge:openMs];
        else if ([mode isEqualToString:@"roundtrip"])
            [editor verifyRoundTrip:openMs];
        else if ([mode isEqual:@"preferences"])
            [editor verifyPreferences];
        else if ([mode isEqual:@"pinch"])
            [editor verifyPinch];
        else if ([mode isEqual:@"english"])
            [editor verifyEnglish];
        else if ([mode hasPrefix:@"store-"])
            [editor verifyStoreScreens];
        else if ([mode isEqualToString:@"scroll"])
            [editor verifyScroll];
        else if ([mode isEqualToString:@"matrix"])
            [editor verifyShape:openMs];
        else if ([mode isEqualToString:@"panels"])
            [editor verifyPanels];
        else if ([mode hasPrefix:@"bulk-"])
            [editor verifyBulk:openMs];
        else if ([mode isEqualToString:@"studio-files"])
            [editor verifyFiles];
        else if ([mode isEqualToString:@"studio-options"])
            [editor verifyStudioOptions];
        else if ([mode hasPrefix:@"studio-log"])
            [editor verifyLog];
        else if ([mode isEqualToString:@"studio-variants"])
            [editor verifyVariants];
        else if ([mode hasPrefix:@"studio"])
            [editor verifyStudio];
        else if ([mode isEqualToString:@"quick-nav"])
            [editor verifyFilteredNavigation];
        else if ([mode isEqualToString:@"quick-count"])
            [editor verifyCount];
        else if ([mode isEqualToString:@"quick-keys"])
            [editor verifyQuickKeys];
        else if ([mode isEqualToString:@"quick-find"])
            [editor verifyTypingDuringFind];
        else if ([mode isEqualToString:@"quick"])
            [editor verifyQuick];
        else if ([mode isEqualToString:@"values"])
            [editor verifyValues];
        else if ([mode isEqualToString:@"edit"])
            [editor verifyEditing];
    });
}

static void script(WKWebView *web, NSString *source, void (^then)(id value)) {
    [web evaluateJavaScript:source
          completionHandler:^(id result, NSError *error) {
              if (error) {
                  fprintf(stderr, "JS error: %s (%s)\n", error.description.UTF8String, source.UTF8String);
                  exit(2);
              }
              then(result);
          }];
}
static void waitWeb(WKWebView *web, NSString *condition, void (^then)(void), int limit = 360) {
    script(web, [NSString stringWithFormat:@"Boolean(%@)", condition], ^(id ok) {
        if ([ok boolValue]) {
            then();
            return;
        }
        if (!limit) {
            script(web, @"document.body.innerText.slice(0,480)", ^(id v) {
                fprintf(stderr, "Timeout: %s\n%s\n", condition.UTF8String, [v UTF8String]);
                exit(2);
            });
            return;
        }
        Later(.03, ^{
            waitWeb(web, condition, then, limit - 1);
        });
    });
}
static void webShot(WKWebView *web, NSString *name, void (^then)(void)) {
    if (!getenv("PK_CAPTURE")) {
        then();
        return;
    }
    [web takeSnapshotWithConfiguration:nil
                     completionHandler:^(NSImage *image, NSError *error) {
                         CHECK(image && !error);
                         NSBitmapImageRep *bitmap = [NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
                         NSData *bytes = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                         CHECK([bytes writeToURL:url([name stringByAppendingPathExtension:@"png"])
                                      atomically:YES]);
                         then();
                     }];
}
static void scenarios(WKWebView *web, NSArray<NSArray<NSString *> *> *items, void (^end)(void), NSUInteger i = 0) {
    if (i == items.count) {
        end();
        return;
    }
    auto item = items[i];
    auto then = ^{
        scenarios(web, items, end, i + 1);
    };
    if ([item.firstObject isEqual:@"wait"]) {
        waitWeb(web, item[1], then);
        return;
    }
    if ([item.firstObject isEqual:@"capture"]) {
        webShot(web, item[1], then);
        return;
    }
    script(web, [NSString stringWithFormat:@"(()=>{%@})()", item[1]], ^(id value) {
        if ([item.firstObject isEqual:@"check"]) {
            if (![value boolValue]) {
                fprintf(stderr, "Failed JS check: %s\n", item[1].UTF8String);
                script(web, @"document.body.innerText.slice(0,480)", ^(id v) {
                    fprintf(stderr, "%s\n", [v UTF8String]);
                    exit(2);
                });
                return;
            }
            ++assertions;
        }
        then();
    });
}
#include "PreferencesQA.inc"

@implementation PKEditor (StudioQA)
- (void)verifyFiles {
    [self.window makeKeyAndOrderFront:nil];
    [self.grid select:Selection::cell(0, 1) reveal:YES];
    CHECK(_header && self.grid.rowCount == 5);
    NSData *source = contents(@"book.csv"), *other = contents(@"prices.csv");
    auto original = self.table;
    [self openStudio:nil];
    NSArray *names = @[
        @"book.csv", @"prices.csv", @"book-copy.csv", @"result.csv", @"audit.csv", @"extra.csv", @"recipe.csv",
        @"merged.csv", @"dictionary.csv"
    ];
    __block NSUInteger writes = 0, refs = 0;
    _studio.testSelection = ^NSArray<NSURL *> *(NSString *cmd) {
        if ([cmd isEqual:@"reference"])
            return @[ fileInTest(++refs == 2 ? @"dict.csv" : @"prices.csv") ];
        if ([cmd isEqual:@"loadRecipe"] || [cmd isEqual:@"saveRecipe"])
            return @[ fileInTest(@"steps.json") ];
        if ([cmd isEqual:@"batch"])
            return @[ fileInTest(@"batch") ];
        if ([cmd isEqual:@"writeBatch"] || [cmd isEqual:@"writeParts"])
            return @[ filesRoot ];
        if ([cmd isEqual:@"merge"])
            return @[ fileInTest(@"prices.csv"), fileInTest(@"batch/two.csv") ];
        CHECK([cmd isEqual:@"export"] && writes < names.count);
        return @[ fileInTest(names[writes++]) ];
    };
    auto web = _studio.web;
    until(
        ^BOOL {
            return !web.loading && web.URL;
        },
        ^{
            waitWeb(web, @"document.body.dataset.ready==='1'", ^{
                auto js = [NSString stringWithContentsOfFile:@"Tests/Files.js"
                                                    encoding:NSUTF8StringEncoding
                                                       error:nullptr];
                CHECK(js);
                [web callAsyncJavaScript:js
                    arguments:@{}
                    inFrame:nil
                    inContentWorld:WKContentWorld.pageWorld
                    completionHandler:^(id value, NSError *error) {
                        if (error) {
                            fprintf(stderr, "File workflow: %s\n", error.description.UTF8String);
                            exit(2);
                        }
                        CHECK([value[@"checks"] intValue] >= 25 && writes == names.count && refs == 3);
                        CHECK([source isEqual:contents(@"book.csv")] &&
                              [source isEqual:contents(@"batch/one.csv")] &&
                              [other isEqual:contents(@"prices.csv")]);
                        CHECK(!self.dirty && self.table == original);
                        auto read = [](NSString *name) {
                            return Table(load(fileInTest(name).fileSystemRepresentation, {}, {}));
                        };
                        auto output = read(@"result.csv");
                        CHECK(output.height() == 6 && output.cell(1, 1) == "125" &&
                              output.cell(5, 3) == "две\nстроки");
                        CHECK(output.cell(2, 1) == "200" && output.cell(3, 1) == "200" &&
                              output.cell(1, 3) == "1,2");
                        CHECK(read(@"audit.csv").height() == 9 && read(@"extra.csv").cell(1, 1) == "F");
                        auto edited = read(@"recipe.csv");
                        CHECK(edited.cell(1, 1) == "150" && edited.source->format.bom &&
                              edited.source->format.separator == ';');
                        auto file = [NSString stringWithContentsOfURL:fileInTest(@"steps.json")
                                                             encoding:NSUTF8StringEncoding
                                                                error:nullptr];
                        CHECK(![file containsString:filesRoot.path] && ![file containsString:@"prices.csv"]);
                        NSString *folder = value[@"folder"];
                        auto namesAt = [](NSString *path) {
                            return [NSFileManager.defaultManager contentsOfDirectoryAtPath:path error:nullptr];
                        };
                        CHECK(namesAt(folder).count == 3 &&
                              [namesAt(folder) containsObject:@"Отчёт bloodCSV.csv"]);
                        Table batch(
                            load([[folder stringByAppendingPathComponent:@"two.csv"] fileSystemRepresentation], {},
                                 {}));
                        CHECK(batch.cell(1, 0) == "150" && batch.cell(2, 0) == "72" && batch.cell(1, 1) == "A");
                        CHECK(![value[@"chunks"] isEqual:value[@"groups"]]);
                        for (NSString *dir in @[ value[@"chunks"], value[@"groups"] ]) {
                            auto files = namesAt(dir);
                            CHECK(files.count == 3);
                            Id sum = 0;
                            for (NSString *part in files) {
                                Table tab(load(
                                    [[dir stringByAppendingPathComponent:part] fileSystemRepresentation], {}, {}));
                                CHECK(tab.cell(0, 0) == "Артикул" && tab.height() >= 2 && tab.height() <= 3);
                                sum += tab.height() - 1;
                            }
                            CHECK(sum == 5);
                        }
                        auto merged = read(@"merged.csv");
                        CHECK(merged.height() == 13 && merged.width() == 5 && merged.cell(6, 1) == "125" &&
                              merged.cell(12, 0) == "C");
                        auto dictionary = read(@"dictionary.csv");
                        CHECK(dictionary.cell(1, 1) == "200" && dictionary.cell(2, 1) == "300");
                        webShot(web, @"studio-compare", ^{
                            scenarios(
                                web,
                                @[
                                    @[ @"run", @"document.querySelector('[data-act=apply]').click()" ],
                                    @[
                                        @"check",
                                        @"return !document.querySelector('#veil').hidden&&latest.repeated===1&&latest.emptyInputs===1"
                                    ],
                                    @[ @"run", @"document.querySelector('[data-act=yes]').click()" ]
                                ],
                                ^{
                                    until(
                                        ^BOOL {
                                            return !self->_studio && !self.window.attachedSheet;
                                        },
                                        ^{
                                            CHECK(self.dirty && self.table->cell(3, 1) == "290" &&
                                                  self.table->cell(2, 1) == "200");
                                            [self undoChange:nil];
                                            CHECK(!self.dirty && self.table == original);
                                            done();
                                        });
                                });
                        });
                    }];
            });
        });
}
- (void)verifyVariants {
    [self.window makeKeyAndOrderFront:nil];
    [self.grid select:Selection::cell(4, 3) reveal:YES];
    [self inspectColumn:nil];
    until(
        ^BOOL {
            return self.window.attachedSheet != nil && !self.busy;
        },
        ^{
            auto root = self.window.attachedSheet.contentView;
            auto list = (NSTableView *)findView(root, NSTableView.class);
            CHECK(list.allowsMultipleSelection && list.numberOfRows == 800);
            [list selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 2)]
                byExtendingSelection:NO];
            NSButton *replace = nil;
            for (NSView *v in root.subviews)
                if ([v isKindOfClass:NSButton.class] && [[(NSButton *)v title] hasPrefix:@"Заменить"])
                    replace = (NSButton *)v;
            CHECK(replace && replace.enabled && list.numberOfSelectedRows == 2);
            shot(self.window.attachedSheet, @"values-multiple");
            [replace performClick:nil];
            until(
                ^BOOL {
                    return self->_studio && !self->_studio.web.loading && self->_studio.web.URL;
                },
                ^{
                    scenarios(
                        self->_studio.web,
                        @[
                            @[ @"wait", @"document.body.dataset.ready==='1'&&latest?.type==='plan'&&!task" ],
                            @[
                                @"check",
                                @"return rule.params.common&&rule.mapping.length===2&&latest.changed===73"
                            ],
                            @[
                                @"run",
                                @"const target=document.querySelector('[data-key=\"param:target\"]');target.value='999';target.dispatchEvent(new Event('input',{bubbles:true}));"
                            ],
                            @[ @"wait", @"latest?.changed===146&&!task" ], @[ @"capture", @"studio-common" ],
                            @[ @"run", @"document.querySelector('[data-act=apply]').click()" ]
                        ],
                        ^{
                            until(
                                ^BOOL {
                                    return !self->_studio && !self.window.attachedSheet;
                                },
                                ^{
                                    CHECK(self.table->cell(1, 3) == "999" && self.table->cell(2, 3) == "999");
                                    [self undoChange:nil];
                                    CHECK(!self.dirty);
                                    done();
                                });
                        });
                });
        });
}
- (void)verifyBulk:(double)openMs {
    [self.window makeKeyAndOrderFront:nil];
    [self.grid select:Selection::cell(0, 4) reveal:YES];
    auto original = self.table;
    auto size = [mode substringFromIndex:5];
    auto start = Clock::now();
    [_bulk performClick:nil];
    auto web = _studio.web;
    until(
        ^BOOL {
            return !web.loading && web.URL != nil;
        },
        ^{
            waitWeb(web, @"document.body.dataset.ready==='1'", ^{
                double panelMs = millis(start);
                script(
                    web,
                    @"(()=>{const "
                    @"early=window.partialPreview;window.partialPreview=info=>{early(info);window.firstSample="
                    @"performance.now()-window.beginPreview};rule.params.fixed=true;rule.params.value='12.5';"
                    @"renderControls();window.beginPreview=performance.now();preview().then(()=>window.totalTime="
                    @"performance.now()-window.beginPreview);return true;})()",
                    ^(id) {
                        waitWeb(web, @"window.totalTime>0&&!task", ^{
                            script(
                                web,
                                @"[firstSample,totalTime,latest.changed,latest.issues,latest.page.rows[0].edits[0]"
                                @"[2]]",
                                ^(NSArray *scores) {
                                    CHECK([scores[0] doubleValue] > 0 &&
                                          [scores[1] doubleValue] >= [scores[0] doubleValue]);
                                    CHECK([scores[2] intValue] == int(original->height() - 1) &&
                                          ![scores[3] intValue]);
                                    CHECK([scores[4] isEqual:@"113,77"]);
                                    webShot(web, [@"bulk-" stringByAppendingString:size], ^{
                                        auto applyStart = Clock::now();
                                        script(web, @"document.querySelector('[data-act=apply]').click()", ^(id) {
                                            until(
                                                ^BOOL {
                                                    return !self->_studio && !self.window.attachedSheet;
                                                },
                                                ^{
                                                    draw(self);
                                                    double applyMs = millis(applyStart);
                                                    auto edited = self.table;
                                                    CHECK(self.dirty && edited->cell(1, 4) == "113,77" &&
                                                          edited->cell(edited->height() - 1, 4) == "168,74");
                                                    auto undoStart = Clock::now();
                                                    [self undoChange:nil];
                                                    draw(self);
                                                    double undoMs = millis(undoStart);
                                                    CHECK(self.table == original && !self.dirty);
                                                    [self redoChange:nil];
                                                    draw(self);
                                                    CHECK(self.table == edited);
                                                    auto run = NSProcessInfo.processInfo.environment[@"PK_BULK_ID"]
                                                                   ?: NSUUID.UUID.UUIDString;
                                                    CHECK([[NSUUID alloc] initWithUUIDString:run] != nil);
                                                    auto output = url(
                                                        [NSString stringWithFormat:@"price-%@-%@.csv", size, run]);
                                                    auto saveStart = Clock::now();
                                                    [self write:output table:self.table exportOnly:YES check:NO];
                                                    until(
                                                        ^BOOL {
                                                            return !self.busy;
                                                        },
                                                        ^{
                                                            double saveMs = millis(saveStart);
                                                            CHECK(self.dirty && [NSFileManager.defaultManager
                                                                                    fileExistsAtPath:output.path]);
                                                            printf(
                                                                "BULK %s MB | rows %u | open %.2f ms | panel %.2f "
                                                                "ms | first %.2f ms | total %.2f ms | apply %.2f "
                                                                "ms | undo %.2f ms | save %.2f ms | RSS %.2f MB\n",
                                                                size.UTF8String, original->height() - 1, openMs,
                                                                panelMs, [scores[0] doubleValue],
                                                                [scores[1] doubleValue], applyMs, undoMs, saveMs,
                                                                rss() / 1e6);
                                                            [self undoChange:nil];
                                                            CHECK(!self.dirty);
                                                            done();
                                                        });
                                                });
                                        });
                                    });
                                });
                        });
                    });
            });
        });
}
- (void)verifyToolbar {
    auto chart = [[NSApp.mainMenu itemWithTitle:@"Данные"].submenu itemWithTitle:@"Графики…"];
    CHECK(chart && chart.action == @selector(openCharts:) && [self validateMenuItem:chart]);
    CHECK([chart.keyEquivalent isEqual:@"g"] &&
          chart.keyEquivalentModifierMask == (NSEventModifierFlagOption | NSEventModifierFlagCommand));
    for (NSView *view in _toolbar.subviews)
        if ([view isKindOfClass:NSButton.class])
            CHECK(((NSButton *)view).action != @selector(openCharts:));
    for (auto part : {GridArea::Cells, GridArea::Rows, GridArea::Columns, GridArea::Corner}) {
        NSMenu *context = [self menuForArea:part];
        CHECK([context indexOfItemWithTarget:self andAction:@selector(openCharts:)] == -1);
        if (part != GridArea::Corner)
            CHECK([context indexOfItemWithTarget:self andAction:@selector(openStudio:)] >= 0);
    }
    NSSize initial = self.window.contentView.frame.size;
    for (int w : {890, 1019, 1020, 1124, 1125, 1204, 1205, 1310}) {
        [self arrange:NSMakeSize(w, initial.height)];
        CHECK([_bulk.title isEqual:@"Массовая правка"] && [_quickTool.title isEqual:@"Фильтр"]);
        CHECK(NSWidth(_search.frame) >= 199 && NSMaxX(_format.frame) + 8 <= NSMinX(_search.frame));
        CHECK(NSMaxX(_frequencies.frame) + 4 == NSMinX(_format.frame));
    }
    [self arrange:initial];
}
- (void)verifyStudioTools:(WKWebView *)web {
    scenarios(
        web,
        @[
            @[ @"wait", @"document.body.dataset.ready==='1'&&latest?.type==='charts'&&plotting?.w>200&&!task" ],
            @[ @"check", @"return $('#tabs [aria-selected=true]').dataset.act==='tab:chart';" ],
            @[
                @"check",
                @"return latest.graphs[0].valid===57879&&latest.graphs[0].time&&latest.graphs[0].points.length<=7500&&plotting.project!==undefined"
            ],
            @[ @"capture", @"studio-chart" ],
            @[
                @"run",
                @"let c=document.querySelector('canvas'),b=c.getBoundingClientRect();for(let [n,f] of [['pointerdown',.3],['pointermove',.55],['pointerup',.55]]){let e=new PointerEvent(n,{pointerId:1,clientX:b.left+b.width*f,clientY:b.top+b.height*.48});if(n==='pointerdown'){plotting.drag={...position(plotting,e),x1:b.width*f,y1:b.height*.48}}else c.dispatchEvent(e)}"
            ],
            @[ @"wait", @"plotting.selection?.length===2" ],
            @[ @"capture", @"studio-range" ],
            @[ @"run", @"document.querySelector('[data-act=\"op:map\"]').click()" ],
            @[ @"wait", @"latest?.type==='map'&&mapData?.land?.length>500&&plotting?.w>200" ],
            @[ @"check", @"return latest.graphs[0].valid===57879&&rule.columns[0]===10&&rule.keys[0]===11" ],
            @[ @"capture", @"studio-map" ],
            @[ @"run", @"document.querySelector('#assistant').click()" ],
            @[ @"capture", @"studio-assistant" ],
            @[
                @"check",
                @"const a=parseCommand('Подними Voltage на 10%, где Speed > 12 и Power < 30');return a.fields[0]===3&&a.params.value==='10'&&a.conditions[0].col===1&&a.conditions[1].col===5;"
            ],
            @[
                @"run",
                @"document.querySelector('[data-act=\"sample:0\"]').click();document.querySelector('[data-act=parse]').click()"
            ],
            @[ @"wait", @"latest?.type==='plan'&&!task" ],
            @[ @"check", @"return rule.columns[0]===3&&rule.op==='percent'&&rule.conditions.length===1" ],
            @[ @"run", @"document.querySelector('[data-act=toRecipe]').click()" ],
            @[ @"check", @"return tab==='recipe'&&steps.length===1;" ],
            @[ @"run", @"document.querySelector('#actions .primary').click()" ],
            @[ @"wait", @"latest?.type==='recipe'&&!task" ],
            @[ @"check", @"return latest.changed===57879&&latest.issues===0;" ],
            @[ @"capture", @"studio-recipe" ],
            @[ @"run", @"switchOp('spikes');rule.params.value='1';update(true);" ],
            @[ @"wait", @"latest?.type==='plan'&&!task" ],
            @[ @"check", @"return latest.issues>0&&latest.counts.error>0;" ],
            @[ @"run", @"switchOp('dict');document.querySelector('[data-act=values]').click()" ],
            @[
                @"wait",
                @"!task&&!document.querySelector('#veil').hidden&&document.querySelectorAll('[data-choice]').length>1"
            ],
            @[
                @"run",
                @"document.querySelector('[data-choice=\"0\"]').click();document.querySelector('[data-act=done]').click()"
            ],
            @[ @"check", @"return rule.mapping[0][0]==='226.00';" ],
            @[ @"run", @"rule.mapping[0][1]='226';update(true);" ],
            @[ @"wait", @"latest?.type==='plan'&&latest.changed===73&&!task" ],
            @[ @"capture", @"studio-dict" ],
            @[ @"run", @"switchOp('splitFiles');document.querySelector('#actions .primary').click()" ],
            @[ @"wait", @"latest?.type==='split'&&!task" ],
            @[ @"check", @"return latest.rows.length===6&&latest.rows[5].matched===7879;" ],
            @[ @"run", @"$('[data-act=\"tab:chart\"]').click()" ],
            @[ @"wait", @"latest?.type==='map'&&!task" ],
            @[ @"run", @"$('[data-act=\"op:chart\"]').click()" ],
            @[ @"wait", @"latest?.type==='charts'&&plotting?.w>200" ],
            @[
                @"run",
                @"const q=plotting; q.selection=[q.x0,q.x0+(q.x1-q.x0)/2]; updatePlotFoot(q);document.querySelector('[data-act=range]').click()"
            ]
        ],
        ^{
            until(
                ^BOOL {
                    return !self->_studio && !self.window.attachedSheet;
                },
                ^{
                    CHECK(!self.dirty && self.grid.filtered && self.grid.rowCount == 28940);
                    [self clearFilters:nil];
                    CHECK(!self.grid.filtered && self.grid.rowCount == 57879);
                    done();
                });
        });
}
- (void)verifyStudioOptions {
    [self.window makeKeyAndOrderFront:nil];
    self.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [_grid select:Selection::cell(4, 3) reveal:YES];
    auto original = self.table;
    [self filterAtRow:5 column:3];
    until(
        ^BOOL {
            return !self.busy;
        },
        ^{
            CHECK(self.grid.rowCount == 73 && [self.grid physical:self.grid.selection.row] == 5);
            [self->_bulk performClick:nil];
            auto web = self->_studio.web;
            until(
                ^BOOL {
                    return !web.loading && web.URL != nil;
                },
                ^{
                    scenarios(
                        web,
                        @[
                            @[ @"wait", @"document.body.dataset.ready==='1'&&!task" ],
                            @[
                                @"check",
                                @"return scope==='visible'&&doc.filtered&&doc.visible===73&&rule.op==='percent'"
                            ],
                            @[ @"run", @"switchOp('formula',true);" ],
                            @[
                                @"check",
                                @"return adding&&document.querySelector('[data-key=\"param:newColumn\"]').checked"
                            ],
                            @[ @"run", @"document.querySelector('[data-key=\"param:newColumn\"]').click();" ],
                            @[
                                @"check",
                                @"return !adding&&!rule.params.new&&!document.querySelector('[data-key=\"param:newColumn\"]').checked"
                            ],
                            @[
                                @"run",
                                @"switchOp('percent',true);rule.columns=[3,4];switchOp('round',true);switchOp('percent',true);document.querySelector('[data-key=\"param:newColumn\"]').click();"
                            ],
                            @[
                                @"check",
                                @"return rule.columns.join(',')==='3,4'&&document.querySelector('[data-key=\"param:newColumn\"]').checked"
                            ],
                            @[ @"wait", @"latest?.added.length===2&&!task" ],
                            @[
                                @"check",
                                @"return latest.changed===73&&currentPage.rows[0].edits.length===2&&currentPage.rows[0].edits[0][1]==='230.64'"
                            ],
                            @[
                                @"run",
                                @"document.querySelector('[data-act=\"removeCol:columns:4\"]').click();document.querySelector('[data-act=\"scope:selection\"]').click();const field=document.querySelector('[data-key=\"param:new\"]');field.value='Новые показания';field.dispatchEvent(new Event('input',{bubbles:true}));"
                            ],
                            @[ @"wait", @"latest?.added?.[0]==='Новые показания'&&!task" ],
                            @[
                                @"check",
                                @"return latest.changed===1&&currentPage.rows[0].row===5&&currentPage.rows[0].edits[0][2]==='253.7'"
                            ],
                            @[ @"capture", @"studio-added" ],
                            @[ @"run", @"document.querySelector('[data-act=apply]').click()" ]
                        ],
                        ^{
                            until(
                                ^BOOL {
                                    return !self->_studio && !self.window.attachedSheet && !self.busy;
                                },
                                ^{
                                    CHECK(self.dirty && self.table->width() == 64 &&
                                          self.table->cell(0, 63) == "Новые показания");
                                    CHECK(self.table->cell(5, 3) == "230.64" &&
                                          self.table->cell(5, 63) == "253.7");
                                    CHECK(self.grid.filtered && self.grid.rowCount == 73 &&
                                          self->_columnFilters.contains(3));
                                    CHECK(self.grid.selection.col == 63 &&
                                          [self.grid physical:self.grid.selection.row] == 5);
                                    CHECK(self.table->cell(4, 63).empty() &&
                                          self.table->cell([self.grid physical:1], 63).empty());
                                    shot(self.window, @"added-and-filtered");
                                    [self undoChange:nil];
                                    until(
                                        ^BOOL {
                                            return !self.busy;
                                        },
                                        ^{
                                            CHECK(!self.dirty && self.table == original &&
                                                  self.grid.rowCount == 73 && self.grid.selection.col == 3);
                                            [self redoChange:nil];
                                            until(
                                                ^BOOL {
                                                    return !self.busy;
                                                },
                                                ^{
                                                    CHECK(self.dirty && self.grid.rowCount == 73 &&
                                                          self.grid.selection.col == 63);
                                                    [self undoChange:nil];
                                                    until(
                                                        ^BOOL {
                                                            return !self.busy;
                                                        },
                                                        ^{
                                                            [self clearFilters:nil];
                                                            CHECK(self.table == original &&
                                                                  self.grid.rowCount == 57879);
                                                            done();
                                                        });
                                                });
                                        });
                                });
                        });
                });
        });
}
- (void)verifyStudioCancellation:(WKWebView *)web {
    auto original = self.table;
    scenarios(
        web,
        @[
            @[ @"wait", @"document.body.dataset.ready==='1'&&!task" ],
            @[
                @"run",
                @"const partial=window.partialPreview;window.partialPreview=p=>{partial(p);window.sampleCount=p.matched;window.hasApply=!!document.querySelector('[data-act=apply]');document.querySelector('#stopPreview').click();window.partialPreview=partial;};switchOp('percent');rule.columns=[4];renderControls();preview().then(()=>window.ended=true);"
            ],
            @[ @"wait", @"window.ended&&!task" ],
            @[
                @"check",
                @"return sampleCount===2048&&!hasApply&&!latest&&!document.querySelector('#view').inert&&document.querySelector('#message').hidden;"
            ],
            @[ @"run", @"document.querySelector('[data-act=preview]').click()" ],
            @[ @"wait", @"latest?.changed===1123421&&!task" ],
            @[ @"run", @"document.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true}))" ]
        ],
        ^{
            until(
                ^BOOL {
                    return !self->_studio && !self.window.attachedSheet;
                },
                ^{
                    CHECK(self.table == original && !self.dirty && self->_undo.empty());
                    done();
                });
        });
}
- (void)verifyStudioDetail:(WKWebView *)web {
    scenarios(
        web,
        @[
            @[ @"wait", @"document.body.dataset.ready==='1'&&!task" ],
            @[
                @"run",
                @"switchOp('percent');scope='selection';rule.columns=[1,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22];renderControls();preview();"
            ],
            @[ @"wait", @"latest?.type==='plan'&&!task" ],
            @[ @"check", @"return currentPage.rows.some(r=>r.edits.length===4&&r.count>12)" ],
            @[ @"run", @"document.querySelector('.gridTable td>button.jump[data-act^=\"detail:\"]').click()" ],
            @[ @"wait", @"!!document.querySelector('#pop .inspected')&&!task" ],
            @[
                @"check",
                @"return document.querySelectorAll('#pop .inspected').length===12&&document.querySelector('#pop .inspected:nth-child(2) pre').textContent==='230.64'"
            ],
            @[ @"capture", @"studio-detail" ],
            @[ @"run", @"document.querySelector('[data-act=\"fields:1\"]').click()" ],
            @[ @"wait", @"!!document.querySelector('[data-act=\"fields:0\"]')&&!task" ],
            @[ @"check", @"return document.querySelectorAll('#pop .inspected').length<=9" ],
            @[ @"run", @"document.querySelector('[data-act=include]').click()" ],
            @[ @"check", @"return excluded.size===1&&document.querySelector('#veil').hidden" ],
            @[
                @"run",
                @"switchOp('set');scope='selection';rule.columns=Array.from({length:63},(_,i)=>i);rule.params.value='согласовано';renderControls();preview();"
            ],
            @[ @"wait", @"currentPage?.rows?.[0]?.count===63&&!task" ],
            @[ @"run", @"inspectEntry(0,5)" ],
            @[ @"wait", @"document.querySelectorAll('#pop .inspected').length===3&&!task" ],
            @[
                @"check",
                @"return document.querySelector('#pop .inspected:last-child h3').textContent.startsWith('BK')"
            ],
            @[
                @"run",
                @"dismissPop();rule.columns=[3];rule.params.value='!'+('ё'.repeat(17000))+'<img src=x>';update(true);preview();"
            ],
            @[ @"wait", @"latest?.changed===1&&!task" ],
            @[ @"run", @"inspectEntry(0)" ],
            @[ @"wait", @"!!document.querySelector('#pop [data-act=\"part:1\"]')&&!task" ],
            @[
                @"run",
                @"window.leading=document.querySelector('#pop .after').textContent;document.querySelector('[data-act=\"part:1\"]').click()"
            ],
            @[ @"wait", @"!!document.querySelector('#pop [data-act=\"part:0\"]')&&!task" ],
            @[
                @"check",
                @"return !document.querySelector('#pop img')&&window.leading+document.querySelector('#pop .after').textContent===rule.params.value"
            ]
        ],
        ^{
            CHECK(!self.dirty);
            done();
        });
}
- (void)verifyStudioLayout:(WKWebView *)web {
    [web.window setContentSize:NSMakeSize(850, 510)];
    scenarios(
        web,
        @[
            @[ @"wait", @"document.body.dataset.ready==='1'&&!task" ],
            @[ @"check", @"return innerWidth<=855&&innerHeight<=530;" ],
            @[ @"wait", @"latest?.type==='plan'&&!task" ],
            @[ @"capture", @"studio-small" ],
            @[
                @"run",
                @"window.overflow=[];for(const op of Object.keys(ops)){switchOp(op);clearTimeout(autoTimer);for(const id of ['#controls','#actions','header','footer','body']){const el=document.querySelector(id);if(el&&el.scrollWidth>el.clientWidth+3)overflow.push([op,id,el.scrollWidth-el.clientWidth]);}}switchOp('percent');"
            ],
            @[ @"wait", @"latest?.type==='plan'&&!task" ],
            @[ @"check", @"if(overflow.length)throw Error(JSON.stringify(overflow));return !overflow.length;" ]
        ],
        ^{
            done();
        });
}
- (void)verifyLog {
    [self.window makeKeyAndOrderFront:nil];
    self.window.appearance =
        [NSAppearance appearanceNamed:[mode hasSuffix:@"light"] ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    CHECK(_sample && _header && _grid.rowCount == 1200 && _table->cell(5, 3) == "230.64");
    CHECK(_grid.selection.row == 4 && _grid.selection.col == 3);
    auto original = self.table;
    shot(self.window, @"log");
    [_grid handleKey:key(self, kVK_ANSI_7, @"7")];
    CHECK(_grid.editing && [_value.stringValue isEqual:@"7"]);
    shot(self.window, @"log-edit");
    [_discardDraft performClick:nil];
    [self filterAtRow:5 column:3];
    until(
        ^BOOL {
            return !self.busy;
        },
        ^{
            CHECK(self.grid.rowCount == 3);
            shot(self.window, @"log-three");
            [self filterAtRow:5 column:3];
            CHECK(self.grid.rowCount == 1200);
            [self filterWith:pk::studio::quickCondition(3, "> 230")];
            until(
                ^BOOL {
                    return !self.busy;
                },
                ^{
                    CHECK(self.grid.rowCount == 315 && [self.grid physical:self.grid.selection.row] == 5);
                    shot(self.window, @"log-filter");
                    [self->_bulk performClick:nil];
                    auto web = self->_studio.web;
                    until(
                        ^BOOL {
                            return !web.loading && web.URL != nil;
                        },
                        ^{
                            scenarios(
                                web,
                                @[
                                    @[
                                        @"wait", @"document.body.dataset.ready==='1'&&latest?.type==='plan'&&!task"
                                    ],
                                    @[
                                        @"check",
                                        @"return scope==='visible'&&doc.visible===315&&rule.op==='percent'&&latest.changed===315;"
                                    ],
                                    @[
                                        @"run",
                                        @"document.querySelector('[data-key=\"param:newColumn\"]').click();const field=document.querySelector('[data-key=\"param:new\"]');field.value='После пересчёта';field.dispatchEvent(new Event('input',{bubbles:true}));"
                                    ],
                                    @[ @"wait", @"latest?.added?.[0]==='После пересчёта'&&!task" ],
                                    @[
                                        @"check",
                                        @"return latest.changed===315&&currentPage.rows.find(r=>r.row===5).edits[0][2]==='253.7';"
                                    ],
                                    @[ @"capture", @"log-preview" ],
                                    @[
                                        @"run",
                                        @"document.querySelector('#numberOptions').open=true;document.querySelector('[data-key=\"param:fixed\"]').click()"
                                    ],
                                    @[ @"wait", @"latest?.changed===315&&!task" ],
                                    @[
                                        @"check",
                                        @"return currentPage.rows.find(r=>r.row===5).edits[0][2]==='253.70'"
                                    ],
                                    @[ @"run", @"document.querySelector('[data-act=apply]').click()" ]
                                ],
                                ^{
                                    until(
                                        ^BOOL {
                                            return !self->_studio && !self.window.attachedSheet && !self.busy;
                                        },
                                        ^{
                                            CHECK(self.dirty && self.table->cell(5, 12) == "253.70" &&
                                                  self.table->cell(5, 3) == "230.64");
                                            CHECK(self.table->cell(0, 12) == "После пересчёта" &&
                                                  self.grid.rowCount == 315);
                                            [self undoChange:nil];
                                            until(
                                                ^BOOL {
                                                    return !self.busy;
                                                },
                                                ^{
                                                    [self clearFilters:nil];
                                                    CHECK(!self.dirty && self.table == original &&
                                                          self.grid.rowCount == 1200);
                                                    menu(self, kVK_ANSI_G, @"g",
                                                         NSEventModifierFlagCommand | NSEventModifierFlagOption);
                                                    auto graph = self->_studio.web;
                                                    until(
                                                        ^BOOL {
                                                            return !graph.loading && graph.URL != nil;
                                                        },
                                                        ^{
                                                            scenarios(
                                                                graph,
                                                                @[
                                                                    @[
                                                                        @"wait",
                                                                        @"latest?.type==='charts'&&plotting?.w>200&&!task"
                                                                    ],
                                                                    @[
                                                                        @"run", @"rule.columns=[1,2];update(true);"
                                                                    ],
                                                                    @[
                                                                        @"wait",
                                                                        @"latest?.graphs?.length===2&&plotting?.w>200&&!task"
                                                                    ],
                                                                    @[
                                                                        @"check",
                                                                        @"return latest.graphs[0].valid===1194&&latest.graphs[1].valid===400;"
                                                                    ],
                                                                    @[
                                                                        @"run",
                                                                        @"let c=document.querySelector('canvas'),b=c.getBoundingClientRect();for(let [n,f] of [['pointerdown',.27],['pointermove',.54],['pointerup',.54]]){let e=new PointerEvent(n,{pointerId:1,clientX:b.left+b.width*f,clientY:b.top+b.height*.48});if(n==='pointerdown'){plotting.drag={...position(plotting,e),x1:b.width*f,y1:b.height*.48}}else c.dispatchEvent(e)}"
                                                                    ],
                                                                    @[
                                                                        @"wait", @"plotting.selection?.length===2"
                                                                    ],
                                                                    @[ @"capture", @"log-chart" ],
                                                                    @[
                                                                        @"run",
                                                                        @"document.querySelector('[data-act=\"op:map\"]').click()"
                                                                    ],
                                                                    @[
                                                                        @"wait",
                                                                        @"latest?.type==='map'&&mapData?.land?.length>500&&plotting?.w>200"
                                                                    ],
                                                                    @[
                                                                        @"check",
                                                                        @"return latest.graphs[0].valid===1200&&rule.columns[0]===10&&rule.keys[0]===11"
                                                                    ],
                                                                    @[ @"capture", @"log-map" ],
                                                                    @[
                                                                        @"run",
                                                                        @"switchOp('validate');rule.params.style='time';rule.columns=[0];rule.params.value='5';update(true);"
                                                                    ],
                                                                    @[ @"wait", @"latest?.type==='plan'&&!task" ],
                                                                    @[ @"check", @"return latest.issues===2;" ],
                                                                    @[ @"capture", @"log-time" ],
                                                                    @[
                                                                        @"run",
                                                                        @"switchOp('spikes');rule.columns=[8];rule.params.value='20';update(true);"
                                                                    ],
                                                                    @[ @"wait", @"latest?.issues===1&&!task" ],
                                                                    @[
                                                                        @"check",
                                                                        @"return currentPage.rows[0].row===511;"
                                                                    ],
                                                                    @[
                                                                        @"run",
                                                                        @"const a=parseCommand('Увеличь D на 10%, где D > 230');if(a.params.value!=='10'||a.fields[0]!==3||a.conditions[0].col!==3)throw Error('Journal command');document.querySelector('#close').click();"
                                                                    ],
                                                                ],
                                                                ^{
                                                                    until(
                                                                        ^BOOL {
                                                                            return !self->_studio &&
                                                                                   !self.window.attachedSheet;
                                                                        },
                                                                        ^{
                                                                            CHECK(!self.dirty &&
                                                                                  self.table == original);
                                                                            done();
                                                                        });
                                                                });
                                                        });
                                                });
                                        });
                                });
                        });
                });
        });
}
- (void)verifyStudio {
    [self.window makeKeyAndOrderFront:nil];
    self.window.appearance =
        [NSAppearance appearanceNamed:[mode hasSuffix:@"light"] ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    [_grid select:Selection::cell(4, 3) reveal:YES];
    shot(self.window, @"toolbar");
    if ([mode isEqual:@"studio-layout"])
        [self verifyToolbar];
    if ([mode hasPrefix:@"studio-tools"])
        menu(self, kVK_ANSI_G, @"g", NSEventModifierFlagCommand | NSEventModifierFlagOption);
    else
        [_bulk performClick:nil];
    CHECK(_studio && self.window.attachedSheet);
    auto web = _studio.web;
    until(
        ^BOOL {
            return !web.loading && web.URL != nil;
        },
        ^{
            if ([mode hasPrefix:@"studio-tools"]) {
                [self verifyStudioTools:web];
                return;
            }
            if ([mode isEqual:@"studio-cancel"]) {
                [self verifyStudioCancellation:web];
                return;
            }
            if ([mode isEqual:@"studio-detail"]) {
                [self verifyStudioDetail:web];
                return;
            }
            if ([mode isEqual:@"studio-layout"]) {
                [self verifyStudioLayout:web];
                return;
            }
            scenarios(
                web,
                @[
                    @[ @"wait", @"document.body.dataset.ready==='1'" ],
                    @[ @"wait", @"latest?.type==='plan'&&!task" ],
                    @[
                        @"check",
                        @"return $$('#tabs button').map(b=>b.dataset.act).join(',')==='tab:edit,tab:files,tab:recipe';"
                    ],
                    @[ @"run", @"$('#assistant').click()" ],
                    @[
                        @"check",
                        @"return !$('#pop').textContent.includes('график')&&parseCommand($$('.cmdexample').at(-1).textContent).op==='fill';"
                    ],
                    @[ @"run", @"dismissPop()" ],
                    @[
                        @"check",
                        @"return rule.op==='percent'&&latest.changed===57879&&latest.issues===0&&currentPage.rows.length===60;"
                    ],
                    @[ @"capture", @"studio-edit" ],
                    @[ @"run", @"document.querySelector('[data-act=chooseOp]').click()" ],
                    @[ @"capture", @"studio-pick" ],
                    @[ @"run", @"dismissPop();document.querySelector('[data-act=addCondition]').click();" ],
                    @[
                        @"run",
                        @"document.querySelector('[data-act=\"comparison:0\"]').click();Array.from(document.querySelectorAll('#pop [data-choice]')).find(el=>el.textContent.includes('> Больше')).click();let v=document.querySelector('[data-key=\"condition:0:value\"]');v.value='230';v.dispatchEvent(new Event('input',{bubbles:true}));"
                    ],
                    @[ @"wait", @"latest?.matched===28729&&!task" ],
                    @[
                        @"check",
                        @"return currentPage.rows[0].row===5&&currentPage.rows[0].edits[0][2]==='253.7'&&document.activeElement?.dataset.key==='condition:0:value';"
                    ],
                    @[ @"run", @"document.querySelector('[data-exclude]').click()" ],
                    @[
                        @"check",
                        @"return excluded.size===1&&effectiveCounts().changed===28728&&Math.abs(latest.difference-effectiveCounts().difference-23.06)<1e-6&&document.querySelectorAll('.metrics b')[1].textContent===fmt(28728);"
                    ],
                    @[ @"capture", @"studio-filter" ],
                    @[ @"run", @"document.querySelector('[data-act=\"page:1\"]').click()" ],
                    @[ @"wait", @"currentPage.page===1&&!task" ],
                    @[ @"run", @"document.querySelector('[data-act=apply]').click()" ]
                ],
                ^{
                    until(
                        ^BOOL {
                            return !self->_studio && !self.window.attachedSheet;
                        },
                        ^{
                            CHECK(self.dirty && self.table->cell(5, 3) == "230.64" &&
                                  self.table->cell(402, 3) == "253.01");
                            [self undoChange:nil];
                            CHECK(!self.dirty && self.table->cell(402, 3) == "230.01");
                            done();
                        });
                });
        });
}
@end
