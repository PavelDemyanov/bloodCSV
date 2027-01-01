#import "App.h"
#import "Format.h"
#import <mach/mach.h>
#include <fstream>
#include <ctime>

using namespace pk;
using Clock = std::chrono::steady_clock;
static unsigned assertions = 0;
static PKApp *session;
static NSString *directory;
static NSString *mode;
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
        ok = [NSApp.mainMenu performKeyEquivalent:key(editor, keyCode, letter, flags)];
    } else {
        // A background app has no key window. Run the same menu action against this
        // document explicitly so the test cannot send keystrokes to a different app.
        for (NSMenuItem *top in NSApp.mainMenu.itemArray) {
            for (NSMenuItem *item in top.submenu.itemArray) {
                if ([item.keyEquivalent isEqual:letter] && item.keyEquivalentModifierMask == flags) {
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
@interface PKEditor (QA)
- (void)verifyEditing;
- (void)verifyValues;
- (void)verifyPanels;
- (void)verifyShape:(double)openMs;
- (void)verifyLarge:(double)openMs;
@end
@implementation PKEditor (QA)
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
                if ([mode isEqualToString:@"values"])
                    return;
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
    if ([mode isEqualToString:@"roundtrip"] || [mode isEqualToString:@"scroll"]) {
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
        else if ([mode isEqualToString:@"scroll"])
            [editor verifyScroll];
        else if ([mode isEqualToString:@"matrix"])
            [editor verifyShape:openMs];
        else if ([mode isEqualToString:@"panels"])
            [editor verifyPanels];
        else if ([mode isEqualToString:@"values"])
            [editor verifyValues];
        else if ([mode isEqualToString:@"edit"])
            [editor verifyEditing];
    });
}
