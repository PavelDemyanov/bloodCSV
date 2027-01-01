#import "Editor.h"
using namespace pk;
using namespace pk::studio;

namespace {
using Filters = std::map<Id, Condition>;
static std::shared_ptr<const Results> filtered(const Table& table, bool header, const Filters& filters,
                                               std::shared_ptr<const Results> subset, const Cancel& cancel,
                                               Id except = none) {
    Rule rule;
    for (auto& [c, test] : filters)
        if (c != except)
            rule.conditions.push_back(test);
    if (rule.conditions.empty())
        return subset;
    auto result = std::make_shared<Results>();
    result->rows = selectRows(table, Scope{header, 0, none, subset}, rule, cancel);
    return result;
}
static NSString *term(const Condition& c) {
    NSDictionary *names =
        @{@"eq" : @"=", @"ne" : @"≠ ", @"gt" : @"> ", @"lt" : @"< ", @"gte" : @"≥ ", @"lte" : @"≤ "};
    return [(names[NSStr(c.op)] ?: @"") stringByAppendingString:NSStr(c.value)];
}
static NSString *caption(const Condition& f) {
    if (f.op == "in" && f.choices.size() == 1) {
        auto& v = *f.choices.begin();
        return v.empty() ? PKL(@"= (пусто)") : [@"= " stringByAppendingString:DisplayValue(NSStr(preview(v, 90)))];
    }
    if (f.op == "in")
        return [NSString stringWithFormat:PKL(@"выбрано %@"), Count(f.choices.size())];
    if (f.op == "empty")
        return PKL(@"пустые");
    if (f.op == "full")
        return PKL(@"непустые");
    if (f.op == "contains")
        return [NSString stringWithFormat:PKL(@"содержит «%@»"), DisplayValue(NSStr(preview(f.value, 90)))];
    return term(f);
}
static void add(NSView *parent, NSView *child, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    child.frame = NSMakeRect(x, y, w, h);
    [parent addSubview:child];
}
} // namespace
// One real button for the whole value + count, not a row of inert text.
// The checkbox beside it never commits the filter by accident.
@interface PKFilterOption : NSButton
@property (nonatomic, copy) NSString *countText;
@property (nonatomic) BOOL blank;
@end
@implementation PKFilterOption {
    BOOL _hover;
    NSTrackingArea *_area;
}
- (void)updateTrackingAreas {
    if (_area)
        [self removeTrackingArea:_area];
    _area = [[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingMouseEnteredAndExited | NSTrackingInVisibleRect | NSTrackingActiveInActiveApp
               owner:self
            userInfo:nil];
    [self addTrackingArea:_area];
    [super updateTrackingAreas];
}
- (void)resetCursorRects {
    [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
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
    bool selected = self.cell.backgroundStyle == NSBackgroundStyleEmphasized;
    NSColor *color = selected ? NSColor.alternateSelectedControlTextColor : Ink();
    NSColor *soft = selected ? color : Quiet();
    if (self.highlighted || _hover)
        FillRound(self.bounds, 6, [Accent() colorWithAlphaComponent:self.highlighted ? .22 : .11]);
    CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds);
    DrawText(self.title, NSMakeRect(5, 0, width - 82, height), Font(12.5), _blank ? soft : color);
    DrawText(_countText, NSMakeRect(width - 75, 0, 69, height), Digits(11.5, NSFontWeightMedium), soft,
             NSTextAlignmentRight);
}
@end

@interface PKFilterList : NSTableView
@property (nonatomic, copy) void (^performKey)(unsigned short);
@end
@implementation PKFilterList
- (void)keyDown:(NSEvent *)e {
    switch (e.keyCode) {
    case kVK_Space:
    case kVK_Return:
    case kVK_ANSI_KeypadEnter:
    case kVK_Escape:
        if (_performKey) {
            _performKey(e.keyCode);
            return;
        }
        break;
    }
    [super keyDown:e];
}
@end
@interface PKQuickFilter : NSViewController <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate>
@property (nonatomic, weak) PKEditor *owner;
@property (nonatomic, weak) NSPopover *popover;
@property (nonatomic) Id column;
@property (nonatomic) BOOL header;
@property (nonatomic) Snapshot table;
@property (nonatomic) Filters filters;
@property (nonatomic) Query findQuery;
@property (nonatomic) std::shared_ptr<const Results> subset;
@end

@implementation PKQuickFilter {
    NSSearchField *_search;
    NSTableView *_list;
    NSTextField *_notice;
    PKTool *_apply, *_reset;
    std::shared_ptr<const Distribution> _values, _listed;
    Fields _shown;
    Cancel _load, _match;
    std::set<string, std::less<>> _checked;
    BOOL _edited, _marked;
    std::shared_ptr<const Results> _available;
    Id _checkedRows, _matchCount;
    NSString *_validation;
}
- (void)loadView {
    auto root = [[PKFlipped alloc] initWithFrame:NSMakeRect(0, 0, 302, 354)];
    self.view = root;
    const auto it = _filters.find(_column);
    BOOL active = it != _filters.end();
    auto name = NSStr(columnName(_column));
    if (_header) {
        Reader rd(*_table);
        auto h = rd.one(0, _column).value_or(View{});
        if (!h.empty())
            name = [NSString stringWithFormat:@"%@   %@", name, DisplayValue(NSStr(preview(h, 200)))];
    }
    auto title = Label(name, 13, NSFontWeightSemibold, Ink());
    title.toolTip = name;
    title.lineBreakMode = NSLineBreakByTruncatingTail;
    add(root, title, 15, 16, 197, 19);
    for (int i = 0; i < 2; ++i) {
        auto sort =
            Tool(i ? @"arrow.down" : @"arrow.up", @"",
                 i ? PKL(@"Сортировать по убыванию") : PKL(@"Сортировать по возрастанию"), self, @selector(sort:));
        sort.tag = i;
        sort.selected = _column == _table->sortColumn && _table->ascending == !i;
        add(root, sort, 218 + i * 36, 9, 33, 30);
    }
    _search = [NSSearchField new];
    _search.placeholderString = PKL(@"Текст или условие, например > 10");
    _search.font = Font(12);
    _search.toolTip =
        PKL(@"Поиск по части текста. Для сравнения введите =, ≠, >, <, ≥ или ≤ и значение. Нажмите Return.");
    _search.delegate = self;
    _search.accessibilityLabel = PKL(@"Отфильтровать значения");
    _search.sendsSearchStringImmediately = YES;
    _search.focusRingType = NSFocusRingTypeNone;
    if (active) {
        _search.stringValue = term(it->second);
        _checked = it->second.choices;
    }
    add(root, _search, 12, 47, 278, 28);
    auto empty = Tool(nil, PKL(@"Пустые"), PKL(@"Показать пустые ячейки и пробелы"), self, @selector(blanks:));
    auto full = Tool(nil, PKL(@"Непустые"), PKL(@"Показать заполненные ячейки"), self, @selector(blanks:));
    empty.textSize = full.textSize = 12;
    empty.selected = active && it->second.op == "empty";
    full.selected = active && it->second.op == "full";
    full.tag = 1;
    add(root, empty, 10, 82, 73, 25);
    add(root, full, 86, 82, 88, 25);
    _reset = Tool(nil, PKL(@"Сбросить"), PKL(@"Снять фильтр этого столбца"), self, @selector(reset:));
    _reset.textSize = 12;
    _reset.enabled = active;
    add(root, _reset, 203, 82, 89, 25);
    add(root, Divider(), 12, 114, 278, 1);
    auto scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(9, 120, 284, 150)];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.drawsBackground = NO;
    auto list = [[PKFilterList alloc] initWithFrame:scroll.contentView.bounds];
    __weak PKQuickFilter *keys = self;
    list.performKey = ^(unsigned short code) {
        [keys keyPressed:code];
    };
    _list = list;
    _list.style = NSTableViewStylePlain;
    _list.backgroundColor = NSColor.clearColor;
    _list.headerView = nil;
    _list.rowHeight = 30;
    _list.intercellSpacing = NSZeroSize;
    _list.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    auto col = [[NSTableColumn alloc] initWithIdentifier:@"value"];
    col.width = NSWidth(scroll.contentView.bounds);
    [_list addTableColumn:col];
    _list.dataSource = self;
    _list.delegate = self;
    _list.target = self;
    _list.action = @selector(choose:);
    _list.accessibilityLabel = PKL(@"Значения столбца");
    scroll.documentView = _list;
    [root addSubview:scroll];
    _notice = Label(PKL(@"Подсчёт значений…"), 11.5, NSFontWeightRegular, Quiet());
    _notice.lineBreakMode = NSLineBreakByTruncatingTail;
    _notice.identifier = @"filterCount";
    add(root, _notice, 15, 278, 272, 18);
    add(root, Divider(), 12, 300, 278, 1);
    auto cancel = Tool(nil, PKL(@"Отмена"), PKL(@"Закрыть без изменений  Esc"), self, @selector(cancelOperation:));
    add(root, cancel, 9, 311, 86, 31);
    _apply =
        Tool(nil, PKL(@"Применить"), PKL(@"Применить условие или выбранные значения  ↩"), self, @selector(apply:));
    _apply.primary = YES;
    _apply.accessibilityHelp =
        PKL(@"Return применяет фильтр. В списке нажмите пробел для выбора нескольких значений.");
    add(root, _apply, 131, 311, 159, 31);
    [self updateButton];
    auto job = _load = std::make_shared<std::atomic_bool>();
    Snapshot t = _table;
    auto filters = _filters;
    auto subset = _subset;
    auto findQuery = _findQuery;
    Id c = _column;
    bool header = _header;
    __weak PKQuickFilter *weak = self;
    Worker(^{
        try {
            auto rows = filtered(*t, header, filters, subset, job, c);
            if (!findQuery.text.empty()) {
                // Editing an existing condition must allow additional values
                // without undoing an independent "only search matches" scope.
                auto found = search(*t, findQuery, job, rows ? &rows->rows : nullptr);
                auto matches = std::make_shared<Results>();
                matches->rows = std::move(found.rows);
                rows = std::move(matches);
            }
            ValueFilter mode;
            if (filters.contains(c) && !filters.at(c).choices.empty())
                mode.selected = &filters.at(c).choices;
            auto d = std::make_shared<Distribution>(
                distribution(*t, c, header, job, rows ? &rows->rows : nullptr, &mode));
            Id checkedRows = 0;
            if (mode.selected) {
                for (auto& entry : d->items) {
                    if (!mode.selected->contains(entry.text))
                        break;
                    checkedRows += entry.count;
                }
            }
            Main(^{
                PKQuickFilter *s = weak;
                if (!s || job->load())
                    return;
                s->_values = s->_listed = d;
                s->_available = rows;
                s->_checkedRows = checkedRows;
                [s refresh];
            });
        } catch (const Cancelled&) {
        } catch (const std::exception& e) {
            NSString *message = NSStr(e.what());
            Main(^{
                PKQuickFilter *s = weak;
                if (s)
                    [s error:message];
            });
        }
    });
}
- (void)viewDidAppear {
    [super viewDidAppear];
    [self.view.window makeFirstResponder:_search];
    [_search selectText:nil];
}
- (void)viewWillDisappear {
    if (_load)
        _load->store(true);
    if (_match)
        _match->store(true);
    [super viewWillDisappear];
}
- (void)error:(NSString *)message {
    _notice.stringValue = _notice.toolTip = message;
    _notice.textColor = NSColor.systemOrangeColor;
}
- (BOOL)applyChecks {
    return !_checked.empty() && (_marked || !_search.stringValue.length);
}
- (void)updateButton {
    const bool checks = self.applyChecks;
    _apply.title =
        checks ? [NSString stringWithFormat:PKL(@"Показать (%@)"), Count(_checked.size())] : PKL(@"Применить");
    _apply.accessibilityLabel = _apply.title;
    _apply.enabled = checks || (_search.stringValue.length && !_validation);
    _list.allowsEmptySelection = YES;
    _reset.enabled = _filters.contains(_column) || _edited || !_checked.empty();
    if (!_values)
        return;
    if (!checks && _validation) {
        [self error:_validation];
        return;
    }
    _notice.textColor = Quiet();
    _notice.toolTip = PKL(@"Return применит условие. В списке ↓ и ↑ перемещают курсор, пробел отмечает значения.");
    if (!checks && !_search.stringValue.length) {
        _notice.stringValue = _values->omitted  ? PKL(@"Список сокращён. Условие проверит все строки.")
                              : !_values->total ? PKL(@"Подходящих строк нет")
                                                : PKL(@"Нажмите значение или отметьте несколько.");
        return;
    }
    Id count = checks ? _checkedRows : _matchCount;
    if (count == none) {
        _notice.stringValue = PKL(@"Подсчёт строк…");
        return;
    }
    _notice.stringValue = [NSString stringWithFormat:PKL(@"%@ из %@"), Rows(count), Count(_values->total)];
    if (_listed && _listed->omitted) {
        _notice.toolTip = PKL(@"Список значений сокращён. Подсчёт и фильтрация учитывают все строки.");
        _notice.stringValue = [_notice.stringValue stringByAppendingString:PKL(@"  ·  список сокращён")];
    }
}
- (void)refresh {
    _matchCount = none;
    _validation = nil;
    [self updateButton];
    if (!_values)
        return;
    if (_match)
        _match->store(true);
    auto job = _match = std::make_shared<std::atomic_bool>();
    string text = UTF(_search.stringValue);
    auto values = _values;
    bool rescan = values->omitted && !text.empty();
    auto c = _column;
    auto available = _available;
    Snapshot table = _table;
    bool header = _header;
    __weak PKQuickFilter *weak = self;
    // Do not leave an old, clickable row under the pointer when the search
    // has changed. Large unique columns are scanned only after typing pauses.
    if (!_shown.empty()) {
        _shown.clear();
        [_list deselectAll:nil];
        [_list reloadData];
    }
    void (^start)() = ^{
        if (job->load())
            return;
        Worker(^{
            try {
                auto listed = values;
                Fields rows;
                Id matches = 0;
                if (text.empty())
                    rows = matchingValues(*values, "", job);
                else {
                    auto test = conditionTest(quickCondition(c, text));
                    if (rescan) {
                        // Test the value before applying the distinct-value
                        // limit. Even the last identifier is then selectable.
                        ValueFilter mode{std::move(test)};
                        listed = std::make_shared<Distribution>(
                            distribution(*table, c, header, job, available ? &available->rows : nullptr, &mode));
                        rows = matchingValues(*listed, "", job);
                        matches = listed->total;
                    } else {
                        for (Id i = 0; i < listed->items.size(); ++i) {
                            if (!(i & 511))
                                poll(job);
                            if (test(listed->items[i].text)) {
                                rows.push_back(i);
                                matches += listed->items[i].count;
                            }
                        }
                    }
                }
                auto results = std::make_shared<Fields>(std::move(rows));
                Main(^{
                    PKQuickFilter *s = weak;
                    if (!s || job->load())
                        return;
                    s->_listed = listed;
                    s->_shown = std::move(*results);
                    s->_matchCount = matches;
                    [s->_list deselectAll:nil];
                    [s->_list reloadData];
                    if (!s->_shown.empty())
                        [s->_list scrollRowToVisible:0];
                    [s updateButton];
                });
            } catch (const Cancelled&) {
            } catch (const std::exception& e) {
                NSString *message = NSStr(e.what());
                Main(^{
                    PKQuickFilter *s = weak;
                    if (!s || job->load())
                        return;
                    s->_validation = message;
                    [s updateButton];
                });
            }
        });
    };
    if (rescan)
        Later(.12, start);
    else
        start();
}
- (void)controlTextDidChange:(NSNotification *)note {
    _edited = YES;
    [self refresh];
}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)action {
    if (action == @selector(cancelOperation:)) {
        [self cancelOperation:nil];
        return YES;
    }
    if (action == @selector(insertNewline:)) {
        [self apply:nil];
        return YES;
    }
    if (action == @selector(moveDown:) && !_shown.empty()) {
        [self.view.window makeFirstResponder:_list];
        [_list selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        return YES;
    }
    return NO;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return _shown.size();
}
- (NSView *)tableView:(NSTableView *)list viewForTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    if (row < 0 || size_t(row) >= _shown.size())
        return nil;
    NSView *cell = [list makeViewWithIdentifier:@"filterRow" owner:self];
    if (!cell) {
        cell = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, col.width, 30)];
        cell.identifier = @"filterRow";
        auto box = Check(@"", self, @selector(check:));
        auto option = [[PKFilterOption alloc] initWithFrame:NSZeroRect];
        option.target = self;
        option.action = @selector(chooseValue:);
        option.bordered = NO;
        option.focusRingType = NSFocusRingTypeExterior;
        option.autoresizingMask = NSViewWidthSizable;
        add(cell, box, 3, 5, 21, 20);
        add(cell, option, 25, 1, col.width - 25, 28);
    }
    auto& e = _listed->items[_shown[row]];
    NSButton *box = (NSButton *)cell.subviews[0];
    PKFilterOption *option = (PKFilterOption *)cell.subviews[1];
    box.tag = _shown[row];
    box.state = _checked.contains(e.text) ? NSControlStateValueOn : NSControlStateValueOff;
    option.tag = row;
    option.title = e.text.empty() ? PKL(@"(пусто)") : DisplayValue(NSStr(preview(e.text, 512)));
    option.countText = Count(e.count);
    option.blank = e.text.empty();
    option.toolTip = [NSString stringWithFormat:PKL(@"Показать только «%@» · %@"), option.title, Rows(e.count)];
    option.accessibilityLabel = option.toolTip;
    box.accessibilityLabel = [NSString stringWithFormat:PKL(@"Отметить «%@»"), option.title];
    option.needsDisplay = YES;
    return cell;
}
- (void)chooseValue:(NSButton *)option {
    [self chooseRow:option.tag];
}
- (void)setChoice:(Id)i checked:(BOOL)checked {
    const auto& entry = _listed->items[i];
    if (checked) {
        if (_checked.insert(entry.text).second)
            _checkedRows += entry.count;
    } else if (_checked.erase(entry.text))
        _checkedRows -= entry.count;
    _marked = _edited = YES;
    [self updateButton];
}
- (void)check:(NSButton *)box {
    if (box.tag >= 0 && size_t(box.tag) < _listed->items.size())
        [self setChoice:box.tag checked:box.state == NSControlStateValueOn];
}
- (void)keyPressed:(unsigned short)code {
    if (code == kVK_Escape) {
        [self cancelOperation:nil];
        return;
    }
    NSInteger row = _list.selectedRow;
    if (row < 0 || size_t(row) >= _shown.size())
        return;
    if (code == kVK_Space) {
        auto& value = _listed->items[_shown[row]].text;
        [self setChoice:_shown[row] checked:!_checked.contains(value)];
        [_list reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:row]
                         columnIndexes:[NSIndexSet indexSetWithIndex:0]];
    } else if (!_checked.empty())
        [self apply:nil];
    else
        [self chooseRow:row];
}
- (void)choose:(id)sender {
    [self chooseRow:_list.clickedRow];
}
- (void)chooseRow:(NSInteger)row {
    if (row < 0 || size_t(row) >= _shown.size())
        return;
    Condition c;
    c.col = _column;
    c.op = "in";
    c.choices.insert(_listed->items[_shown[row]].text);
    [self commit:std::move(c)];
}
- (void)sort:(NSButton *)button {
    auto owner = _owner;
    auto snapshot = _table;
    auto column = _column;
    [_popover close];
    if (!owner || owner.table != snapshot)
        return;
    [owner.grid select:Selection::cell(owner.grid.selection.row, column) reveal:NO];
    if (button.tag)
        [owner sortDescending:nil];
    else
        [owner sortAscending:nil];
}
- (void)reset:(id)sender {
    if (!_filters.contains(_column)) {
        _checked.clear();
        _checkedRows = 0;
        _search.stringValue = @"";
        _marked = _edited = NO;
        [self refresh];
        return;
    }
    Condition c;
    c.col = _column;
    [self commit:std::move(c)];
}
- (void)blanks:(NSButton *)button {
    Condition c;
    c.col = _column;
    c.op = button.tag ? "full" : "empty";
    [self commit:std::move(c)];
}
- (void)apply:(id)sender {
    Condition c;
    c.col = _column;
    if (self.applyChecks) {
        c.op = "in";
        c.choices = _checked;
    } else if (_search.stringValue.length) {
        c = quickCondition(_column, UTF(_search.stringValue));
        try {
            conditionTest(c);
        } catch (const std::exception& e) {
            [self error:NSStr(e.what())];
            return;
        }
    } else
        return;
    [self commit:std::move(c)];
}
- (void)commit:(Condition)c {
    PKEditor *owner = _owner;
    auto snapshot = _table;
    [_popover close];
    if (owner && owner.table == snapshot)
        [owner filterWith:std::move(c)];
}
- (void)cancelOperation:(id)sender {
    [_popover close];
}
@end

@implementation PKEditor (QuickFilter)
- (void)quickFilter:(Id)column anchor:(NSRect)box {
    if (!_table || _busy || column >= _table->width())
        return;
    [self commitControls];
    if (_quickPopover.shown) {
        [_quickPopover close];
        return;
    }
    auto content = [PKQuickFilter new];
    content.owner = self;
    content.column = column;
    content.header = _header;
    content.table = _table;
    content.filters = _columnFilters;
    content.subset = _fixedRows;
    if (_isFind && _filter.selected && _search.stringValue.length) {
        if (_results && !_waitingFind && !_columnFilters.contains(column)) {
            // Search results already include all active filters.
            content.subset = _results;
            content.filters = Filters{};
        } else if (_results || _waitingFind)
            content.findQuery = [self currentQuery];
    }
    _quickPopover = [NSPopover new];
    _quickPopover.contentViewController = content;
    _quickPopover.delegate = self;
    _quickPopover.behavior = NSPopoverBehaviorTransient;
    _quickPopover.animates = NO;
    content.popover = _quickPopover;
    if (NSEqualRects(box, NSZeroRect))
        [_quickPopover showRelativeToRect:_quickTool.bounds ofView:_quickTool preferredEdge:NSRectEdgeMaxY];
    else
        [_quickPopover showRelativeToRect:box ofView:_grid preferredEdge:NSRectEdgeMaxY];
}
- (void)popoverDidClose:(NSNotification *)note {
    if (_quickPopover == note.object)
        _quickPopover = nil;
}
- (void)filterAtRow:(Id)r column:(Id)c {
    if (!_table || _busy || c >= _table->width())
        return;
    Condition test;
    test.col = c;
    if (!_columnFilters.contains(c)) {
        if (r >= _table->height())
            return;
        auto value = _table->cell(r, c);
        if (value.size() > 65536) {
            [self quickFilter:c anchor:NSZeroRect];
            return;
        }
        test.op = "in";
        test.choices.insert(std::move(value));
    }
    [self filterWith:std::move(test)];
}
- (void)filterCurrentColumn:(id)sender {
    [self quickFilter:_grid.selection.col anchor:NSZeroRect];
}
- (void)toggleSort:(id)sender {
    if (_table && _table->sortColumn == _grid.selection.col && _table->ascending)
        [self sortDescending:nil];
    else
        [self sortAscending:nil];
}
- (void)updateQuickState {
    auto marked = [NSMutableIndexSet indexSet];
    NSMutableArray *names = [NSMutableArray array];
    if (_fixedRows)
        [names addObject:PKL(@"Отбор строк")];
    for (auto& [c, f] : _columnFilters) {
        [marked addIndex:c];
        [names addObject:[NSString stringWithFormat:@"%@  %@", NSStr(columnName(c)), caption(f)]];
    }
    _grid.filterColumns = marked;
    _quickTool.selected = _quickRows != nullptr;
    _clearFilters.hidden = !_quickRows;
    NSString *all = [names componentsJoinedByString:@"   ·   "];
    if (names.count < 2 ||
        [all sizeWithAttributes:@{NSFontAttributeName : Font(12, NSFontWeightSemibold)}].width < 245)
        _clearFilters.title = all;
    else
        _clearFilters.title = [NSString stringWithFormat:PKL(@"Фильтры (%lu)"), (unsigned long)names.count];
    _clearFilters.accessibilityLabel = [NSString stringWithFormat:PKL(@"Снять фильтры. %@"), all];
    _clearFilters.toolTip =
        [NSString stringWithFormat:PKL(@"%@\nСнять все фильтры  Esc"), [names componentsJoinedByString:@"\n"]];
    _root.needsLayout = YES;
}
- (void)presentQuickRows:(std::shared_ptr<const Results>)visible {
    _pendingRows = NO;
    _quickRows = visible;
    [self updateQuickState];
    _results.reset();
    [_grid setResults:nullptr filter:NO within:_quickRows];
    [self refreshFind:NO];
    [self gridSelectionChanged];
    [self refreshStatus];
}
- (void)showFilteredRows:(std::shared_ptr<const Results>)rows {
    [self commitControls];
    [self closeFind:nil];
    _columnFilters.clear();
    _fixedRows = rows;
    [self presentQuickRows:std::move(rows)];
    [self focusGrid];
}
- (void)clearFilters:(id)sender {
    if (_busy)
        return;
    [self commitControls];
    if (_isFind && _filter.selected)
        [self closeFind:nil];
    _columnFilters.clear();
    _fixedRows.reset();
    [self presentQuickRows:nullptr];
    [self focusGrid];
}
- (void)filterWith:(Condition)c {
    if (!_table || _busy || c.col >= _table->width())
        return;
    auto next = _columnFilters;
    if (c.op.empty())
        next.erase(c.col);
    else
        next[c.col] = std::move(c);
    [self runFilters:std::move(next)];
}
- (void)reapplyFilters {
    [self runFilters:_columnFilters];
}
- (void)runFilters:(Filters)filters {
    if (!_table || _busy)
        return;
    if (filters.empty()) {
        _columnFilters.clear();
        [self presentQuickRows:_fixedRows];
        return;
    }
    auto snapshot = _table;
    auto subset = _fixedRows;
    bool header = _header;
    auto job = [self begin:PKL(@"Фильтрация…")];
    Worker(^{
        try {
            auto rows = filtered(*snapshot, header, filters, subset, job);
            Main(^{
                if (![self end:job] || self->_table != snapshot)
                    return;
                if (job->load()) {
                    if (!self->_quickRows)
                        [self clearFilters:nil];
                    return;
                }
                self->_columnFilters = filters;
                [self presentQuickRows:rows];
                [self focusGrid];
            });
        } catch (const Cancelled&) {
            Main(^{
                if ([self end:job] && !self->_quickRows)
                    [self clearFilters:nil];
            });
        } catch (const std::exception& e) {
            NSString *message = NSStr(e.what());
            Main(^{
                if ([self end:job]) {
                    if (!self->_quickRows)
                        [self clearFilters:nil];
                    Alert(self.window, PKL(@"Не удалось применить фильтр"), message);
                }
            });
        }
    });
}
@end
