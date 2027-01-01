#import "Editor.h"
using namespace pk;

@implementation PKEditor (FindActions)
- (void)scopeOptions {
    if (!_table)
        return;
    _needsScope = NO;
    NSInteger old = _scope.selectedItem ? _scope.selectedTag : -1;
    [_scope removeAllItems];
    [_scope addItemWithTitle:PKL(@"Все столбцы")];
    _scope.lastItem.tag = -1;
    Id n = _table->width();
    BOOL compact = n > 8;
    if (compact) {
        [_scope addItemWithTitle:PKL(@"Текущий столбец")];
        _scope.lastItem.tag = -2;
    }
    Id start = compact ? (old >= 0 && old < n ? Id(old) : n) : 0;
    for (Id c = start; c < n; ++c) {
        NSString *label = NSStr(columnName(c));
        if (_header) {
            Reader rd(*_table);
            auto v = rd.one(0, c).value_or(View{});
            if (!v.empty())
                label = [NSString stringWithFormat:@"%@   %@", label, DisplayValue(NSStr(preview(v, 100)))];
        }
        [_scope addItemWithTitle:label];
        _scope.lastItem.tag = c;
        if (compact)
            break;
    }
    if (![_scope selectItemWithTag:old])
        [_scope selectItemAtIndex:0];
}
- (void)activateFind:(BOOL)replace {
    if (!_table)
        return;
    if (_needsScope)
        [self scopeOptions];
    _isFind = YES;
    _replaceMode = replace;
    _replaceToggle.selected = replace;
    [self arrange:_root.bounds.size];
    [self updateFindButtons];
}
- (void)findText:(id)sender {
    [self commitControls];
    [self activateFind:NO];
    [self.window makeFirstResponder:_search];
    [_search selectText:nil];
}
- (void)useColumn:(Id)c {
    if (![_scope selectItemWithTag:c]) {
        [_scope addItemWithTitle:NSStr(columnName(c))];
        _scope.lastItem.tag = c;
        [_scope selectItemWithTag:c];
        [self scopeOptions];
    }
}
- (void)findInColumn:(id)sender {
    [self commitControls];
    if (!_table)
        return;
    Id c = _grid.selection.col;
    [self findText:sender];
    [self useColumn:c];
    [self refreshFind:YES];
}
- (void)findSelection:(id)sender {
    [self useSelection:NO];
}
- (void)filterValue:(id)sender {
    [self useSelection:YES];
}
- (void)useSelection:(BOOL)filter {
    [self commitControls];
    if (!_grid.rowCount || !_table)
        return;
    Id r = [_grid physical:_grid.selection.row], c = _grid.selection.col;
    auto raw = _table->cell(r, c);
    if (raw.size() > 65536) {
        [self findInColumn:nil];
        [self status:PKL(@"Введите часть текста для поиска в длинной ячейке")];
        return;
    }
    NSString *value = NSStr(raw);
    BOOL expression = !value.length ||
                      [value rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound ||
                      [value containsString:@"\t"];
    if (!value.length)
        value = @"^$";
    else if (expression) {
        value = [NSRegularExpression escapedPatternForString:value];
        value = [[[value stringByReplacingOccurrencesOfString:@"\r" withString:@"\\r"]
            stringByReplacingOccurrencesOfString:@"\n"
                                      withString:@"\\n"] stringByReplacingOccurrencesOfString:@"\t"
                                                                                   withString:@"\\t"];
    }
    [self activateFind:NO];
    if (filter)
        [self useColumn:c];
    else
        [_scope selectItemWithTag:-1];
    _whole.selected = filter;
    _matchCase.selected = filter;
    _regex.selected = expression;
    _filter.selected = filter;
    _suppressSearch = YES;
    _search.stringValue = value;
    _suppressSearch = NO;
    [self refreshFind:!filter];
    if (filter)
        [self focusGrid];
    else {
        [self.window makeFirstResponder:_search];
        [_search selectText:nil];
    }
}
- (void)findAndReplace:(id)sender {
    [self commitControls];
    [self activateFind:YES];
    [self.window makeFirstResponder:_search];
    [_search selectText:nil];
}
- (void)toggleReplace:(id)sender {
    if (_replaceMode && _isFind)
        [self activateFind:NO];
    else
        [self findAndReplace:nil];
}
- (void)closeFind:(id)sender {
    if (!_isFind)
        return;
    [self commitControls];
    ++_searchVersion;
    if (_pendingFind)
        _pendingFind->store(true);
    _pendingFind.reset();
    _results.reset();
    _waitingFind = _pendingRows = NO;
    _isFind = _replaceMode = NO;
    _replaceToggle.selected = NO;
    _filter.selected = NO;
    _suppressSearch = YES;
    _search.stringValue = @"";
    _suppressSearch = NO;
    _regex.selected = NO;
    _whole.selected = NO;
    _matchCase.selected = NO;
    _newText.placeholderString = PKL(@"Новый текст");
    [_grid setResults:nullptr filter:NO within:_quickRows];
    [_scope selectItemAtIndex:0];
    [self arrange:_root.bounds.size];
    [self focusGrid];
    [self refreshStatus];
}
- (void)changeSearch:(id)sender {
    if ([sender isKindOfClass:PKTool.class]) {
        PKTool *button = sender;
        button.selected = !button.selected;
    }
    if (sender == _scope && _scope.selectedTag == -2) {
        Id c = _grid.selection.col;
        [self useColumn:c];
    }
    _newText.placeholderString = _regex.selected ? PKL(@"Новый текст или группы $1, $2…") : PKL(@"Новый текст");
    [self refreshFind:YES];
}
- (void)filterResults:(id)sender {
    if (!_isFind) {
        [self findText:nil];
        _filter.selected = YES;
        return;
    }
    [self commitControls];
    _filter.selected = !_filter.selected;
    [_grid setResults:_results filter:_filter.selected within:_quickRows];
    [self refreshStatus];
    [self updateFindButtons];
}
- (Query)currentQuery {
    return Query{UTF(_search.stringValue),
                 bool(_matchCase.selected),
                 bool(_whole.selected),
                 bool(_regex.selected),
                 _scope.selectedTag < 0 ? none : Id(_scope.selectedTag),
                 _header ? 1u : 0u};
}
- (void)refreshFind:(BOOL)jump {
    if (_pendingFind)
        _pendingFind->store(true);
    auto version = ++_searchVersion;
    _pendingFind.reset();
    _waitingFind = NO;
    _found.toolTip = nil;
    if (!_isFind || !_table || !_search.stringValue.length) {
        _results.reset();
        [self publishRows];
        return;
    }
    Query query = [self currentQuery];
    Snapshot snapshot = _table;
    auto visible = _quickRows;
    auto token = std::make_shared<std::atomic_bool>(false);
    _pendingFind = token;
    _waitingFind = YES;
    [self updateFindButtons];
    __weak PKEditor *weak = self;
    Later(jump ? .045 : 0, ^{
        if (token->load())
            return;
        Worker(^{
            try {
                if (token->load())
                    return;
                auto result =
                    std::make_shared<Results>(search(*snapshot, query, token, visible ? &visible->rows : nullptr));
                Main(^{
                    PKEditor *s = weak;
                    if (!s || s->_closing || token->load() || version != s->_searchVersion ||
                        s->_table != snapshot)
                        return;
                    s->_results = result;
                    s->_pendingFind.reset();
                    s->_waitingFind = NO;
                    BOOL allowJump = jump && !s.grid.editing && !s->_editingBar && s->_search.currentEditor;
                    [s publishRows];
                    if (allowJump && !result->cells.empty()) {
                        auto hit = result->cells.front();
                        [s.grid selectPhysical:rowOf(hit) column:colOf(hit)];
                    }
                    [s updateFindButtons];
                    [s refreshStatus];
                });
            } catch (const Cancelled&) {
            } catch (const std::exception& e) {
                NSString *msg = NSStr(e.what());
                Main(^{
                    PKEditor *s = weak;
                    if (!s || s->_closing || version != s->_searchVersion)
                        return;
                    s->_results.reset();
                    s->_pendingFind.reset();
                    s->_waitingFind = NO;
                    [s publishRows];
                    s->_found.toolTip = msg;
                    [s updateFindButtons];
                    [s refreshStatus];
                });
            }
        });
    });
}
- (void)updateFindButtons {
    BOOL hasHits = _results && !_results->cells.empty() && !_waitingFind;
    _previous.enabled = _following.enabled = _replaceOne.enabled = _replaceAll.enabled = hasHits;
    if (!_isFind)
        return;
    _found.textColor = Quiet();
    if (_waitingFind) {
        _found.stringValue = PKL(@"Поиск…");
        return;
    }
    if (_found.toolTip.length) {
        _found.stringValue = _found.toolTip;
        _found.textColor = NSColor.systemRedColor;
        return;
    }
    if (!_results) {
        _found.stringValue = @"";
        return;
    }
    if (!hasHits) {
        _found.stringValue = PKL(@"Нет совпадений");
        return;
    }
    auto& cells = _results->cells;
    auto key = addr([_grid physical:_grid.selection.row], _grid.selection.col);
    auto it = std::lower_bound(cells.begin(), cells.end(), key);
    if (it != cells.end() && *it == key)
        _found.stringValue =
            [NSString stringWithFormat:PKL(@"%@ из %@"), Count(it - cells.begin() + 1), Count(cells.size())];
    else
        _found.stringValue = [NSString stringWithFormat:PKL(@"Ячеек — %@"), Count(cells.size())];
}
- (void)step:(BOOL)forward {
    if (!_isFind) {
        [self findText:nil];
        return;
    }
    if (_waitingFind)
        return;
    if (!_results || _results->cells.empty()) {
        NSBeep();
        return;
    }
    [self commitControls];
    if (!_results || _results->cells.empty())
        return;
    auto& cells = _results->cells;
    auto key = addr([_grid physical:_grid.selection.row], _grid.selection.col);
    Address next;
    if (forward) {
        auto it = std::upper_bound(cells.begin(), cells.end(), key);
        next = it == cells.end() ? cells.front() : *it;
    } else {
        auto it = std::lower_bound(cells.begin(), cells.end(), key);
        next = it == cells.begin() ? cells.back() : *std::prev(it);
    }
    [_grid selectPhysical:rowOf(next) column:colOf(next)];
}
- (void)nextMatch:(id)sender {
    [self step:YES];
}
- (void)previousMatch:(id)sender {
    [self step:NO];
}
- (void)replaceOne:(id)sender {
    if (!_results || _results->cells.empty() || _waitingFind || _busy)
        return;
    [self commitControls];
    if (!_results || _results->cells.empty())
        return;
    Id r = [_grid physical:_grid.selection.row], c = _grid.selection.col;
    if (!_results->contains(r, c)) {
        [self nextMatch:nil];
        return;
    }
    try {
        auto result = _results;
        string val = replaceValue(result->query, _table->cell(r, c), UTF(_newText.stringValue));
        auto it = std::upper_bound(result->cells.begin(), result->cells.end(), addr(r, c));
        auto next = it == result->cells.end() ? result->cells.front() : *it;
        [self editValue:NSStr(val) row:r col:c];
        [_grid selectPhysical:rowOf(next) column:colOf(next)];
    } catch (const std::exception& e) {
        Alert(self.window, PKL(@"Не удалось выполнить замену"), NSStr(e.what()));
    }
}
- (void)replaceAll:(id)sender {
    if (!_results || _results->cells.empty() || _waitingFind || _busy)
        return;
    [self commitControls];
    auto result = _results;
    if (!result || result->cells.empty())
        return;
    string replacement = UTF(_newText.stringValue);
    auto build = [result, replacement](const Table& t, const Cancel& stop) {
        return replace(t, *result, replacement, stop);
    };
    Selection sel =
        Selection::cell(rowOf(result->cells.front()) - (_header ? 1 : 0), colOf(result->cells.front()));
    NSString *title =
        [NSString stringWithFormat:PKL(@"Заменить текст в ячейках (%@)?"), Count(result->cells.size())];
    void (^run)(void) = ^{
        if (self->_results != result)
            return;
        [self asyncChange:PKAction(@"Заменить все") select:sel build:build];
    };
    if (result->cells.size() > 1)
        Confirm(self.window, title,
                PKL(@"Заменятся все вхождения в найденных ячейках. Операцию можно отменить одним нажатием ⌘Z."),
                PKL(@"Заменить все"), run);
    else
        run();
}
@end
