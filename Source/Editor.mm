#import "Editor.h"
using namespace pk;

static void attach(NSView *parent, NSArray<NSView *> *children) {
    for (NSView *v in children)
        [parent addSubview:v];
}
static void place(NSView *v, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    v.frame = NSMakeRect(floor(x), floor(y), MAX(0, floor(w)), MAX(0, floor(h)));
}
static void flat(NSTextField *v) {
    v.bezeled = NO;
    v.bordered = NO;
    v.drawsBackground = NO;
    v.focusRingType = NSFocusRingTypeNone;
}

@implementation PKEditor
- (instancetype)initWithOwner:(id<PKOwner>)owner {
    NSRect screen = NSScreen.mainScreen.visibleFrame;
    CGFloat w = MIN(1310, NSWidth(screen) - 62), h = MIN(810, NSHeight(screen) - 66);
    auto mask = NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskClosable |
                NSWindowStyleMaskMiniaturizable;
    auto window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                              styleMask:mask
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    if ((self = [super initWithWindow:window])) {
        _coordinator = owner;
        _historyLimit = PKHistoryLimit();
        window.releasedWhenClosed = NO;
        window.delegate = self;
        window.title = @"bloodCSV";
        window.contentMinSize = NSMakeSize(890, 430);
        window.tabbingMode = NSWindowTabbingModeDisallowed;
        window.backgroundColor = Panel();
        window.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
#ifdef BLOODCSV_TESTS
        [window center];
#else
        [window setFrameAutosaveName:@"bloodCSVEditorFrame"];
        if (![window setFrameUsingName:@"bloodCSVEditorFrame"])
            [window center];
#endif
        [self buildInterface];
    }
    return self;
}
- (BOOL)hasFindBar {
    return _isFind;
}
- (BOOL)dirty {
    return _table && _table != _saved;
}
- (Snapshot)table {
    return _table;
}
- (PKGrid *)grid {
    return _grid;
}
- (void)buildInterface {
    _root = [[PKPane alloc] initWithStyle:PKLight];
    _root.dragFiles = YES;
    _root.frame = self.window.contentView.bounds;
    _root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.window.contentView = _root;
    _toolbar = [[PKPane alloc] initWithStyle:PKChrome];
    _toolbar.lineBottom = YES;
    _formula = [[PKPane alloc] initWithStyle:PKLight];
    _formula.lineBottom = YES;
    _searchRow = [[PKPane alloc] initWithStyle:PKSearch];
    _searchRow.lineBottom = YES;
    _replaceRow = [[PKPane alloc] initWithStyle:PKSearch];
    _replaceRow.lineBottom = YES;
    _foot = [[PKPane alloc] initWithStyle:PKFoot];
    _foot.lineTop = YES;
    _grid = [[PKGrid alloc] initWithFrame:NSZeroRect];
    _grid.delegate = self;
    _cover = [[PKPane alloc] initWithStyle:PKLight];
    _cover.hidden = YES;
    attach(_root, @[ _toolbar, _searchRow, _replaceRow, _formula, _grid, _foot, _cover ]);
    _open = Tool(@"folder", @"", @"", NSApp.delegate, @selector(openDocument:));
    _save = Tool(@"square.and.arrow.down", @"", @"", self, @selector(saveFile:));
    _undoTool = Tool(@"arrow.uturn.backward", @"", @"", self, @selector(undoChange:));
    _redoTool = Tool(@"arrow.uturn.forward", @"", @"", self, @selector(redoChange:));
    _insert = Tool(@"plus", @"", @"", self, @selector(showInsert:));
    _insert.arrow = YES;
    _sort = Tool(@"arrow.up.arrow.down", @"", @"", self, @selector(toggleSort:));
    _quickTool = Tool(@"line.3.horizontal.decrease", @"", @"", self, @selector(filterCurrentColumn:));
    _clearFilters = Tool(@"xmark", @"", @"", self, @selector(clearFilters:));
    _clearFilters.selected = YES;
    _clearFilters.textSize = 12;
    _clearFilters.iconSize = 13;
    _clearFilters.hidden = YES;
    _bulk = Tool(@"wand.and.stars", @"", @"", self, @selector(openStudio:));
    _bulk.primary = YES;
    _bulk.textSize = 12.5;
    _bulk.iconSize = 14;
    _format = Tool(@"slider.horizontal.3", @"", @"", self, @selector(showFormat:));
    _format.arrow = YES;
    _sep1 = Divider();
    _sep2 = Divider();
    _sep3 = Divider();
    _sep4 = Divider();
    _sep5 = Divider();
    _frequencies = Tool(@"list.number", @"", @"", self, @selector(inspectColumn:));
    _search = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    _search.font = Font(13);
    _search.controlSize = NSControlSizeRegular;
    _search.delegate = self;
    _search.sendsSearchStringImmediately = YES;
    _search.sendsWholeSearchString = NO;
    _replaceToggle = Tool(@"text.magnifyingglass", @"", @"", self, @selector(toggleReplace:));
    attach(_toolbar, @[
        _open, _save, _sep1, _undoTool, _redoTool, _sep2, _insert, _quickTool, _sort, _bulk, _frequencies, _format,
        _search, _replaceToggle
    ]);

    _matchCase = Tool(nil, @"", @"", self, @selector(changeSearch:));
    _whole = Tool(nil, @"", @"", self, @selector(changeSearch:));
    _whole.textSize = 16;
    _regex = Tool(nil, @"", @"", self, @selector(changeSearch:));
    _regex.textSize = 15;
    _scope = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _scope.controlSize = NSControlSizeSmall;
    _scope.target = self;
    _scope.action = @selector(changeSearch:);
    _filter = Tool(@"line.3.horizontal.decrease.circle", @"", @"", self, @selector(filterResults:));
    _filter.textSize = 12;
    _previous = Tool(@"chevron.up", @"", @"", self, @selector(previousMatch:));
    _following = Tool(@"chevron.down", @"", @"", self, @selector(nextMatch:));
    _previous.iconSize = _following.iconSize = 12;
    _done = Tool(@"xmark", @"", @"", self, @selector(closeFind:));
    _done.iconSize = 12;
    _found = Label(@"", 12, NSFontWeightMedium, Quiet());
    _found.alignment = NSTextAlignmentRight;
    attach(_searchRow,
           @[ _matchCase, _whole, _regex, _sep3, _scope, _filter, _found, _previous, _following, _done ]);
    _replacementCaption = Label(@"", 12, NSFontWeightMedium, Quiet());
    _newText = Input(@"");
    _newText.delegate = self;
    _replaceOne = Button(@"", self, @selector(replaceOne:));
    _replaceAll = Button(@"", self, @selector(replaceAll:));
    attach(_replaceRow, @[ _replacementCaption, _newText, _replaceOne, _replaceAll ]);

    _address = Input(@"A1");
    flat(_address);
    _address.alignment = NSTextAlignmentCenter;
    _address.font = Digits(12.5, NSFontWeightSemibold);
    _address.textColor = Accent();
    _address.delegate = self;
    _value = Input(@"");
    flat(_value);
    _value.font = Font(13);
    _value.textColor = Ink();
    _value.delegate = self;
    _expand = Tool(@"arrow.up.left.and.arrow.down.right", @"", @"", self, @selector(openCellSheet:));
    _expand.iconSize = 13;
    _expand.subtle = YES;
    _discardDraft = Tool(@"xmark", @"", @"", self, @selector(discardDraft:));
    _confirmDraft = Tool(@"checkmark", @"", @"", self, @selector(confirmDraft:));
    _confirmDraft.selected = YES;
    _confirmDraft.textSize = _discardDraft.textSize = 12;
    _confirmDraft.iconSize = _discardDraft.iconSize = 12;
    _confirmDraft.hidden = _discardDraft.hidden = YES;
    attach(_formula, @[ _address, _sep4, _value, _clearFilters, _expand, _discardDraft, _confirmDraft ]);

    _counts = Label(@"", 11.5, NSFontWeightMedium, Quiet());
    _info = Label(@"", 11.5, NSFontWeightMedium, Quiet());
    _info.alignment = NSTextAlignmentCenter;
    _pin = Tool(@"rectangle.topthird.inset.filled", @"", @"", self, @selector(changeHeader:));
    _pin.textSize = 11.5;
    _pin.iconSize = 12;
    _pin.subtle = YES;
    _summary = Tool(nil, @"", @"", self, @selector(showFormat:));
    _summary.textSize = 11.5;
    _summary.subtle = YES;
    _zoom = Tool(nil, @"", @"", self, @selector(showZoom:));
    _zoom.arrow = YES;
    _zoom.textSize = 11.5;
    _zoom.subtle = YES;
    attach(_foot, @[ _counts, _info, _pin, _summary, _sep5, _zoom ]);
    _progressText = Label(@"", 15, NSFontWeightMedium);
    _progressText.alignment = NSTextAlignmentCenter;
    _wheel = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    _wheel.style = NSProgressIndicatorStyleSpinning;
    _wheel.controlSize = NSControlSizeRegular;
    _cancel = Tool(nil, @"", @"", self, @selector(cancelJob:));
    attach(_cover, @[ _wheel, _progressText, _cancel ]);
    __weak PKEditor *weak = self;
    _root.resizeBlock = ^(NSSize size) {
        [weak arrange:size];
    };
    [self applyLabels];
    [self arrange:_root.bounds.size];
    [self updateUndo];
}

- (void)applyLabels {
    auto tool = [](PKTool *button, NSString *title, NSString *tip) {
        button.title = title;
        button.toolTip = tip;
        button.accessibilityLabel = title.length ? title : tip;
    };
    tool(_open, @"", PKL(@"Открыть файл  ⌘O"));
    tool(_save, @"", PKL(@"Сохранить  ⌘S"));
    tool(_undoTool, @"", PKL(@"Отменить  ⌘Z"));
    tool(_redoTool, @"", PKL(@"Повторить  ⇧⌘Z"));
    tool(_insert, PKL(@"Вставка"), PKL(@"Добавить строку, столбец или ячейку"));
    tool(_sort, @"", PKL(@"По возрастанию. Нажмите ещё раз для обратного порядка"));
    tool(_quickTool, PKL(@"Фильтр"),
         PKL(@"Фильтр столбца  ⌥↓\n⌥ + щелчок по стрелке в заголовке сразу оставит строки с текущим "
             @"значением. Повторный щелчок с ⌥ снимет фильтр."));
    tool(_clearFilters, PKL(@"Снять фильтры"), PKL(@"Снять все фильтры"));
    tool(_bulk, PKL(@"Массовая правка"), PKL(@"Массовая правка с предпросмотром  ⇧⌘M"));
    tool(_format, PKL(@"Формат"), PKL(@"Чтение и сохранение CSV"));
    tool(_frequencies, PKL(@"Значения"), PKL(@"Значения выбранного столбца и число повторений  ⌥⌘I"));
    tool(_replaceToggle, @"", PKL(@"Поиск и замена  ⌥⌘F"));
    tool(_matchCase, @"Aa", PKL(@"Учитывать регистр"));
    tool(_whole, @"=", PKL(@"Совпадение со всей ячейкой"));
    tool(_regex, @".*", PKL(@"Регулярное выражение"));
    tool(_filter, PKL(@"Только совпадения"), PKL(@"Оставить строки с совпадениями"));
    tool(_previous, @"", PKL(@"Предыдущее совпадение  ⇧⌘G"));
    tool(_following, @"", PKL(@"Следующее совпадение  ⌘G"));
    tool(_done, @"", PKL(@"Закрыть поиск  Esc"));
    tool(_expand, @"", PKL(@"Открыть редактор ячейки  ⌥↩"));
    tool(_discardDraft, PKL(@"Отмена"), PKL(@"Отменить ввод  Esc"));
    tool(_confirmDraft, PKL(@"Готово"), PKL(@"Подтвердить ввод и остаться в ячейке"));
    tool(_pin, PKL(@"Заголовок"), PKL(@"Первая строка содержит названия столбцов"));
    tool(_summary, @"UTF-8", PKL(@"Параметры файла"));
    tool(_zoom, @"100%", PKL(@"Масштаб таблицы · Сведите или разведите два пальца на трекпаде"));
    tool(_cancel, PKL(@"Отмена"), PKL(@"Отменить операцию"));
    _search.placeholderString = PKL(@"Найти в таблице   ⌘F");
    [_search setAccessibilityLabel:PKL(@"Поиск по таблице")];
    _scope.toolTip = PKL(@"Ограничить поиск одним столбцом");
    _address.toolTip = PKL(@"Переход по адресу ячейки или номеру строки  ⌘L");
    [_address setAccessibilityLabel:PKL(@"Адрес ячейки")];
    [_value setAccessibilityLabel:PKL(@"Значение ячейки")];
    for (PKTool *b in @[ _matchCase, _whole, _regex ])
        [b setAccessibilityLabel:b.toolTip];
    _replacementCaption.stringValue = PKL(@"Заменить на");
    _replaceOne.title = PKL(@"Заменить");
    _replaceAll.title = PKL(@"Заменить все");
    _value.placeholderString = PKL(@"Значение ячейки");
    _newText.placeholderString = _regex.selected ? PKL(@"Новый текст или группы $1, $2…") : PKL(@"Новый текст");
    [_grid refreshLanguage];
}
- (void)refreshLanguage {
    [self applyLabels];
    _message = nil;
    if (_isFind)
        [self scopeOptions];
    [self updateQuickState];
    [self refresh];
    [self arrange:_root.bounds.size];
}

- (void)arrange:(NSSize)s {
    CGFloat w = s.width, h = s.height;
    if (w < 1 || h < 1)
        return;
    place(_toolbar, 0, 0, w, 49);
    place(_open, 12, 8, 35, 32);
    place(_save, 49, 8, 35, 32);
    place(_sep1, 94, 14, 1, 20);
    place(_undoTool, 105, 8, 33, 32);
    place(_redoTool, 139, 8, 33, 32);
    place(_sep2, 181, 14, 1, 20);
    BOOL narrow = w < 1020;
    auto position = [&](PKTool *item, NSString *name, BOOL icon, CGFloat x, CGFloat fullWidth) {
        auto title = icon ? @"" : name;
        if (![item.title isEqualToString:title])
            item.title = title;
        CGFloat width = icon ? (item.arrow ? 46 : 35) : fullWidth;
        place(item, x, 8, width, 32);
        return x + width + 4;
    };
    CGFloat x = 192;
    x = position(_insert, PKL(@"Вставка"), narrow, x, 112);
    x = position(_quickTool, PKL(@"Фильтр"), NO, x, 96);
    x = position(_sort, @"", YES, x, 35);
    x = position(_bulk, PKL(@"Массовая правка"), NO, x + 3, narrow ? 149 : 169);
    x = position(_frequencies, PKL(@"Значения"), w < 1125, x + 4, 112);
    x = position(_format, PKL(@"Формат"), w < 1205, x, 107);
    CGFloat searchW = std::min<CGFloat>({w * .237, 346, w - 55 - x - 6});
    place(_search, w - 55 - searchW, 10, searchW, 28);
    place(_replaceToggle, w - 46, 8, 34, 32);
    CGFloat y = 49;
    _searchRow.hidden = !_isFind;
    _replaceRow.hidden = !(_isFind && _replaceMode);
    if (_isFind) {
        place(_searchRow, 0, y, w, 40);
        place(_matchCase, 12, 5, 36, 29);
        place(_whole, 50, 5, 34, 29);
        place(_regex, 86, 5, 34, 29);
        place(_sep3, 130, 10, 1, 19);
        place(_scope, 142, 8, 194, 24);
        place(_filter, 346, 5, 171, 29);
        place(_found, 526, 11, w - 661, 18);
        place(_previous, w - 124, 5, 32, 29);
        place(_following, w - 89, 5, 32, 29);
        place(_done, w - 46, 5, 32, 29);
        y += 40;
        if (_replaceMode) {
            place(_replaceRow, 0, y, w, 43);
            place(_replacementCaption, 18, 12, 90, 18);
            place(_newText, 109, 8, w - 383, 27);
            place(_replaceOne, w - 264, 6, 111, 30);
            place(_replaceAll, w - 147, 6, 132, 30);
            y += 43;
        }
    }
    place(_formula, 0, y, w, 37);
    CGFloat fieldW = (_table && _table->height() > 1000000) ? 111 : 88;
    place(_address, 6, 9, fieldW - 12, 19);
    place(_sep4, fieldW, 8, 1, 20);
    CGFloat resetW = _clearFilters.hidden
                         ? 0
                         : std::clamp<CGFloat>(
                               ceil([_clearFilters.title
                                        sizeWithAttributes:@{NSFontAttributeName : Font(12, NSFontWeightSemibold)}]
                                        .width) +
                                   51,
                               119, std::min<CGFloat>(310, w * .31));
    CGFloat trailing = _confirmDraft.hidden ? 49 : 210;
    place(_value, fieldW + 11, 9, w - fieldW - 12 - trailing - resetW, 20);
    place(_clearFilters, w - trailing - resetW, 5, MAX(0, resetW - 4), 27);
    place(_discardDraft, w - 207, 5, 104, 27);
    place(_confirmDraft, w - 100, 5, 88, 27);
    place(_expand, w - 45, 4, 32, 29);
    y += 37;
    place(_grid, 0, y, w, h - y - 35);
    place(_foot, 0, h - 35, w, 35);
    CGFloat summaryW = std::min<CGFloat>(
        243,
        MAX(155, ceil([_summary.title sizeWithAttributes:@{NSFontAttributeName : Font(11.5, NSFontWeightMedium)}]
                          .width) +
                     20));
    CGFloat right = w - 87 - summaryW - 115;
    CGFloat countW = std::min<CGFloat>(
        right * .65,
        ceil([_counts.stringValue sizeWithAttributes:@{NSFontAttributeName : _counts.font}].width) + 12);
    place(_counts, 15, 10, countW, 17);
    place(_info, countW + 20, 10, right - countW - 31, 17);
    place(_pin, right, 5, 107, 25);
    place(_summary, right + 111, 5, summaryW, 25);
    place(_sep5, w - 81, 10, 1, 16);
    place(_zoom, w - 75, 5, 65, 25);
    _cover.frame = _root.bounds;
    place(_wheel, w / 2 - 16, h / 2 - 60, 32, 32);
    place(_progressText, 60, h / 2 - 12, w - 120, 28);
    place(_cancel, w / 2 - 60, h / 2 + 27, 120, 31);
}
- (void)focusGrid {
    [_grid focus];
}
- (void)commitControls {
    [_grid finishEditing:YES];
    if (_editingBar)
        [self finishValue];
}
- (void)updateUndo {
    _undoTool.enabled = !_undo.empty() && !_busy;
    _redoTool.enabled = !_redo.empty() && !_busy;
    _undoTool.toolTip =
        _undo.empty() ? PKL(@"Отменить  ⌘Z")
                      : [NSString stringWithFormat:PKL(@"Отменить «%@»  ⌘Z"), PKL(NSStr(_undo.back().action))];
    _redoTool.toolTip =
        _redo.empty() ? PKL(@"Повторить  ⇧⌘Z")
                      : [NSString stringWithFormat:PKL(@"Повторить «%@»  ⇧⌘Z"), PKL(NSStr(_redo.back().action))];
}
- (void)refresh {
    if (!_table)
        return;
    self.window.documentEdited = self.dirty;
    self.window.representedURL = _sample ? nil : _fileURL;
    self.window.title =
        _fileURL ? (_sample ? [_fileURL.lastPathComponent stringByAppendingString:PKL(@" — пример bloodCSV")]
                            : _fileURL.lastPathComponent)
                 : PKL(@"Без названия.csv");
    [self updateUndo];
    _pin.selected = _header;
    _pin.enabled = _table->height() > 1;
    auto& f = _table->output;
    _summary.title = [NSString stringWithFormat:@"%@%@   ·   %@   ·   %@", NSStr(name(f.encoding)),
                                                f.bom ? @" BOM" : @"", SepName(f.separator), NSStr(name(f.line))];
    [self gridZoomChanged];
    [self refreshStatus];
    [self gridSelectionChanged];
    _root.needsLayout = YES;
}
- (void)refreshStatus {
    if (!_table)
        return;
    Id all = _table->height() - (_header ? 1 : 0);
    NSString *rows = _grid.filtered
                         ? [NSString stringWithFormat:PKL(@"%@ из %@"), Rows(_grid.rowCount), Count(all)]
                         : Rows(all);
    NSString *size = _recentBytes ? [NSString stringWithFormat:@"   ·   %@", FileSize(_recentBytes)] : @"";
    NSString *newCounts = [NSString stringWithFormat:@"%@   ×   %@%@", rows, Columns(_table->width()), size];
    if (![_counts.stringValue isEqualToString:newCounts]) {
        _counts.stringValue = newCounts;
        _root.needsLayout = YES;
    }
    _counts.toolTip = PKL(@"Количество строк данных без заголовка, число столбцов и размер файла на диске");
    if (_grid.editing || _editingBar) {
        _info.stringValue = PKL(@"↩  Вниз      ⇥  Вправо      Esc  Отменить");
        _info.toolTip = PKL(
            @"Return подтвердит ввод и перейдёт вниз, Tab — вправо. Для обратного направления удерживайте Shift.");
    } else if (_message.length) {
        _info.stringValue = _message;
        _info.toolTip = _message;
    } else if (_table->source->malformed) {
        _info.stringValue = PKL(@"Незакрытые кавычки");
        _info.toolTip = PKL(@"Проверьте последнюю запись и параметры чтения");
    } else if (_table->source->irregular && _table == _saved) {
        _info.stringValue =
            [NSString stringWithFormat:PKL(@"Неровных строк в файле — %@"), Count(_table->source->irregular)];
        _info.toolTip = PKL(@"Число полей отличается от наиболее частого. Длина этих записей сохранится.");
    } else {
        _info.stringValue = @"";
        _info.toolTip = nil;
    }
    _info.textColor = (!_message.length && _table->source->malformed) ? NSColor.systemOrangeColor : Quiet();
}
- (void)status:(NSString *)message {
    _message = message;
    auto epoch = ++_statusEpoch;
    [self refreshStatus];
    __weak PKEditor *weak = self;
    Later(3.2, ^{
        PKEditor *s = weak;
        if (s && epoch == s->_statusEpoch) {
            s->_message = nil;
            [s refreshStatus];
            [s gridSelectionChanged];
        }
    });
}
// A search can finish between two keystrokes. Do not let it move focus,
// replace the draft or commit only a prefix of what the user typed.
- (void)publishRows {
    _pendingRows = YES;
    if (_grid.editing || _editingBar || _waitingFind || _closing)
        return;
    _pendingRows = NO;
    [_grid setResults:_results filter:_filter.selected within:_quickRows];
    [self updateFindButtons];
    [self refreshStatus];
}
- (void)publishWhenIdle {
    if (!_pendingRows)
        return;
    __weak PKEditor *weak = self;
    Main(^{
        PKEditor *s = weak;
        if (s && s->_pendingRows)
            [s publishRows];
    });
}
- (void)editingStateChanged {
    BOOL active = _editingBar || _grid.editing;
    if (_expand.hidden == active)
        return;
    _expand.hidden = active;
    _confirmDraft.hidden = _discardDraft.hidden = !active;
    _root.needsLayout = YES;
    [self refreshStatus];
}
- (void)discardDraft:(id)sender {
    if (_editingBar) {
        _editingBar = NO;
        [_grid mirrorDraft:nil];
        [_value abortEditing];
    }
    [_grid finishEditing:NO];
    [self editingStateChanged];
    [self publishWhenIdle];
    [self focusGrid];
    [self gridSelectionChanged];
}
- (void)confirmDraft:(id)sender {
    [self commitControls];
    [self focusGrid];
    [self gridSelectionChanged];
}
- (void)showDraft:(NSString *)draft {
    [self editingStateChanged];
    if (!draft) {
        [self publishWhenIdle];
        [self gridSelectionChanged];
        return;
    }
    if (!_editingBar)
        _value.stringValue = DisplayValue(draft);
}
- (void)gridSelectionChanged {
    if (!_table)
        return;
    _frequencies.enabled = !_busy;
    _value.enabled = _grid.rowCount > 0 && !_busy;
    _expand.enabled = _value.enabled;
    _sort.enabled = _value.enabled;
    _quickTool.enabled = _bulk.enabled = !_busy;
    BOOL sorted = _table->sortColumn == _grid.selection.col;
    _sort.selected = sorted;
    _sort.glyph = sorted ? (_table->ascending ? @"arrow.down" : @"arrow.up") : @"arrow.up.arrow.down";
    _sort.toolTip =
        sorted && _table->ascending ? PKL(@"Сортировать по убыванию") : PKL(@"Сортировать по возрастанию");
    _sort.accessibilityLabel = _sort.toolTip;
    if (!_grid.rowCount) {
        _address.stringValue = @"";
        _value.stringValue = @"";
        [self updateFindButtons];
        return;
    }
    Selection s = _grid.selection;
    Id r = [_grid physical:s.row], c = s.col;
    if (r >= _table->height() || c >= _table->width())
        return;
    if (!_address.currentEditor)
        _address.stringValue = [NSString stringWithFormat:@"%@%u", NSStr(columnName(c)), r + (_header ? 0 : 1)];
    if (!_editingBar && !_grid.editing) {
        Reader rd(*_table);
        View value = rd.one(r, c).value_or(View{});
        BOOL longText = value.size() > 8192;
        if (longText)
            value = preview(value, 4096);
        NSString *text = NSStr(value), *nice = DisplayValue(text);
        _value.stringValue = longText ? [nice stringByAppendingString:@"…"] : nice;
        _value.editable = !longText && [nice isEqualToString:text];
        _value.selectable = YES;
        _value.toolTip = _value.editable ? PKL(@"Редактировать значение")
                                         : PKL(@"Откройте редактор ячейки справа для многострочного текста");
    }
    [self updateFindButtons];
    [self refreshStatus];
    if (s.count() > 1) {
        NSString *msg = [NSString stringWithFormat:PKL(@"Ячеек — %@"), Count(s.count())];
        _info.stringValue = msg;
        _info.toolTip = msg;
        if (s.count() <= 8000 && !_table->source->malformed && _table->width() <= 4096) {
            Reader rd(*_table);
            double sum = 0;
            uint64_t nums = 0;
            for (Id i = s.top(); i <= s.bottom(); ++i) {
                rd.select([_grid physical:i]);
                for (Id j = s.left(); j <= s.right(); ++j) {
                    auto v = rd.value(j);
                    double d;
                    if (number(v, d)) {
                        sum += d;
                        ++nums;
                    }
                }
            }
            if (nums && std::isfinite(sum)) {
                _info.stringValue = [[NSString stringWithFormat:PKL(@"%@   ·   Сумма %.12g"), msg, sum]
                    stringByReplacingOccurrencesOfString:@"."
                                              withString:@","];
                _info.toolTip = [[NSString stringWithFormat:PKL(@"%@   ·   Чисел %@   ·   Среднее %.12g"),
                                                            _info.stringValue, Count(nums), sum / nums]
                    stringByReplacingOccurrencesOfString:@"."
                                              withString:@","];
            }
        }
    }
}
- (void)goTo:(id)sender {
    [self commitControls];
    [self.window makeFirstResponder:_address];
    [_address selectText:nil];
}
- (void)navigate {
    if (!_table)
        return;
    NSString *s = [[_address.stringValue
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] uppercaseString];
    NSString *a = @"АВСЕНКМОРТХУ", *b = @"ABCEHKMOPTXY";
    for (NSUInteger i = 0; i < a.length; i++)
        s = [s stringByReplacingOccurrencesOfString:[a substringWithRange:NSMakeRange(i, 1)]
                                         withString:[b substringWithRange:NSMakeRange(i, 1)]];
    NSScanner *scan = [NSScanner scannerWithString:s];
    NSString *letters = nil;
    [scan scanCharactersFromSet:NSCharacterSet.letterCharacterSet intoString:&letters];
    long long line = 0;
    BOOL hasNumber = [scan scanLongLong:&line];
    auto col = letters.length ? columnIndex(UTF(letters)) : std::optional<Id>(_grid.selection.col);
    if (!hasNumber && letters.length)
        line = [_grid physical:_grid.selection.row] + (_header ? 0 : 1);
    [self focusGrid];
    if (!scan.isAtEnd || !col || *col >= _table->width() || line <= 0 ||
        line > _table->height() - (_header ? 1 : 0)) {
        NSBeep();
        [self gridSelectionChanged];
        [self status:PKL(@"Введите адрес вроде C24 или номер строки")];
        return;
    }
    Id row = Id(line - (_header ? 0 : 1));
    if ([_grid display:row] == none) {
        [self clearFilters:nil];
    }
    [_grid selectPhysical:row column:*col];
    [self refreshStatus];
}
- (void)finishValue {
    if (!_editingBar)
        return;
    _editingBar = NO;
    [_grid mirrorDraft:nil];
    [self editingStateChanged];
    NSString *text = _value.currentEditor ? _value.currentEditor.string : _value.stringValue;
    if (![text isEqualToString:_originalValue])
        [self editValue:text row:_barRow col:_barCol];
    [self publishWhenIdle];
}
- (void)controlTextDidBeginEditing:(NSNotification *)n {
    if (n.object == _search)
        [self activateFind:_replaceMode];
    if (n.object == _value) {
        _editingBar = YES;
        [self editingStateChanged];
        _barRow = [_grid physical:_grid.selection.row];
        _barCol = _grid.selection.col;
        _originalValue = NSStr(_table->cell(_barRow, _barCol));
    }
    if ([n.object isKindOfClass:NSTextField.class]) {
        NSTextView *ed = (NSTextView *)[(NSTextField *)n.object currentEditor];
        ed.automaticQuoteSubstitutionEnabled = NO;
        ed.automaticDashSubstitutionEnabled = NO;
        ed.automaticTextReplacementEnabled = NO;
        ed.automaticSpellingCorrectionEnabled = NO;
        ed.continuousSpellCheckingEnabled = NO;
    }
}
- (void)controlTextDidEndEditing:(NSNotification *)n {
    if (n.object == _value)
        [self finishValue];
    if (n.object == _address && !_closing)
        [self gridSelectionChanged];
}
- (void)controlTextDidChange:(NSNotification *)n {
    if (n.object == _value && _editingBar)
        [_grid mirrorDraft:_value.currentEditor.string ?: _value.stringValue];
    if (n.object == _search && !_suppressSearch) {
        [self activateFind:_replaceMode];
        [self refreshFind:YES];
    }
}
- (BOOL)control:(NSControl *)v textView:(NSTextView *)textView doCommandBySelector:(SEL)action {
    if (action == @selector(cancelOperation:)) {
        if (v == _search || v == _newText)
            [self closeFind:nil];
        else if (v == _value)
            [self discardDraft:nil];
        else {
            [self focusGrid];
            [self gridSelectionChanged];
        }
        return YES;
    }
    if (action == @selector(insertNewline:)) {
        if (v == _address)
            [self navigate];
        else if (v == _value) {
            int step = (NSApp.currentEvent.modifierFlags & NSEventModifierFlagShift) ? -1 : 1;
            [self finishValue];
            [self focusGrid];
            [_grid moveByRows:step columns:0 extend:NO];
        } else if (v == _search) {
            if (NSApp.currentEvent.modifierFlags & NSEventModifierFlagShift)
                [self previousMatch:nil];
            else
                [self nextMatch:nil];
        } else if (v == _newText)
            [self replaceOne:nil];
        else
            return NO;
        return YES;
    }
    if ((action == @selector(insertTab:) || action == @selector(insertBacktab:)) && v == _value) {
        [self finishValue];
        [self focusGrid];
        [_grid moveByRows:0 columns:action == @selector(insertTab:) ? 1 : -1 extend:NO];
        return YES;
    }
    return NO;
}
- (void)changeHeader:(id)sender {
    if (!_table || _table->height() < 2 || _busy)
        return;
    [self commitControls];
    Id prev = [_grid physical:_grid.selection.row];
    Id col = _grid.selection.col;
    _header = !_header;
    [self presentTable:_table
                 reset:NO
             selection:Selection::cell(prev != none && prev > 0 ? prev - (_header ? 1 : 0) : 0, col)];
    [_grid fitAll];
    [self focusGrid];
}
- (void)fitColumns:(id)sender {
    [_grid fitAll];
}
- (void)gridZoomChanged {
    _zoom.title = [NSString stringWithFormat:@"%.0f%%", _grid.zoom * 100];
    _zoom.accessibilityValue = _zoom.title;
}
- (void)chooseZoom:(id)sender {
    _grid.zoom = [sender tag] * .01;
}
- (void)showZoom:(id)sender {
    NSMenu *m = [NSMenu new];
    for (int z : {70, 80, 90, 100, 110, 125, 150, 175, 200}) {
        auto item = Item([NSString stringWithFormat:@"%d%%", z], @selector(chooseZoom:), @"", self);
        item.tag = z;
        item.state = lround(_grid.zoom * 100) == z ? NSControlStateValueOn : NSControlStateValueOff;
        [m addItem:item];
    }
    [m popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, 0) inView:_zoom];
}
- (void)zoomIn:(id)sender {
    _grid.zoom += .1;
}
- (void)zoomOut:(id)sender {
    _grid.zoom -= .1;
}
- (void)zoomReset:(id)sender {
    _grid.zoom = 1;
}

- (Cancel)begin:(NSString *)title {
    if (_task)
        _task->store(true);
    _task = std::make_shared<std::atomic_bool>(false);
    _busy = YES;
    _grid.locked = YES;
    _value.enabled = NO;
    _progressText.stringValue = title;
    [self updateUndo];
    auto token = _task;
    __weak PKEditor *weak = self;
    void (^show)(void) = ^{
        PKEditor *s = weak;
        if (!s || s->_task != token || s->_closing)
            return;
        s->_cover.hidden = NO;
        [s->_wheel startAnimation:nil];
        [s.window makeFirstResponder:s->_cancel];
    };
    if (!_table)
        show();
    else
        Later(.14, show);
    return token;
}
- (BOOL)end:(Cancel)token {
    if (_task != token || _closing)
        return NO;
    _task.reset();
    _busy = NO;
    _grid.locked = NO;
    _value.enabled = _grid.rowCount > 0;
    _cover.hidden = YES;
    [_wheel stopAnimation:nil];
    [self updateUndo];
    [self focusGrid];
    return YES;
}
- (void)cancelJob:(id)sender {
    if (_task)
        _task->store(true);
    _progressText.stringValue = PKL(@"Отмена…");
}
- (void)newDocument {
    _table = std::make_shared<Table>(Table::blank());
    _saved = _table;
    [self presentTable:_table reset:YES selection:{}];
    [self focusGrid];
    [_coordinator ready:self];
}
- (void)start:(NSURL *)url options:(Options)options sample:(BOOL)sample {
    if (_busy || !url)
        return;
    [self commitControls];
    NSURL *file = url.URLByResolvingSymlinksInPath;
    bool initial = !_table;
    if (initial) {
        _fileURL = file;
        _sample = sample;
        self.window.title = file.lastPathComponent;
    }
    auto token = [self begin:PKL(@"Открываю таблицу…")];
    string path = file.fileSystemRepresentation;
    Worker(^{
        try {
            Snapshot data = std::make_shared<Table>(load(path, options, token));
            Main(^{
                if (![self end:token])
                    return;
                if (token->load()) {
                    if (initial)
                        [self close];
                    return;
                }
                self->_fileURL = file;
                self->_sample = sample;
                self->_stamp = data->source->stamp;
                self->_recentBytes = data->source->fileBytes;
                self->_saved = data;
                self->_header = data->source->header;
                self->_undo.clear();
                self->_redo.clear();
                BOOL logSample = sample && [file.lastPathComponent isEqual:PKL(@"Журнал.csv")];
                [self presentTable:data reset:YES selection:logSample ? Selection::cell(4, 3) : Selection{}];
                if (logSample)
                    [self status:PKL(@"Введите число или нажмите стрелку в заголовке")];
                if (!sample)
                    [self.coordinator rememberURL:file];
                [self focusGrid];
                [self.coordinator ready:self];
                if (data->source->malformed)
                    [self status:PKL(@"Проверьте кавычки последней записи")];
            });
        } catch (const Cancelled&) {
            Main(^{
                if ([self end:token]) {
                    if (initial)
                        [self close];
                }
            });
        } catch (const std::exception& e) {
            NSString *why = NSStr(e.what());
            Main(^{
                if (![self end:token])
                    return;
                NSAlert *a = [NSAlert new];
                a.messageText = PKL(@"Не удалось открыть таблицу");
                a.informativeText = why;
                [a addButtonWithTitle:PKL(@"Выбрать формат…")];
                [a addButtonWithTitle:PKL(@"Закрыть")];
                [a beginSheetModalForWindow:self.window
                          completionHandler:^(NSModalResponse r) {
                              if (r == NSAlertFirstButtonReturn)
                                  [self reopenFile:nil];
                              else if (initial)
                                  [self close];
                          }];
            });
        }
    });
}
- (void)presentTable:(Snapshot)table reset:(BOOL)reset selection:(Selection)selection {
    [self presentTable:std::move(table) reset:reset selection:selection keepLeadingColumns:NO];
}
- (void)presentTable:(Snapshot)table
                 reset:(BOOL)reset
             selection:(Selection)selection
    keepLeadingColumns:(BOOL)append {
    if (_pendingFind)
        _pendingFind->store(true);
    _pendingFind.reset();
    _results.reset();
    _waitingFind = NO;
    ++_searchVersion;
    _pendingRows = NO;
    BOOL keep =
        !reset && _table && table && (append || _table->width() == table->width()) && _grid.header == _header;
    if (!keep)
        _columnFilters.clear();
    else if (append)
        _columnFilters.erase(_columnFilters.lower_bound(table->width()), _columnFilters.end());
    if (!keep || _table->height() != table->height() || _table->sortColumn != table->sortColumn ||
        _table->ascending != table->ascending)
        _fixedRows.reset();
    _quickRows.reset();
    [_quickPopover close];
    _quickPopover = nil;
    [self updateQuickState];
    _table = std::move(table);
    _header = _header && _table->height() > 1;
    [_grid install:_table header:_header resetWidths:reset];
    [_grid select:selection reveal:NO];
    _needsScope = YES;
    if (_isFind)
        [self scopeOptions];
    [self refresh];
    if (!_columnFilters.empty() || _fixedRows)
        [self reapplyFilters];
    else if (_isFind && _search.stringValue.length)
        [self refreshFind:NO];
}
- (void)trimHistory {
    // Deques grow from the front (oldest/farthest) to the back (next action).
    while (_undo.size() > _historyLimit)
        _undo.pop_front();
    while (_undo.size() + _redo.size() > _historyLimit)
        _redo.pop_front();
}
- (void)applyHistoryLimit {
    _historyLimit = PKHistoryLimit();
    [self trimHistory];
    [self updateUndo];
}
- (void)recordCurrent:(NSString *)name {
    Selection before = _grid.selection;
    if (_grid.filtered && _grid.rowCount) {
        before.row = [_grid physical:before.row] - (_header ? 1 : 0);
        before.endRow = [_grid physical:before.endRow] - (_header ? 1 : 0);
    }
    _undo.push_back({_table, before, bool(_header), UTF(name)});
    _redo.clear();
    [self trimHistory];
    // Broad replacements and large sorts can each own a new backing store.
    // Trim older revisions by shared-source memory, while always retaining the last step.
    size_t bytesHeld = 0;
    const Source *last = nullptr;
    for (size_t retained = 1; retained <= _undo.size(); ++retained) {
        auto& current = (_undo.end() - retained)->table;
        if (current->source.get() != last) {
            bytesHeld += current->estimateBytes();
            last = current->source.get();
        }
        if (!current->rows.identity() && current->sortColumn != none)
            bytesHeld += sizeof(Id) * current->height();
        if (bytesHeld > 512ull * 1024 * 1024 && retained > 1) {
            while (_undo.size() >= retained)
                _undo.pop_front();
            break;
        }
    }
}
- (void)apply:(Snapshot)model action:(NSString *)name select:(Selection)selection {
    [self apply:std::move(model) action:name select:selection appendColumns:NO];
}
- (void)apply:(Snapshot)model action:(NSString *)name select:(Selection)selection appendColumns:(BOOL)append {
    if (!_table || !model || model == _table)
        return;
    [self recordCurrent:name];
    _undo.back().preserveLeadingColumns = append;
    [self presentTable:std::move(model) reset:NO selection:selection keepLeadingColumns:append];
}
- (void)mutate:(NSString *)name select:(Selection)selection change:(std::function<void(Table&)>)fn {
    if (!_table || _busy)
        return;
    try {
        auto fresh = std::make_shared<Table>(*_table);
        fn(*fresh);
        [self apply:fresh action:name select:selection];
    } catch (const std::exception& e) {
        Alert(self.window, PKL(@"Не удалось изменить таблицу"), NSStr(e.what()));
    }
}
- (void)asyncChange:(NSString *)action
             select:(Selection)sel
              build:(std::function<Table(const Table&, const Cancel&)>)fn {
    if (!_table || _busy)
        return;
    Snapshot before = _table;
    auto token = [self begin:PKL(action)];
    Worker(^{
        try {
            Snapshot fresh = std::make_shared<Table>(fn(*before, token));
            Main(^{
                if ([self end:token] && !token->load() && self->_table == before) {
                    [self apply:fresh action:action select:sel];
                    [self focusGrid];
                    [self.grid select:self.grid.selection reveal:YES];
                }
            });
        } catch (const Cancelled&) {
            Main(^{
                [self end:token];
            });
        } catch (const std::exception& e) {
            NSString *msg = NSStr(e.what());
            Main(^{
                if ([self end:token])
                    Alert(self.window, PKL(@"Не удалось изменить таблицу"), msg);
            });
        }
    });
}
- (void)history:(BOOL)undo {
    if (_busy || !_table)
        return;
    if ([self.window.firstResponder isKindOfClass:NSTextView.class]) {
        NSUndoManager *mgr = [(NSTextView *)self.window.firstResponder undoManager];
        if (undo && mgr.canUndo) {
            [mgr undo];
            return;
        }
        if (!undo && mgr.canRedo) {
            [mgr redo];
            return;
        }
        if (_search.currentEditor || _newText.currentEditor || _grid.editing || _editingBar) {
            NSBeep();
            return;
        }
    }
    auto& from = undo ? _undo : _redo;
    auto& to = undo ? _redo : _undo;
    if (from.empty())
        return;
    Revision rev = std::move(from.back());
    from.pop_back();
    auto before = _grid.selection;
    if (_grid.filtered && _grid.rowCount) {
        before.row = [_grid physical:before.row] - (_header ? 1 : 0);
        before.endRow = [_grid physical:before.endRow] - (_header ? 1 : 0);
    }
    to.push_back({_table, before, bool(_header), rev.action, rev.preserveLeadingColumns});
    _header = rev.header;
    [self presentTable:rev.table reset:NO selection:rev.selection keepLeadingColumns:rev.preserveLeadingColumns];
    [_grid select:rev.selection reveal:rev.selection.count() == 1];
    [self focusGrid];
    [self status:[NSString stringWithFormat:PKL(@"%@ «%@»"), undo ? PKL(@"Отменено") : PKL(@"Повторено"),
                                            PKL(NSStr(rev.action))]];
}
- (void)undoChange:(id)sender {
    if (sender == _undoTool) {
        [self commitControls];
        [self focusGrid];
    }
    [self history:YES];
}
- (void)redoChange:(id)sender {
    if (sender == _redoTool) {
        [self commitControls];
        [self focusGrid];
    }
    [self history:NO];
}

- (void)editValue:(NSString *)value row:(Id)r col:(Id)c {
    if (!_table || _busy || r >= _table->height() || c >= _table->width())
        return;
    string newValue = UTF(value);
    if (_table->cell(r, c) == newValue)
        return;
    try {
        auto fresh = std::make_shared<Table>(*_table);
        // Only one visible cell changed. The other filters and all other rows
        // are still valid. Keep immutable views used by outstanding searches.
        std::shared_ptr<Results> narrowed;
        if (_quickRows && _columnFilters.contains(c) && !(_header && r == 0)) {
            auto& criterion = _columnFilters.at(c);
            const bool keep = criterion.op == "in" ? criterion.choices.contains(newValue)
                                                   : studio::conditionTest(criterion)(newValue);
            if (!keep) {
                auto& rows = _quickRows->rows;
                auto it = std::lower_bound(rows.begin(), rows.end(), r);
                if (it != rows.end() && *it == r) {
                    narrowed = std::make_shared<Results>();
                    narrowed->rows.reserve(rows.size() - 1);
                    narrowed->rows.insert(narrowed->rows.end(), rows.begin(), it);
                    narrowed->rows.insert(narrowed->rows.end(), it + 1, rows.end());
                }
            }
        }
        fresh->put(r, c, std::move(newValue));
        [self recordCurrent:PKAction(@"Изменение ячейки")];
        _table = fresh;
        if (_header && r == 0)
            _needsScope = YES;
        [_grid updateCellIn:_table row:r column:c];
        self.window.documentEdited = self.dirty;
        [self updateUndo];
        [self gridSelectionChanged];
        if (narrowed) {
            _quickRows = std::move(narrowed);
            _pendingRows = YES;
            [self publishWhenIdle];
        }
        if (_isFind) {
            if (_needsScope)
                [self scopeOptions];
            [self refreshFind:NO];
        }
    } catch (const std::exception& e) {
        Alert(self.window, PKL(@"Не удалось изменить ячейку"), NSStr(e.what()));
    }
}
- (void)requestClose:(void (^)(BOOL))handler {
    [self commitControls];
    if (_saving) {
        [self status:PKL(@"Дождитесь сохранения")];
        handler(NO);
        return;
    }
    if (!self.dirty) {
        handler(YES);
        return;
    }
    auto a = [NSAlert new];
    a.messageText = [NSString stringWithFormat:PKL(@"Сохранить изменения в «%@»?"), self.window.title];
    a.informativeText = PKL(@"Несохранённые изменения будут потеряны.");
    [a addButtonWithTitle:PKL(@"Сохранить")];
    [a addButtonWithTitle:PKL(@"Отмена")];
    auto discard = [a addButtonWithTitle:PKL(@"Не сохранять")];
    discard.hasDestructiveAction = YES;
    [a beginSheetModalForWindow:self.window
              completionHandler:^(NSModalResponse r) {
                  if (r == NSAlertFirstButtonReturn)
                      [self closeAfterSaving:[handler](bool closed) { handler(closed); }];
                  else
                      handler(r == NSAlertThirdButtonReturn);
              }];
}
- (BOOL)windowShouldClose:(NSWindow *)window {
    [self commitControls];
    if (_saving) {
        NSBeep();
        return NO;
    }
    if (!self.dirty)
        return YES;
    if (_busy) {
        [self cancelJob:nil];
        return NO;
    }
    __weak PKEditor *weak = self;
    [self requestClose:^(BOOL ok) {
        if (ok)
            [weak close];
    }];
    return NO;
}
- (void)windowWillClose:(NSNotification *)n {
    _closing = YES;
    [_quickPopover close];
    _quickPopover = nil;
    if (_task)
        _task->store(true);
    if (_pendingFind)
        _pendingFind->store(true);
    _afterSave = {};
    [_coordinator closed:self];
}
- (void)windowDidBecomeKey:(NSNotification *)n {
    [_grid setNeedsDisplay:YES];
}
@end
