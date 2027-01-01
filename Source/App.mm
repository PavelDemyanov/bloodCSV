#import "App.h"

// References imported during a bundle-ID change. Never open or inspect a file just to list it.
static NSString *const importedRecents = @"ImportedRecentDocumentPaths";

@interface PKRecent : PKTool
@property (nonatomic, copy) NSURL *representedObject;
@property (nonatomic, copy) NSString *location;
@end
@implementation PKRecent
- (void)drawRect:(NSRect)dirty {
    NSRect b = self.bounds;
    if (self.highlighted ||
        NSPointInRect([self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil], b)) {
        FillRound(b, 8, [Accent() colorWithAlphaComponent:self.highlighted ? .17 : .09]);
    }
    FillRound(NSMakeRect(10, 8, 30, 30), 7, Tone(0xe4efff, 0x263e59));
    DrawSymbol(@"tablecells", NSMakeRect(10, 8, 30, 30), Accent(), 16);
    DrawText(self.title, NSMakeRect(51, 4, NSWidth(b) - 64, 21), Font(13, NSFontWeightMedium), Ink());
    DrawText(_location, NSMakeRect(51, 23, NSWidth(b) - 64, 17), Font(11.5), Quiet());
}
@end
@interface PKWelcome : PKPane
@property (nonatomic) BOOL hasRecent;
@end
@implementation PKWelcome
- (BOOL)mouseDownCanMoveWindow {
    return YES;
}
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    NSRect b = self.bounds;
    CGFloat w = _hasRecent ? 353 : NSWidth(b);
    NSRect panel = NSMakeRect(0, 0, w, NSHeight(b));
    auto gradient = [[NSGradient alloc] initWithStartingColor:Tone(0xe9f3ff, 0x1c2a3c)
                                                  endingColor:Tone(0xfafcff, 0x22262e)];
    [gradient drawInRect:panel angle:90];
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(panel);
    CGFloat middle = round(w / 2);
    NSBezierPath *path = [NSBezierPath bezierPath];
    for (int col = -9; col <= 9; col++) {
        CGFloat x = middle + col * 38 + 19;
        [path moveToPoint:NSMakePoint(x, 0)];
        [path lineToPoint:NSMakePoint(x, 204)];
    }
    for (int row = 0; row < 6; row++) {
        [path moveToPoint:NSMakePoint(0, row * 38 + 8)];
        [path lineToPoint:NSMakePoint(w, row * 38 + 8)];
    }
    [[Accent() colorWithAlphaComponent:.115] setStroke];
    path.lineWidth = .75;
    [path stroke];
    auto fade = [[NSGradient alloc] initWithStartingColor:[Tone(0xf1f7ff, 0x1e2836) colorWithAlphaComponent:0]
                                              endingColor:Tone(0xf1f7ff, 0x1e2836)];
    [fade drawInRect:NSMakeRect(0, 72, w, 134) angle:90];
    [NSGraphicsContext restoreGraphicsState];
    if (_hasRecent) {
        [Hairline() setFill];
        NSRectFill(NSMakeRect(w - 1, 0, 1, NSHeight(b)));
    }
}
@end

@implementation PKApp
- (instancetype)init {
    if ((self = [super init])) {
        _documents = [NSMutableArray array];
        _csvAssociation = [PKCSVAssociation new];
    }
    return self;
}
- (void)applicationWillFinishLaunching:(NSNotification *)note {
    [self menus];
    [NSWindow setAllowsAutomaticWindowTabbing:NO];
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
#ifdef BLOODCSV_TESTS
    RunIntegration(self);
#else
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    if ([args containsObject:@"--demo"])
        [self openDemo:nil];
    else if ([args containsObject:@"--log"])
        [self openLog:nil];
    else if ([args containsObject:@"--new"])
        [self newDocument:nil];
    else if (_documents.count == 0) {
        for (NSUInteger i = 1; i < args.count; i++) {
            NSString *arg = args[i];
            if (arg.isAbsolutePath && [NSFileManager.defaultManager fileExistsAtPath:arg])
                [self openURL:[NSURL fileURLWithPath:arg] sample:NO];
        }
    }
    if (!_documents.count)
        [self startScreen:nil];
    [NSApp activate];
#endif
}
- (BOOL)applicationShouldOpenUntitledFile:(NSApplication *)sender {
    return NO;
}
- (void)applicationDidBecomeActive:(NSNotification *)note {
    if (_welcome.isVisible)
        [self refreshCSVPreference];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    if (!flag)
        [self startScreen:nil];
    return YES;
}
- (void)application:(NSApplication *)app openURLs:(NSArray<NSURL *> *)urls {
    for (NSURL *url in urls)
        if (url.isFileURL)
            [self openURL:url sample:NO];
    [NSApp activate];
}
- (void)openDemo:(id)sender {
    [self example:PKL(@"Маршруты")];
}
- (void)openLog:(id)sender {
    [self example:PKL(@"Журнал")];
}
- (void)example:(NSString *)name {
    auto url = [NSBundle.mainBundle URLForResource:name withExtension:@"csv"];
    if (!url) {
        Alert(NSApp.keyWindow, PKL(@"Пример не найден"), PKL(@"Проверьте комплектность приложения."));
        return;
    }
    [self openURL:url sample:YES];
}
- (PKEditor *)addEditor {
    auto editor = [[PKEditor alloc] initWithOwner:self];
    if (_documents.count) {
        NSRect last = _documents.lastObject.window.frame;
        [editor.window cascadeTopLeftFromPoint:NSMakePoint(NSMinX(last) + 22, NSMaxY(last) - 22)];
    }
    [_documents addObject:editor];
    [_welcome orderOut:nil];
    [editor showWindow:nil];
    [editor.window makeKeyAndOrderFront:nil];
    return editor;
}
- (void)openURL:(NSURL *)url sample:(BOOL)sample {
    NSURL *file = url.URLByStandardizingPath.URLByResolvingSymlinksInPath;
    for (PKEditor *editor in _documents)
        if ([editor.fileURL.path isEqual:file.path]) {
            [_welcome orderOut:nil];
            [editor.window makeKeyAndOrderFront:nil];
            return;
        }
    auto editor = [self addEditor];
    [editor start:file options:{} sample:sample];
}
- (void)newDocument:(id)sender {
    [[self addEditor] newDocument];
}
- (void)openDocument:(id)sender {
    auto panel = [NSOpenPanel openPanel];
    panel.title = PKL(@"Открыть таблицу");
    panel.prompt = PKL(@"Открыть");
    panel.canChooseDirectories = NO;
    panel.canChooseFiles = YES;
    panel.allowsMultipleSelection = YES;
    NSWindow *host = NSApp.keyWindow;
    void (^done)(NSModalResponse) = ^(NSModalResponse result) {
        if (result == NSModalResponseOK)
            [self application:NSApp openURLs:panel.URLs];
    };
    if (host && !host.attachedSheet)
        [panel beginSheetModalForWindow:host completionHandler:done];
    else
        [panel beginWithCompletionHandler:done];
}
- (NSArray<NSURL *> *)recentURLs {
    auto controller = NSDocumentController.sharedDocumentController;
    NSMutableArray<NSURL *> *links = [controller.recentDocumentURLs mutableCopy];
    NSUInteger limit = controller.maximumRecentDocumentCount;
    for (NSString *path in [NSUserDefaults.standardUserDefaults stringArrayForKey:importedRecents]) {
        if (links.count >= limit)
            break;
        if (!path.isAbsolutePath)
            continue;
        auto link = [NSURL fileURLWithPath:path isDirectory:NO];
        if (![links containsObject:link])
            [links addObject:link];
    }
    return links;
}
- (void)rememberURL:(NSURL *)url {
    if (!url)
        return;
#ifndef BLOODCSV_TESTS
    [NSDocumentController.sharedDocumentController noteNewRecentDocumentURL:url];
#endif
    // Once opened successfully, the native recent-document list owns the reference.
    auto prefs = NSUserDefaults.standardUserDefaults;
    NSMutableArray<NSString *> *paths = [[prefs stringArrayForKey:importedRecents] mutableCopy];
    if ([paths containsObject:url.path]) {
        [paths removeObject:url.path];
        if (paths.count)
            [prefs setObject:paths forKey:importedRecents];
        else
            [prefs removeObjectForKey:importedRecents];
    }
}
- (void)openRecent:(id)sender {
    NSURL *u = [sender representedObject];
    if (u)
        [self openURL:u sample:NO];
}
- (void)clearHistory:(id)sender {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:importedRecents];
    [NSDocumentController.sharedDocumentController clearRecentDocuments:nil];
    if (self.welcome.isVisible)
        [self startScreen:nil];
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(configureCSV:))
        return !_csvAssociation.changing;
    return YES;
}
- (void)menuNeedsUpdate:(NSMenu *)m {
    if (m == _csvMenuItem.menu) {
        [self refreshCSVPreference];
        return;
    }
    if (m != _recent)
        return;
    [m removeAllItems];
    auto urls = [self recentURLs];
    for (NSURL *url in urls) {
        auto item = Item(url.lastPathComponent, @selector(openRecent:), @"", self);
        item.representedObject = url;
        item.toolTip = url.path;
        [m addItem:item];
    }
    if (urls.count) {
        [m addItem:NSMenuItem.separatorItem];
        [m addItem:Item(PKL(@"Очистить список"), @selector(clearHistory:), @"", self)];
    } else
        [m addItem:Item(PKL(@"Нет недавних файлов"), nullptr)];
}
- (void)startScreen:(id)sender {
    [_welcome orderOut:nil];
    auto urls = [self recentURLs];
    BOOL recent = urls.count > 0;
    NSRect frame = NSMakeRect(0, 0, recent ? 762 : 565, 510);
    auto mask = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                NSWindowStyleMaskFullSizeContentView;
    _welcome = [[NSWindow alloc] initWithContentRect:frame styleMask:mask backing:NSBackingStoreBuffered defer:NO];
    _welcome.titleVisibility = NSWindowTitleHidden;
    _welcome.titlebarAppearsTransparent = YES;
    _welcome.title = @"bloodCSV";
    _welcome.releasedWhenClosed = NO;
    _welcome.movableByWindowBackground = YES;
    auto bg = [[PKWelcome alloc] initWithStyle:PKLight];
    bg.hasRecent = recent;
    bg.frame = frame;
    bg.dragFiles = YES;
    _welcome.contentView = bg;
    CGFloat mid = recent ? 177 : NSWidth(frame) / 2;
    auto logo = [NSImageView imageViewWithImage:NSApp.applicationIconImage];
    logo.imageScaling = NSImageScaleProportionallyUpOrDown;
    logo.frame = NSMakeRect(mid - 73, 38, 146, 146);
    [bg addSubview:logo];
    auto header = Label(@"bloodCSV", 32, NSFontWeightBold);
    header.alignment = NSTextAlignmentCenter;
    header.frame = NSMakeRect(mid - 156, 184, 312, 43);
    [bg addSubview:header];
    auto sub = Label(PKL(@"Перетащите CSV или TSV в это окно"), 13, NSFontWeightRegular, Quiet());
    sub.alignment = NSTextAlignmentCenter;
    sub.frame = NSMakeRect(mid - 168, 233, 336, 21);
    [bg addSubview:sub];
    auto open =
        Tool(@"folder", PKL(@"Открыть файл…"), PKL(@"Открыть таблицу  ⌘O"), self, @selector(openDocument:));
    open.primary = YES;
    open.textSize = 14;
    open.frame = NSMakeRect(mid - 114, 283, 228, 40);
    [bg addSubview:open];
    auto blank = Tool(@"plus", PKL(@"Новая таблица"), PKL(@"Создать таблицу  ⌘N"), self, @selector(newDocument:));
    blank.textSize = 14;
    blank.frame = NSMakeRect(mid - 114, 335, 228, 38);
    [bg addSubview:blank];
    auto examples = Label(PKL(@"Примеры"), 11.5, NSFontWeightMedium, Quiet());
    examples.alignment = NSTextAlignmentCenter;
    examples.frame = NSMakeRect(mid - 65, 393, 130, 17);
    [bg addSubview:examples];
    auto demo = Tool(@"tablecells", PKL(@"Маршруты"), PKL(@"Попробовать поиск и массовую правку на примере"), self,
                     @selector(openDemo:));
    auto log = Tool(@"doc.text", PKL(@"Журнал"), PKL(@"Попробовать фильтры на примере журнала измерений"), self,
                    @selector(openLog:));
    demo.textSize = log.textSize = 12.5;
    demo.iconSize = log.iconSize = 13;
    demo.frame = NSMakeRect(mid - 125, 414, 128, 31);
    log.frame = NSMakeRect(mid + 4, 414, 110, 31);
    [bg addSubview:demo];
    [bg addSubview:log];
    auto defaults = Tool(nil, @"", @"", self, @selector(configureCSV:));
    defaults.frame = NSMakeRect(mid - 149, 461, 298, 30);
    defaults.textSize = 12;
    defaults.iconSize = 13;
    defaults.subtle = YES;
    [bg addSubview:defaults];
    _csvWelcomeButton = defaults;
    [self refreshCSVPreference];
    if (recent) {
        auto title = Label(PKL(@"Недавние файлы"), 18, NSFontWeightSemibold);
        title.frame = NSMakeRect(384, 54, 325, 27);
        [bg addSubview:title];
        NSUInteger count = MIN(urls.count, 6);
        for (NSUInteger i = 0; i < count; i++) {
            NSURL *url = urls[i];
            auto button = [[PKRecent alloc] initWithFrame:NSMakeRect(373, 94 + 50 * i, 366, 46)];
            button.title = url.lastPathComponent;
            button.location = url.URLByDeletingLastPathComponent.path.stringByAbbreviatingWithTildeInPath;
            button.toolTip = url.path;
            button.target = self;
            button.action = @selector(openRecent:);
            button.representedObject = url;
            [bg addSubview:button];
        }
        auto clear = Tool(nil, PKL(@"Очистить список"), PKL(@"Убрать файлы из списка недавних"), self,
                          @selector(clearHistory:));
        clear.subtle = YES;
        clear.textSize = 12;
        clear.frame = NSMakeRect(375, 409, 119, 31);
        [bg addSubview:clear];
    }
    [_welcome center];
    [_welcome makeKeyAndOrderFront:nil];
}
- (void)ready:(PKEditor *)editor {
#ifdef BLOODCSV_TESTS
    EditorReady(editor);
#endif
}
- (void)closed:(PKEditor *)editor {
    [_documents removeObjectIdenticalTo:editor];
}
- (void)finishClosingDocuments:(NSArray<PKEditor *> *)docs at:(NSUInteger)i {
    if (i >= docs.count) {
        [NSApp replyToApplicationShouldTerminate:YES];
        return;
    }
    PKEditor *doc = docs[i];
    [doc.window makeKeyAndOrderFront:nil];
    [doc requestClose:^(BOOL yes) {
        if (yes)
            [self finishClosingDocuments:docs at:i + 1];
        else
            [NSApp replyToApplicationShouldTerminate:NO];
    }];
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
    NSMutableArray *dirty = [NSMutableArray array];
    for (PKEditor *d in _documents) {
        [d commitControls];
        if (d.busy) {
            [d.window makeKeyAndOrderFront:nil];
            [d status:PKL(@"Дождитесь завершения операции")];
            return NSTerminateCancel;
        }
        if (d.dirty)
            [dirty addObject:d];
    }
    if (!dirty.count)
        return NSTerminateNow;
    Main(^{
        [self finishClosingDocuments:dirty at:0];
    });
    return NSTerminateLater;
}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        PKConfigureLanguage();
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        __attribute__((objc_precise_lifetime)) PKApp *delegate = [PKApp new];
        app.delegate = delegate;
        [app run];
        (void)delegate;
    }
    return 0;
}
