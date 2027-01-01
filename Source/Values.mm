#import "Editor.h"
#include <numeric>
using namespace pk;

static NSString *decimalString(double d) {
    if (!std::isfinite(d))
        return @"—";
    return [[NSString stringWithFormat:@"%.12g", d] stringByReplacingOccurrencesOfString:@"." withString:@","];
}

@interface PKFrequencyCell : NSTableCellView
@property (nonatomic, copy) NSString *caption, *amount, *percent;
@property (nonatomic) CGFloat fraction;
@property (nonatomic) BOOL blank;
@end
@implementation PKFrequencyCell
- (void)setBackgroundStyle:(NSBackgroundStyle)style {
    [super setBackgroundStyle:style];
    self.needsDisplay = YES;
}
- (BOOL)isFlipped {
    return YES;
}
- (void)drawRect:(NSRect)dirty {
    CGFloat w = NSWidth(self.bounds), h = NSHeight(self.bounds);
    BOOL selected = self.backgroundStyle == NSBackgroundStyleEmphasized;
    NSColor *primary = selected ? NSColor.alternateSelectedControlTextColor : Ink();
    NSColor *secondary = selected ? [primary colorWithAlphaComponent:.85] : Quiet();
    DrawText(self.caption, NSMakeRect(11, 0, w - 288, h), Font(13), _blank ? secondary : primary);
    auto track = NSMakeRect(w - 264, floor(h / 2) - 3, 105, 6);
    FillRound(track, 3, [primary colorWithAlphaComponent:.09]);
    track.size.width = std::max<CGFloat>(2, 105 * _fraction);
    FillRound(track, 3, selected ? primary : Accent());
    DrawText(_amount, NSMakeRect(w - 153, 0, 81, h), Digits(12.5, NSFontWeightMedium), primary,
             NSTextAlignmentRight);
    DrawText(_percent, NSMakeRect(w - 70, 0, 59, h), Digits(11.5), secondary, NSTextAlignmentRight);
}
@end

@interface PKValueBrowser : PKFlipped <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate>
- (instancetype)initWithValues:(std::shared_ptr<const Distribution>)values title:(NSString *)title;
- (Id)chosenRow;
- (NSArray<NSString *> *)chosenTexts;
- (NSSearchField *)searchField;
@end

@implementation PKValueBrowser {
    std::shared_ptr<const Distribution> _values;
    std::vector<Id> _visible;
    NSTableView *_list;
    NSSearchField *_search;
    NSTextField *_notice, *_matchCount;
    NSButton *_jump, *_apply, *_merge;
    Cancel _scan;
}
- (instancetype)initWithValues:(std::shared_ptr<const Distribution>)values title:(NSString *)title {
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, 594, 485)]))
        return nil;
    _values = values;
    auto& d = *values;
    auto heading = Label(title, 18, NSFontWeightSemibold);
    heading.frame = NSMakeRect(22, 17, 550, 25);
    heading.toolTip = title;
    [self addSubview:heading];
    NSString *summary = [NSString stringWithFormat:PKL(@"%@   ·   Различных%@ %@   ·   Пустых %@"), Rows(d.total),
                                                   d.omitted ? @" ≥" : @"", Count(d.items.size()), Count(d.empty)];
    if (d.absent)
        summary = [summary stringByAppendingFormat:PKL(@"   ·   Нет поля %@"), Count(d.absent)];
    auto caption = Label(summary, 12.5, NSFontWeightRegular, Quiet());
    caption.frame = NSMakeRect(22, 46, 550, 20);
    [self addSubview:caption];
    caption.toolTip = summary;
    if (d.numbers) {
        NSArray *details = @[
            [NSString stringWithFormat:PKL(@"Чисел %@"), Count(d.numbers)],
            [NSString stringWithFormat:PKL(@"Мин. %@"), decimalString(d.minimum)],
            [NSString stringWithFormat:PKL(@"Макс. %@"), decimalString(d.maximum)],
            [NSString stringWithFormat:PKL(@"Среднее %@"), decimalString(d.sum / d.numbers)],
            [NSString stringWithFormat:PKL(@"Сумма %@"), decimalString(d.sum)]
        ];
        NSString *all = [details componentsJoinedByString:@"   ·   "];
        auto stats = Label(all, 12, NSFontWeightRegular, Quiet());
        if ([all sizeWithAttributes:@{NSFontAttributeName : stats.font}].width > 550) {
            stats.stringValue = [[details subarrayWithRange:NSMakeRange(1, 4)] componentsJoinedByString:@"    "];
            if ([stats.stringValue sizeWithAttributes:@{NSFontAttributeName : stats.font}].width > 550)
                stats.stringValue =
                    [[details subarrayWithRange:NSMakeRange(3, 2)] componentsJoinedByString:@"    "];
        }
        stats.toolTip = all;
        stats.frame = NSMakeRect(22, 66, 550, 20);
        [self addSubview:stats];
    } else {
        auto info = Label(PKL(@"В начале списка — самые частые значения."), 12, NSFontWeightRegular, Quiet());
        info.frame = NSMakeRect(22, 66, 550, 20);
        [self addSubview:info];
    }
    _search = [[NSSearchField alloc] initWithFrame:NSMakeRect(20, 96, 378, 27)];
    _search.placeholderString = PKL(@"Найти среди значений");
    _search.delegate = self;
    _search.sendsSearchStringImmediately = YES;
    [_search setAccessibilityLabel:PKL(@"Поиск по значениям")];
    [self addSubview:_search];
    _matchCount = Label(@"", 12, NSFontWeightMedium, Quiet());
    _matchCount.alignment = NSTextAlignmentRight;
    _matchCount.frame = NSMakeRect(406, 101, 166, 19);
    [self addSubview:_matchCount];

    auto scroller = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 135, 554, 261)];
    scroller.hasVerticalScroller = YES;
    scroller.autohidesScrollers = YES;
    scroller.borderType = NSBezelBorder;
    _list = [[NSTableView alloc] initWithFrame:scroller.contentView.bounds];
    _list.style = NSTableViewStylePlain;
    _list.headerView = nil;
    _list.allowsMultipleSelection = YES;
    _list.usesAlternatingRowBackgroundColors = YES;
    _list.rowHeight = 30;
    _list.intercellSpacing = NSMakeSize(0, 0);
    _list.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    auto col = [[NSTableColumn alloc] initWithIdentifier:@"value"];
    col.title = PKL(@"Значение и число повторений");
    col.minWidth = 400;
    col.width = NSWidth(scroller.contentView.bounds);
    [_list addTableColumn:col];
    _list.dataSource = self;
    _list.delegate = self;
    _list.target = self;
    _list.doubleAction = @selector(filter:);
    [_list setAccessibilityLabel:col.title];
    scroller.documentView = _list;
    [self addSubview:scroller];
    _notice = Label(@"", 11.5, NSFontWeightRegular, Quiet());
    _notice.frame = NSMakeRect(22, 402, 550, 19);
    [self addSubview:_notice];
    auto cancel = Button(PKL(@"Закрыть"), self, @selector(close:));
    cancel.keyEquivalent = @"\e";
    cancel.frame = NSMakeRect(14, 434, 112, 33);
    _merge = Button(PKL(@"Заменить…"), self, @selector(merge:));
    _merge.toolTip = PKL(@"Выделите несколько вариантов с ⌘ или ⇧ и задайте общее написание");
    _merge.frame = NSMakeRect(143, 434, 144, 33);
    [self addSubview:_merge];
    _jump = Button(PKL(@"К строке"), self, @selector(jump:));
    _jump.frame = NSMakeRect(300, 434, 121, 33);
    _apply = Button(PKL(@"Фильтровать"), self, @selector(filter:));
    _apply.frame = NSMakeRect(423, 434, 156, 33);
    _apply.keyEquivalent = @"\r";
    [self addSubview:cancel];
    [self addSubview:_jump];
    [self addSubview:_apply];
    [self refreshList:matchingValues(*values, "")];
    return self;
}
- (void)dealloc {
    if (_scan)
        _scan->store(true);
}
- (NSSearchField *)searchField {
    return _search;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return _visible.size();
}
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    PKFrequencyCell *cell = [tableView makeViewWithIdentifier:@"value" owner:self];
    if (!cell) {
        cell = [[PKFrequencyCell alloc] initWithFrame:NSMakeRect(0, 0, column.width, 30)];
        cell.identifier = @"value";
        [cell setAccessibilityElement:YES];
        [cell setAccessibilityRole:NSAccessibilityStaticTextRole];
    }
    if (row < 0 || static_cast<size_t>(row) >= _visible.size())
        return cell;
    auto& entry = _values->items[_visible[row]];
    cell.blank = entry.text.empty();
    cell.caption = cell.blank ? PKL(@"(пустая ячейка)") : DisplayValue(NSStr(entry.text));
    cell.amount = Count(entry.count);
    double share = entry.count * 100.0 / _values->total;
    cell.percent = share < .05 ? @"< 0,1%"
                               : [[NSString stringWithFormat:@"%.1f%%", share]
                                     stringByReplacingOccurrencesOfString:@"."
                                                               withString:@","];
    cell.fraction = double(entry.count) / _values->items[0].count;
    cell.toolTip = [NSString stringWithFormat:@"%@ — %@", cell.caption, Rows(entry.count)];
    [cell setAccessibilityLabel:cell.toolTip];
    cell.needsDisplay = YES;
    return cell;
}
- (Id)chosenRow {
    NSInteger i = _list.selectedRow;
    return i < 0 || size_t(i) >= _visible.size() ? none : _values->items[_visible[i]].first;
}
- (NSArray<NSString *> *)chosenTexts {
    NSMutableArray *values = [NSMutableArray array];
    [_list.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
        if (i < self->_visible.size())
            [values addObject:NSStr(self->_values->items[self->_visible[i]].text)];
    }];
    return values;
}
- (void)merge:(id)sender {
    if (_merge.enabled)
        [self.window.sheetParent endSheet:self.window returnCode:11002];
}
- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    [self updateValueActions];
}
- (void)updateValueActions {
    auto count = _list.numberOfSelectedRows;
    _apply.enabled = !_scan && self.chosenRow != none;
    _jump.enabled = _apply.enabled && count == 1;
    _merge.enabled = _apply.enabled && count <= 1000;
    _merge.title =
        count > 1 ? [NSString stringWithFormat:PKL(@"Заменить (%@)…"), Count(count)] : PKL(@"Заменить…");
}
- (void)refreshList:(std::vector<Id>)items {
    _scan.reset();
    _visible = std::move(items);
    [_list reloadData];
    if (!_visible.empty()) {
        [_list selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        [_list scrollRowToVisible:0];
    }
    [self updateValueActions];
    _matchCount.stringValue = [NSString stringWithFormat:PKL(@"В списке %@"), Count(_visible.size())];
    _notice.stringValue = _values->omitted ? PKL(@"Список ограничен. Для поиска по всем строкам используйте ⌘F.")
                          : _visible.empty()
                              ? PKL(@"Подходящих значений нет.")
                              : PKL(@"Выберите варианты с ⌘ или ⇧. Кнопка «Заменить» задаст общее написание.");
    _notice.toolTip =
        _values->omitted
            ? [NSString
                  stringWithFormat:
                      PKL(@"За пределами списка осталось %@. Подсчёт повторений для показанных значений полный."),
                      Rows(_values->omitted)]
            : _notice.stringValue;
}
- (void)controlTextDidChange:(NSNotification *)note {
    if (_scan)
        _scan->store(true);
    auto flag = std::make_shared<std::atomic_bool>(false);
    _scan = flag;
    _merge.enabled = _jump.enabled = _apply.enabled = NO;
    string needle = UTF(_search.stringValue);
    auto data = _values;
    __weak PKValueBrowser *weak = self;
    Worker(^{
        try {
            auto items = matchingValues(*data, needle, flag);
            Main(^{
                if (!flag->load())
                    [weak refreshList:items];
            });
        } catch (const Cancelled&) {
        } catch (const std::exception& e) {
            NSString *why = NSStr(e.what());
            Main(^{
                PKValueBrowser *view = weak;
                if (view && !flag->load()) {
                    [view refreshList:{}];
                    view->_notice.stringValue = why;
                }
            });
        }
    });
}
- (BOOL)control:(NSControl *)v textView:(NSTextView *)tv doCommandBySelector:(SEL)action {
    if (action == @selector(cancelOperation:)) {
        [self close:nil];
        return YES;
    }
    if (action == @selector(insertNewline:)) {
        [self filter:nil];
        return YES;
    }
    if (action != @selector(moveUp:) && action != @selector(moveDown:))
        return NO;
    auto index = _list.selectedRow + (action == @selector(moveDown:) ? 1 : -1);
    if (index >= 0 && size_t(index) < _visible.size()) {
        [_list selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
        [_list scrollRowToVisible:index];
    }
    return YES;
}
- (void)close:(id)sender {
    [self.window.sheetParent endSheet:self.window returnCode:NSModalResponseCancel];
}
- (void)filter:(id)sender {
    if (_apply.enabled)
        [self.window.sheetParent endSheet:self.window returnCode:NSModalResponseOK];
}
- (void)jump:(id)sender {
    if (_jump.enabled)
        [self.window.sheetParent endSheet:self.window returnCode:NSModalResponseStop];
}
@end

@implementation PKEditor (Values)
- (void)inspectColumn:(id)sender {
    [self commitControls];
    if (_busy || !_table)
        return;
    Id c = _grid.selection.col, first = _header ? 1 : 0;
    Snapshot data = _table;
    auto visible = _grid.visibleRows;
    auto flag = [self begin:PKL(@"Подсчёт значений…")];
    Worker(^{
        try {
            auto values = std::make_shared<const Distribution>(
                distribution(*data, c, first, flag, visible ? &visible->rows : nullptr));
            Main(^{
                if (![self end:flag] || flag->load() || data != self->_table)
                    return;
                Reader header(*data);
                NSString *name =
                    first ? DisplayValue(NSStr(preview(header.one(0, c).value_or(View{}), 160))) : @"";
                NSString *title = [NSString stringWithFormat:PKL(@"Столбец %@   %@"), NSStr(columnName(c)), name];
                PKValueBrowser *view = [[PKValueBrowser alloc] initWithValues:values title:title];
                auto sheet = [[NSPanel alloc] initWithContentRect:view.bounds
                                                        styleMask:NSWindowStyleMaskTitled
                                                          backing:NSBackingStoreBuffered
                                                            defer:NO];
                sheet.releasedWhenClosed = NO;
                sheet.title = PKL(@"Значения столбца");
                sheet.contentView = view;
                [self.window beginSheet:sheet
                      completionHandler:^(NSModalResponse result) {
                          Id row = [view chosenRow];
                          if (result == 11002 && row != none && data == self->_table) {
                              // AppKit still reports the previous sheet during its completion callback.
                              NSArray *chosen = view.chosenTexts;
                              Main(^{
                                  if (!self.window.visible || data != self->_table)
                                      return;
                                  self->_variants = chosen;
                                  [self launchStudio:@"dict"];
                                  self->_variants = nil;
                              });
                              return;
                          }
                          if (result == NSModalResponseOK && data == self->_table) {
                              auto chosen = view.chosenTexts;
                              if (chosen.count > 1) {
                                  pk::studio::Condition filter;
                                  filter.col = c;
                                  filter.op = "in";
                                  for (NSString *v in chosen)
                                      filter.choices.insert(UTF(v));
                                  [self closeFind:nil];
                                  [self filterWith:std::move(filter)];
                                  return;
                              }
                          }
                          if ((result == NSModalResponseOK || result == NSModalResponseStop) && row != none &&
                              data == self->_table) {
                              [self closeFind:nil];
                              [self.grid selectPhysical:row column:c];
                              if (result == NSModalResponseOK)
                                  [self filterValue:nil];
                          }
                          [self focusGrid];
                      }];
                [sheet makeFirstResponder:view.searchField];
            });
        } catch (const Cancelled&) {
            Main(^{
                [self end:flag];
            });
        } catch (const std::exception& e) {
            NSString *why = NSStr(e.what());
            Main(^{
                if ([self end:flag])
                    Alert(self.window, PKL(@"Не удалось подсчитать значения"), why);
            });
        }
    });
}
@end
