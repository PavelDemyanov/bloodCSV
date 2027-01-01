#import "App.h"

namespace {
NSString *displayName(NSURL *url) {
    if (!url)
        return PKL(@"Не выбрано");
    return [NSFileManager.defaultManager displayNameAtPath:url.path].stringByDeletingPathExtension;
}
NSTextField *caption(NSString *text) {
    NSTextField *field = [NSTextField wrappingLabelWithString:text];
    field.font = Font(12);
    field.textColor = Quiet();
    field.selectable = NO;
    return field;
}
} // namespace

@interface PKSettingsGroup : PKFlipped
@end
@implementation PKSettingsGroup
- (void)drawRect:(NSRect)dirty {
    FillRound(self.bounds, 12, Paper());
    StrokeRound(NSInsetRect(self.bounds, .5, .5), 12, Hairline(), 1);
}
@end

@interface PKSettings : NSWindowController <NSWindowDelegate, NSTextFieldDelegate>
- (instancetype)initWithApp:(PKApp *)app;
- (void)show:(BOOL)focusCSV;
- (void)updateCSV;
@end

@implementation PKSettings {
    __weak PKApp *_owner;
    NSTextField *_languageTitle, *_languageDetail, *_historyTitle, *_historyDetail, *_csvTitle, *_csvStatus;
    NSTextField *_limit;
    NSStepper *_stepper;
    NSPopUpButton *_language;
    NSButton *_reset, *_done, *_associate;
    NSURL *_current, *_previous;
}
- (instancetype)initWithApp:(PKApp *)app {
    auto window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 546, 415)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    if ((self = [super initWithWindow:window])) {
        _owner = app;
        window.releasedWhenClosed = NO;
        window.delegate = self;
        window.tabbingMode = NSWindowTabbingModeDisallowed;
        window.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary;
        auto content = [[PKPane alloc] initWithStyle:PKChrome];
        content.frame = window.contentView.bounds;
        window.contentView = content;
        auto add = [](NSView *parent, NSView *child, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
            child.frame = NSMakeRect(x, y, w, h);
            [parent addSubview:child];
        };
        auto group = [&](NSString *glyph, CGFloat y, CGFloat h, NSTextField *title) {
            auto box = [PKSettingsGroup new];
            add(content, box, 20, y, 506, h);
            auto icon = [NSImageView imageViewWithImage:Symbol(glyph, 18, NSFontWeightMedium)];
            icon.contentTintColor = Accent();
            add(box, icon, 13, 14, 26, 22);
            add(box, title, 48, 16, 300, 21);
            return box;
        };
        _languageTitle = Label(@"", 13, NSFontWeightSemibold);
        auto language = group(@"globe", 16, 93, _languageTitle);
        _language = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        _language.identifier = @"language";
        _language.target = self;
        _language.action = @selector(changeLanguage:);
        add(language, _language, 273, 10, 221, 31);
        _languageDetail = caption(@"");
        add(language, _languageDetail, 48, 43, 437, 42);

        _historyTitle = Label(@"", 13, NSFontWeightSemibold);
        auto history = group(@"arrow.uturn.backward.circle", 119, 111, _historyTitle);
        _limit = Input(@"100");
        _limit.identifier = @"historyLimit";
        _limit.font = Digits(13);
        _limit.alignment = NSTextAlignmentRight;
        _limit.delegate = self;
        _limit.target = self;
        _limit.action = @selector(acceptLimit:);
        add(history, _limit, 386, 11, 78, 27);
        _stepper = [NSStepper new];
        _stepper.minValue = 1;
        _stepper.maxValue = maximumHistoryLimit;
        _stepper.increment = 1;
        _stepper.valueWraps = NO;
        _stepper.target = self;
        _stepper.action = @selector(step:);
        add(history, _stepper, 470, 10, 18, 28);
        _historyDetail = caption(@"");
        add(history, _historyDetail, 48, 44, 437, 59);

        _csvTitle = Label(@"", 13, NSFontWeightSemibold);
        auto files = group(@"doc.text", 240, 98, _csvTitle);
        _csvStatus = caption(@"");
        add(files, _csvStatus, 48, 43, 437, 45);
        _associate = Button(@"", self, @selector(changeCSV:));
        _associate.identifier = @"associateCSV";
        add(files, _associate, 311, 9, 183, 32);

        _reset = Button(@"", self, @selector(reset:));
        _reset.identifier = @"resetPreferences";
        add(content, _reset, 14, 359, 206, 34);
        _done = Button(@"", self, @selector(done:));
        _done.identifier = @"done";
        _done.keyEquivalent = @"\r";
        add(content, _done, 421, 359, 111, 34);
        [window center];
        [self syncFields];
    }
    return self;
}
- (void)syncFields {
    self.window.title = PKL(@"Настройки");
    _languageTitle.stringValue = PKL(@"Язык интерфейса");
    _language.accessibilityLabel = _languageTitle.stringValue;
    [_language removeAllItems];
    [_language addItemsWithTitles:@[
        [PKAutomaticLanguage() isEqual:@"ru"] ? PKL(@"Автоматически (русский)")
                                              : PKL(@"Автоматически (английский)"),
        @"Русский", @"English"
    ]];
    [_language selectItemAtIndex:[@[ @"auto", @"ru", @"en" ] indexOfObject:PKLanguagePreference()]];
    _languageDetail.stringValue = PKL(@"Автоматически — русский, если он основной в macOS, иначе английский. Язык "
                                      @"данных в таблице не меняется.");
    _historyTitle.stringValue = PKL(@"Сколько действий хранить в истории");
    _limit.accessibilityLabel = _stepper.accessibilityLabel = _historyTitle.stringValue;
    _stepper.integerValue = _limit.integerValue = PKHistoryLimit();
    [self validateNumber];
    _csvTitle.stringValue = PKL(@"Открывать CSV двойным щелчком");
    _reset.title = PKL(@"Сбросить настройки…");
    _done.title = PKL(@"Готово");
    [self updateCSV];
}
- (void)show:(BOOL)focusCSV {
    if (!self.window.visible)
        [self syncFields];
    [self showWindow:nil];
    [self.window makeKeyAndOrderFront:nil];
    if (focusCSV && _associate.enabled)
        [self.window makeFirstResponder:_associate];
}
- (void)windowDidBecomeKey:(NSNotification *)n {
    [self updateCSV];
}
- (BOOL)validateNumber {
    NSString *s = _limit.currentEditor.string ?: _limit.stringValue;
    static NSCharacterSet *invalid = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet;
    BOOL ok = s.length && [s rangeOfCharacterFromSet:invalid].location == NSNotFound && s.integerValue > 0 &&
              s.integerValue <= maximumHistoryLimit;
    _done.enabled = ok;
    _historyDetail.textColor = ok ? Quiet() : NSColor.systemRedColor;
    _historyDetail.stringValue =
        ok ? PKL(@"От 1 до 1 000 действий ⌘Z на каждую таблицу. По умолчанию 100. При уменьшении лимита или "
                 @"нехватке памяти для крупных правок самые старые шаги удаляются.")
           : PKL(@"Введите целое число от 1 до 1 000. Escape вернёт прежний лимит.");
    if (ok)
        _stepper.integerValue = s.integerValue;
    return ok;
}
- (void)controlTextDidChange:(NSNotification *)n {
    [self validateNumber];
}
- (void)controlTextDidEndEditing:(NSNotification *)n {
    [self acceptLimit:nil];
}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)action {
    if (action != @selector(cancelOperation:))
        return NO;
    view.string = [NSString stringWithFormat:@"%ld", (long)PKHistoryLimit()];
    [self validateNumber];
    [self.window makeFirstResponder:nil];
    return YES;
}
- (void)acceptLimit:(id)sender {
    if (![self validateNumber])
        return;
    if (PKHistoryLimit() != _stepper.integerValue) {
        PKSetHistoryLimit(_stepper.integerValue);
        for (PKEditor *editor in _owner.documents)
            [editor applyHistoryLimit];
    }
}
- (void)step:(id)sender {
    auto value = _stepper.integerValue;
    [_limit abortEditing];
    _limit.integerValue = value;
    [self acceptLimit:nil];
}
- (void)applyLanguageChange {
    [self syncFields];
    [_owner menus];
    for (PKEditor *editor in _owner.documents)
        [editor refreshLanguage];
    if (_owner.welcome.visible) {
        auto origin = _owner.welcome.frame.origin;
        [_owner startScreen:nil];
        [_owner.welcome setFrameOrigin:origin];
        [self.window makeKeyAndOrderFront:nil];
    }
    [_owner refreshCSVPreference];
}
- (void)changeLanguage:(id)sender {
    [self.window makeFirstResponder:nil];
    [self acceptLimit:nil];
    PKSetLanguage(@[ @"auto", @"ru", @"en" ][_language.indexOfSelectedItem]);
    [self applyLanguageChange];
}
- (void)reset:(id)sender {
    Confirm(self.window, PKL(@"Сбросить настройки?"),
            PKL(@"Язык будет определяться автоматически, лимит истории вернётся к 100. Программа для CSV в "
                @"Finder, недавние файлы и рецепты сохранятся."),
            PKL(@"Сбросить"), ^{
                [self->_limit abortEditing];
                PKResetPreferences();
                for (PKEditor *editor in self->_owner.documents)
                    [editor applyHistoryLimit];
                [self applyLanguageChange];
            });
}
- (void)updateCSV {
    PKCSVAssociation *association = _owner.csvAssociation;
    _current = association.currentApplication;
    BOOL ours = [association isOurApplication:_current];
    _previous = ours ? association.previousApplication : nil;
    _associate.enabled = !association.changing && (!ours || _previous != nil);
    _associate.title = association.changing ? PKL(@"Ожидание macOS…")
                       : !ours              ? PKL(@"Сделать основной")
                       : _previous          ? PKL(@"Вернуть прежнюю…")
                                            : PKL(@"Уже выбрана");
    if (ours)
        _csvStatus.stringValue =
            _previous
                ? [NSString stringWithFormat:PKL(@"Файлы .csv открываются в bloodCSV. Прежняя программа — %@."),
                                             displayName(_previous)]
                : PKL(@"Файлы .csv уже открываются в bloodCSV. Изменить программу можно в свойствах файла в "
                      @"Finder (⌘I).");
    else
        _csvStatus.stringValue = [NSString
            stringWithFormat:
                PKL(@"Сейчас выбрана программа «%@». Изменится только способ открытия файлов .csv в Finder."),
                displayName(_current)];
    _associate.toolTip = _csvStatus.stringValue;
}
- (void)changeCSV:(id)sender {
    if (!_associate.enabled)
        return;
    PKCSVAssociation *association = _owner.csvAssociation;
    NSURL *current = _current;
    NSURL *target = _previous ?: association.applicationURL;
    void (^apply)(void) = ^{
        [association
            changeFrom:current
                    to:target
            completion:^(NSError *error) {
                [self->_owner refreshCSVPreference];
                if (error && error.code != NSUserCancelledError && error.code != userCanceledErr)
                    Alert(
                        self.window, PKL(@"Не удалось сменить программу для CSV"),
                        [NSString stringWithFormat:
                                      PKL(@"%@\n\nВыделите CSV в Finder, нажмите ⌘I, выберите программу в разделе "
                                          @"«Открывать в приложении» и нажмите «Настроить…» для всех файлов."),
                                      error.localizedDescription]);
            }];
        [self updateCSV];
    };
    if (_previous)
        Confirm(self.window, [NSString stringWithFormat:PKL(@"Открывать CSV в «%@»?"), displayName(target)],
                PKL(@"Изменение коснётся всех файлов .csv без индивидуальной настройки в Finder."),
                PKL(@"Вернуть"), apply);
    else
        apply();
}
- (BOOL)windowShouldClose:(NSWindow *)window {
    if (![self validateNumber]) {
        [window makeFirstResponder:_limit];
        return NO;
    }
    [self acceptLimit:nil];
    return YES;
}
- (void)done:(id)sender {
    [self.window performClose:nil];
}
- (void)cancelOperation:(id)sender {
    [self.window performClose:sender];
}
@end

@implementation PKApp (CSVPreferences)
- (void)showSettings:(id)sender {
    if (!self.settings)
        self.settings = [[PKSettings alloc] initWithApp:self];
    [self.settings show:sender == self.csvMenuItem || (sender && sender == self.csvWelcomeButton)];
}
- (void)configureCSV:(id)sender {
    [self showSettings:sender];
}
- (void)refreshCSVPreference {
    auto association = self.csvAssociation;
    BOOL ours = [association isOurApplication:association.currentApplication];
    self.csvMenuItem.state = ours ? NSControlStateValueOn : NSControlStateValueOff;
    auto button = self.csvWelcomeButton;
    button.title = ours ? PKL(@"CSV открываются в bloodCSV") : PKL(@"Открывать CSV по умолчанию…");
    button.glyph = ours ? @"checkmark.circle" : @"doc.badge.gearshape";
    button.toolTip = PKL(@"Выбрать программу для открытия CSV в Finder");
    button.accessibilityLabel = button.title;
    button.enabled = !association.changing;
    button.needsDisplay = YES;
    [self.settings updateCSV];
}
@end
