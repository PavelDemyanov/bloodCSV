#import "Support.h"
#include <dispatch/dispatch.h>

NSString *NSStr(pk::View v) {
    if (v.empty())
        return @"";
    return [[NSString alloc] initWithBytes:v.data() length:v.size() encoding:NSUTF8StringEncoding] ?: @"�";
}
std::string UTF(NSString *s) {
    if (!s.length)
        return {};
    const char *data = s.UTF8String;
    return data ? std::string(data, [s lengthOfBytesUsingEncoding:NSUTF8StringEncoding]) : std::string{};
}
NSString *Count(uint64_t n) {
    auto text = std::to_string(n);
    for (int i = int(text.size()) - 3; i > 0; i -= 3)
        text.insert(i, pk::english() ? "," : " ");
    return NSStr(text);
}
static NSString *plural(uint64_t n, NSString *a, NSString *b, NSString *c) {
    if (pk::english())
        return n == 1 ? a : c;
    if (n % 100 >= 11 && n % 100 <= 14)
        return c;
    if (n % 10 == 1)
        return a;
    return n % 10 >= 2 && n % 10 <= 4 ? b : c;
}
NSString *Columns(uint64_t n) {
    return [NSString
        stringWithFormat:@"%@ %@", Count(n), plural(n, PKL(@"столбец"), PKL(@"столбца"), PKL(@"столбцов"))];
}
NSString *Rows(uint64_t n) {
    return
        [NSString stringWithFormat:@"%@ %@", Count(n), plural(n, PKL(@"строка"), PKL(@"строки"), PKL(@"строк"))];
}
NSString *FileSize(uint64_t n) {
    if (n < 1000)
        return [Count(n) stringByAppendingString:PKL(@" Б")];
    double scale = n < 1000000 ? 1e3 : n < 1000000000 ? 1e6 : 1e9;
    NSString *unit = n < 1000000 ? PKL(@"КБ") : n < 1000000000 ? PKL(@"МБ") : PKL(@"ГБ");
    NSString *s = [NSString
        stringWithFormat:fabs(n / scale - round(n / scale)) < .05 ? @"%.0f %@" : @"%.1f %@", n / scale, unit];
    return pk::english() ? s : [s stringByReplacingOccurrencesOfString:@"." withString:@","];
}
NSString *SepName(uint8_t c) {
    switch (c) {
    case ',':
        return PKL(@"Запятая");
    case ';':
        return PKL(@"Точка с запятой");
    case '\t':
        return PKL(@"Табуляция");
    case ' ':
        return PKL(@"Пробел");
    case '|':
        return PKL(@"Черта  |");
    case ':':
        return PKL(@"Двоеточие");
    case 0:
        return PKL(@"Авто");
    default:
        return [NSString stringWithFormat:@"%c", c];
    }
}
NSString *DisplayValue(NSString *s) {
    if (!s.length)
        return @"";
    if ([s rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound)
        s = [[[s stringByReplacingOccurrencesOfString:@"\r\n" withString:@" ↵ "]
            stringByReplacingOccurrencesOfString:@"\n"
                                      withString:@" ↵ "] stringByReplacingOccurrencesOfString:@"\r"
                                                                                   withString:@" ↵ "];
    return [s stringByReplacingOccurrencesOfString:@"\t" withString:@" ⇥ "];
}

NSColor *Tone(unsigned light, unsigned dark) {
    bool night = [[NSAppearance.currentDrawingAppearance
        bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]]
        isEqual:NSAppearanceNameDarkAqua];
    unsigned v = night ? dark : light;
    return [NSColor colorWithSRGBRed:((v >> 16) & 255) / 255.0
                               green:((v >> 8) & 255) / 255.0
                                blue:(v & 255) / 255.0
                               alpha:1];
}
static NSColor *adaptive(unsigned l, unsigned d) {
    return [NSColor colorWithName:nil
                  dynamicProvider:^NSColor *(NSAppearance *appearance) {
                      bool dark = [[appearance
                          bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]]
                          isEqual:NSAppearanceNameDarkAqua];
                      unsigned v = dark ? d : l;
                      return [NSColor colorWithSRGBRed:((v >> 16) & 255) / 255.0
                                                 green:((v >> 8) & 255) / 255.0
                                                  blue:(v & 255) / 255.0
                                                 alpha:1];
                  }];
}
#define PKCOLOR(key, l, d)                                                                                        \
    NSColor *key(void) {                                                                                          \
        static NSColor *c;                                                                                        \
        static dispatch_once_t once;                                                                              \
        dispatch_once(&once, ^{                                                                                   \
            c = adaptive(l, d);                                                                                   \
        });                                                                                                       \
        return c;                                                                                                 \
    }
PKCOLOR(Accent, 0x1265d8, 0x63acff)
PKCOLOR(Hairline, 0xdce1e8, 0x3c4047)
PKCOLOR(Paper, 0xffffff, 0x1d1f22)
PKCOLOR(Panel, 0xf5f7fa, 0x27292d)
PKCOLOR(Ink, 0x192331, 0xe7ebf1)
PKCOLOR(Quiet, 0x616d7f, 0xaab3bf)
NSFont *Font(CGFloat size, NSFontWeight weight) {
    return [NSFont systemFontOfSize:size weight:weight];
}
NSFont *Digits(CGFloat size, NSFontWeight weight) {
    return [NSFont monospacedDigitSystemFontOfSize:size weight:weight];
}
NSImage *Symbol(NSString *name, CGFloat size, NSFontWeight weight) {
    if (!name.length)
        return nil;
    NSImage *base = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    return [base imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size
                                                                                              weight:weight]];
}
void FillRound(NSRect rect, CGFloat radius, NSColor *color) {
    [color setFill];
    [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius] fill];
}
void StrokeRound(NSRect rect, CGFloat radius, NSColor *color, CGFloat width) {
    [color setStroke];
    auto p = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius];
    p.lineWidth = width;
    [p stroke];
}
void DrawText(NSString *s, NSRect r, NSFont *font, NSColor *color, NSTextAlignment a) {
    if (!s.length || r.size.width < 1 || r.size.height < 1)
        return;
    static NSMutableDictionary<NSNumber *, NSParagraphStyle *> *styles;
    if (!styles)
        styles = [NSMutableDictionary dictionary];
    auto p = styles[@(a)];
    if (!p) {
        NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
        ps.alignment = a;
        ps.lineBreakMode = NSLineBreakByTruncatingTail;
        p = ps.copy;
        styles[@(a)] = p;
    }
    CGFloat h = ceil(font.ascender - font.descender + font.leading) + 1;
    r.origin.y += floor((r.size.height - h) / 2);
    r.size.height = h + 1;
    [s drawWithRect:r
            options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
         attributes:@{
             NSFontAttributeName : font,
             NSForegroundColorAttributeName : color,
             NSParagraphStyleAttributeName : p
         }
            context:nil];
}
void DrawSymbol(NSString *name, NSRect rect, NSColor *color, CGFloat size) {
    NSImage *img = Symbol(name, size, NSFontWeightMedium);
    if (!img)
        return;
    img =
        [img imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[ color ]]];
    auto sz = img.size;
    CGFloat sc = std::min<CGFloat>(1, std::min(rect.size.width / sz.width, rect.size.height / sz.height));
    NSRect target = NSMakeRect(round(NSMidX(rect) - sz.width * sc / 2), round(NSMidY(rect) - sz.height * sc / 2),
                               sz.width * sc, sz.height * sc);
    [img drawInRect:target
              fromRect:NSZeroRect
             operation:NSCompositingOperationSourceOver
              fraction:1
        respectFlipped:YES
                 hints:nil];
}
NSTextField *Label(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
    auto l = [NSTextField labelWithString:text ?: @""];
    l.font = Font(size, weight);
    l.textColor = color ?: Ink();
    l.lineBreakMode = NSLineBreakByTruncatingTail;
    l.maximumNumberOfLines = 1;
    l.selectable = NO;
    l.drawsBackground = NO;
    return l;
}
NSTextField *Input(NSString *placeholder, CGFloat size) {
    auto field = [NSTextField textFieldWithString:@""];
    field.placeholderString = placeholder;
    field.font = Font(size);
    field.bezelStyle = NSTextFieldRoundedBezel;
    field.usesSingleLineMode = YES;
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    field.allowsEditingTextAttributes = NO;
    field.cell.scrollable = YES;
    field.cell.sendsActionOnEndEditing = NO;
    return field;
}
NSButton *Button(NSString *title, id target, SEL action) {
    return [NSButton buttonWithTitle:title target:target action:action];
}
NSButton *Check(NSString *title, id target, SEL action) {
    return [NSButton checkboxWithTitle:title target:target action:action];
}
NSMenuItem *Item(NSString *title, SEL action, NSString *key, id target, NSEventModifierFlags flags) {
    auto item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];
    item.target = target;
    if (key.length)
        item.keyEquivalentModifierMask = flags;
    return item;
}
NSMenuItem *MenuIcon(NSString *title, SEL action, NSString *symbol, id target) {
    auto item = Item(title, action, @"", target);
    item.image = Symbol(symbol, 14);
    return item;
}
void Alert(NSWindow *window, NSString *msg, NSString *details) {
    auto alert = [NSAlert new];
    alert.messageText = msg;
    alert.informativeText = details ?: @"";
    [alert addButtonWithTitle:PKL(@"Понятно")];
    if (window && !window.attachedSheet)
        [alert beginSheetModalForWindow:window completionHandler:nil];
    else
        [alert runModal];
}
void Confirm(NSWindow *window, NSString *msg, NSString *details, NSString *button, void (^accept)(void)) {
    auto alert = [NSAlert new];
    alert.messageText = msg;
    alert.informativeText = details;
    [alert addButtonWithTitle:button];
    [alert addButtonWithTitle:PKL(@"Отмена")];
    [alert beginSheetModalForWindow:window
                  completionHandler:^(NSModalResponse r) {
                      if (r == NSAlertFirstButtonReturn)
                          accept();
                  }];
}
void Main(void (^b)(void)) {
    dispatch_async(dispatch_get_main_queue(), b);
}
void Worker(void (^b)(void)) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            b();
        }
    });
}
void Later(double delay, void (^b)(void)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), b);
}
void Voice(NSView *view, NSString *text) {
    if (view.window)
        NSAccessibilityPostNotificationWithUserInfo(
            view.window, NSAccessibilityAnnouncementRequestedNotification, @{
                NSAccessibilityAnnouncementKey : text,
                NSAccessibilityPriorityKey : @(NSAccessibilityPriorityMedium)
            });
}
NSArray<NSURL *> *DroppedFiles(id<NSDraggingInfo> s) {
    return [s.draggingPasteboard readObjectsForClasses:@[ NSURL.class ]
                                               options:@{
                                                   NSPasteboardURLReadingFileURLsOnlyKey : @YES
                                               }];
}
void OpenFiles(NSArray<NSURL *> *urls) {
    [(id<NSApplicationDelegate>)NSApp.delegate application:NSApp openURLs:urls];
}

@implementation PKFlipped
- (instancetype)initWithFrame:(NSRect)f {
    if ((self = [super initWithFrame:f]))
        self.clipsToBounds = YES;
    return self;
}
- (BOOL)isFlipped {
    return YES;
}
@end
@implementation PKPane {
    BOOL _dragging;
}
- (instancetype)initWithStyle:(PKSurface)style {
    if ((self = [super initWithFrame:NSZeroRect]))
        _style = style;
    return self;
}
- (BOOL)isOpaque {
    return YES;
}
- (void)setDragFiles:(BOOL)dragFiles {
    _dragFiles = dragFiles;
    if (dragFiles)
        [self registerForDraggedTypes:@[ NSPasteboardTypeFileURL ]];
    else
        [self unregisterDraggedTypes];
}
- (void)layout {
    [super layout];
    if (_resizeBlock)
        _resizeBlock(self.bounds.size);
}
- (void)drawRect:(NSRect)dirty {
    NSColor *bg = Paper();
    if (_style == PKChrome)
        bg = Tone(0xf8f9fb, 0x292b2e);
    if (_style == PKFoot)
        bg = Tone(0xf5f7fa, 0x25272a);
    if (_style == PKSearch)
        bg = Tone(0xf0f5fc, 0x252e3c);
    if (_style == PKPlain)
        bg = Panel();
    [bg setFill];
    NSRectFill(NSIntersectionRect(self.bounds, dirty));
    [Hairline() setFill];
    if (_lineBottom)
        NSRectFill(NSMakeRect(0, NSHeight(self.bounds) - 1, NSWidth(self.bounds), 1));
    if (_lineTop)
        NSRectFill(NSMakeRect(0, 0, NSWidth(self.bounds), 1));
    if (_dragging)
        StrokeRound(NSInsetRect(self.bounds, 3, 3), 8, Accent(), 3);
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    _dragging = DroppedFiles(sender).count > 0;
    self.needsDisplay = YES;
    return _dragging ? NSDragOperationCopy : NSDragOperationNone;
}
- (void)draggingExited:(id<NSDraggingInfo>)sender {
    _dragging = NO;
    self.needsDisplay = YES;
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    _dragging = NO;
    self.needsDisplay = YES;
    NSArray *files = DroppedFiles(sender);
    if (files.count)
        OpenFiles(files);
    return files.count > 0;
}
@end

@implementation PKTool {
    BOOL _hover;
    NSTrackingArea *_tracking;
}
- (instancetype)initWithFrame:(NSRect)f {
    if ((self = [super initWithFrame:f])) {
        self.bordered = NO;
        self.bezelStyle = NSBezelStyleRegularSquare;
        self.title = @"";
        self.iconSize = 15;
        self.textSize = 13;
        self.focusRingType = NSFocusRingTypeExterior;
        [self setButtonType:NSButtonTypeMomentaryChange];
    }
    return self;
}
- (void)setSelected:(BOOL)selected {
    _selected = selected;
    self.needsDisplay = YES;
}
- (void)setGlyph:(NSString *)s {
    _glyph = s.copy;
    self.needsDisplay = YES;
}
- (void)updateTrackingAreas {
    if (_tracking)
        [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
               owner:self
            userInfo:nil];
    [self addTrackingArea:_tracking];
    [super updateTrackingAreas];
}
- (void)mouseEntered:(NSEvent *)e {
    _hover = YES;
    self.needsDisplay = YES;
}
- (void)mouseExited:(NSEvent *)e {
    _hover = NO;
    self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirty {
    NSRect b = self.bounds;
    BOOL down = self.highlighted && self.enabled;
    if (_primary)
        FillRound(b, MIN(10, NSHeight(b) / 3),
                  self.enabled ? (down ? Tone(0x0c4ea9, 0x1558ae) : Tone(0x1265d8, 0x1469db))
                               : NSColor.disabledControlTextColor);
    else if (_selected)
        FillRound(b, 7, down ? Tone(0xd0e2fa, 0x244976) : Tone(0xe1edff, 0x263e5c));
    else if (down || (_hover && self.enabled))
        FillRound(b, 7, [NSColor.labelColor colorWithAlphaComponent:down ? .13 : .065]);
    NSColor *color = _primary        ? NSColor.whiteColor
                     : !self.enabled ? NSColor.disabledControlTextColor
                     : _selected     ? Accent()
                     : _subtle       ? Quiet()
                                     : Ink();
    NSFont *font = Font(_textSize, _primary ? NSFontWeightSemibold : NSFontWeightMedium);
    CGFloat tw = self.title.length ? ceil([self.title sizeWithAttributes:@{NSFontAttributeName : font}].width) : 0;
    CGFloat iw = _glyph.length ? _iconSize + 5 : 0, gap = tw && iw ? 5 : 0, aw = _arrow ? 16 : 0;
    CGFloat w = iw + gap + tw + aw;
    CGFloat x = MAX(0, round((NSWidth(b) - w) / 2));
    if (iw)
        DrawSymbol(_glyph, NSMakeRect(x, 0, iw, NSHeight(b)), color, _iconSize);
    if (tw)
        DrawText(self.title, NSMakeRect(x + iw + gap, 0, MIN(tw + 2, NSWidth(b) - iw - gap - aw - x), NSHeight(b)),
                 font, color);
    if (aw)
        DrawSymbol(@"chevron.down", NSMakeRect(NSWidth(b) - aw - x + 2, 0, 14, NSHeight(b)), color, 9);
}
@end
PKTool *Tool(NSString *glyph, NSString *title, NSString *tip, id target, SEL action) {
    auto b = [[PKTool alloc] initWithFrame:NSZeroRect];
    b.glyph = glyph;
    b.title = title ?: @"";
    b.toolTip = tip;
    b.target = target;
    b.action = action;
    [b setAccessibilityLabel:(title.length ? title : tip)];
    return b;
}
@interface PKDivider : NSView
@end
@implementation PKDivider
- (void)drawRect:(NSRect)r {
    [Hairline() setFill];
    NSRectFill(self.bounds);
}
@end
NSView *Divider(void) {
    return [PKDivider new];
}
