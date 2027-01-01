#import "Editor.h"
using namespace pk;

static NSPasteboard *gridPasteboard() {
#ifdef BLOODCSV_TESTS
    return [NSPasteboard pasteboardWithName:@"app.bloodcsv.integration.test"];
#else
    return NSPasteboard.generalPasteboard;
#endif
}
static constexpr char customType[] = "app.bloodcsv.cells";
struct VisibleSelection {
    Selection s;
    Id first;
    std::shared_ptr<const Results> result;
    Id row(Id i) const { return result ? result->rows.at(i) : i + first; }
    Selection logical() const { return {row(s.row) - first, s.col, row(s.endRow) - first, s.endCol}; }
};

@implementation PKEditor (EditActions)
- (VisibleSelection)visibleSelection {
    return {_grid.selection, _header ? 1u : 0u, _grid.visibleRows};
}
- (void)insertRowAfter:(BOOL)after {
    [self commitControls];
    if (!_table || _busy)
        return;
    Id start = _header ? 1 : 0;
    Id row = _grid.rowCount
                 ? [_grid physical:after ? _grid.selection.bottom() : _grid.selection.top()] + (after ? 1 : 0)
                 : _table->height();
    Id col = _grid.selection.col;
    if (_grid.filtered)
        [self clearFilters:nil];
    auto s = Selection::cell(row - start, col);
    [self mutate:PKAction(@"Вставка строки") select:s change:[=](Table& t) { t.addRows(row); }];
    [_grid select:s reveal:YES];
    [self focusGrid];
}
- (void)rowAbove:(id)sender {
    [self insertRowAfter:NO];
}
- (void)rowBelow:(id)sender {
    [self insertRowAfter:YES];
}
- (void)insertColumnAfter:(BOOL)after {
    [self commitControls];
    if (!_table || _busy)
        return;
    Id c = after ? _grid.selection.right() + 1 : _grid.selection.left();
    if (_grid.filtered)
        [self clearFilters:nil];
    auto sel = Selection::cell(_grid.selection.row, c);
    [self mutate:PKAction(@"Вставка столбца") select:sel change:[=](Table& t) { t.addColumns(c); }];
    [_grid select:sel reveal:YES];
    [self focusGrid];
}
- (void)columnLeft:(id)sender {
    [self insertColumnAfter:NO];
}
- (void)columnRight:(id)sender {
    [self insertColumnAfter:YES];
}
- (void)removeRows:(id)sender {
    [self commitControls];
    if (!_grid.rowCount || _busy)
        return;
    auto selection = [self visibleSelection];
    auto s = selection.s;
    auto next = Selection::cell(selection.row(s.top()) - selection.first, s.col);
    auto change = [=](Table& t) {
        if (!selection.result)
            t.removeRows(selection.first + s.top(), s.height());
        else {
            std::vector<Id> ids;
            ids.reserve(t.height() - s.height());
            Id i = s.top();
            for (Id r = 0; r < t.height(); ++r) {
                if (i <= s.bottom() && selection.row(i) == r) {
                    ++i;
                    continue;
                }
                ids.push_back(t.rows[r]);
            }
            if (ids.empty())
                t.removeRows(0, t.height());
            else
                t.rows.project(std::move(ids));
        }
        if (t.height() == 1 && selection.first)
            t.addRows(1);
    };
    [self mutate:PKAction(@"Удаление строк") select:next change:change];
    [self focusGrid];
}
- (void)removeColumns:(id)sender {
    [self commitControls];
    if (!_table || _busy)
        return;
    auto s = _grid.selection;
    [self mutate:PKAction(@"Удаление столбцов")
          select:Selection::cell(s.row, s.left())
          change:[=](Table& t) { t.removeColumns(s.left(), s.width()); }];
    [self focusGrid];
}
- (void)duplicateRows:(id)sender {
    [self commitControls];
    if (!_grid.rowCount || _busy)
        return;
    auto v = [self visibleSelection];
    auto s = v.s;
    Id at = v.row(s.bottom()) + 1;
    auto build = [=](const Table& t, const Cancel& stop) {
        Table out = t;
        out.addRows(at, s.height());
        Reader rd(t);
        for (Id i = 0; i < s.height(); i++) {
            if ((i & 1023) == 0)
                poll(stop);
            rd.select(v.row(s.top() + i));
            Id n = rd.count();
            for (Id c = 0; c < t.width(); c++) {
                if (c < n)
                    out.put(at + i, c, string(rd.value(c)));
                else
                    out.put(at + i, c, std::nullopt);
            }
        }
        return out;
    };
    if (_grid.filtered)
        [self clearFilters:nil];
    [self asyncChange:PKAction(@"Дублирование строк") select:Selection::cell(at - v.first, s.col) build:build];
}
- (void)shiftCells:(BOOL)insert {
    [self commitControls];
    if (!_grid.rowCount || _busy)
        return;
    auto sel = [self visibleSelection];
    auto s = sel.s;
    NSString *name = insert ? PKAction(@"Вставка ячеек") : PKAction(@"Удаление ячеек");
    auto change = [=](Table& t, const Cancel& stop) {
        for (Id i = s.top(); i <= s.bottom(); ++i) {
            if ((i & 255) == 0)
                poll(stop);
            t.shift(sel.row(i), s.left(), s.width(), insert);
        }
    };
    if (uint64_t(s.height()) * (_table->width() - s.left()) > 16000) {
        [self asyncChange:name
                   select:sel.logical()
                    build:[=](const Table& t, const Cancel& stop) {
                        Table out = t;
                        change(out, stop);
                        return out;
                    }];
    } else
        [self mutate:name select:sel.logical() change:[&](Table& t) { change(t, {}); }];
    [self focusGrid];
}
- (void)insertCells:(id)sender {
    [self shiftCells:YES];
}
- (void)removeCells:(id)sender {
    [self shiftCells:NO];
}
- (void)fill:(std::optional<string>)constant name:(NSString *)name {
    if (!_grid.rowCount || _busy)
        return;
    auto v = [self visibleSelection];
    auto s = v.s;
    auto fill = [=](Table& t, const Cancel& stop) {
        if (constant && constant->empty() && !v.result && s.height() == t.height() - v.first &&
            s.count() > 10000) {
            std::vector<string> titles;
            if (v.first) {
                Reader rd(t);
                rd.select(0);
                for (Id c = s.left(); c <= s.right(); ++c)
                    titles.emplace_back(rd.value(c));
            }
            t.addColumns(s.left(), s.width());
            t.removeColumns(s.left() + s.width(), s.width());
            if (v.first)
                for (Id c = s.left(); c <= s.right(); ++c)
                    t.put(0, c, std::move(titles[c - s.left()]));
            return;
        }
        std::vector<string> data;
        if (!constant) {
            Reader rd(t);
            rd.select(v.row(s.top()));
            for (Id c = s.left(); c <= s.right(); ++c)
                data.emplace_back(rd.value(c));
        }
        for (Id i = s.top() + (constant ? 0 : 1); i <= s.bottom(); ++i) {
            if ((i & 511) == 0)
                poll(stop);
            for (Id c = s.left(); c <= s.right(); ++c)
                t.put(v.row(i), c, constant ? *constant : data[c - s.left()]);
        }
    };
    if (s.count() > 16000)
        [self asyncChange:name
                   select:v.logical()
                    build:[=](const Table& t, const Cancel& stop) {
                        Table out = t;
                        fill(out, stop);
                        return out;
                    }];
    else
        [self mutate:name select:v.logical() change:[&](Table& t) { fill(t, {}); }];
}
- (void)clearCells:(id)sender {
    [self commitControls];
    [self fill:string {} name:PKAction(@"Очистка ячеек")];
}
- (void)fillDown:(id)sender {
    [self commitControls];
    if (_grid.selection.height() > 1)
        [self fill:std::nullopt name:PKAction(@"Заполнение вниз")];
}
- (void)selectAll:(id)sender {
    [_grid selectAll:nil];
}
- (void)selectRow:(id)sender {
    [_grid selectRow:nil];
}
- (void)selectColumn:(id)sender {
    [_grid selectColumn:nil];
}
- (void)editCell:(id)sender {
    [_grid edit:nil];
}
- (void)copyRegion:(BOOL)csv cut:(BOOL)cut {
    [self commitControls];
    if (!_grid.rowCount || _busy)
        return;
    auto v = [self visibleSelection];
    auto s = v.s;
    Snapshot data = _table;
    auto build = [=](const Cancel& stop) {
        Format f = data->output;
        if (!csv) {
            f.separator = '\t';
            f.quote = '"';
        } else if (!f.quote)
            f.quote = '"';
        Reader rd(*data);
        string text;
        for (Id i = s.top(); i <= s.bottom(); ++i) {
            if ((i & 1023) == 0)
                poll(stop);
            rd.select(v.row(i));
            if (i != s.top())
                text += '\n';
            for (Id c = s.left(); c <= s.right(); ++c) {
                if (c != s.left())
                    text += char(f.separator);
                auto value = rd.value(c);
                appendEncoded(text, value, f, s.width() == 1 && value.empty());
            }
        }
        return text;
    };
    void (^done)(NSString *) = ^(NSString *text) {
        if (data != self->_table)
            return;
        NSPasteboard *p = gridPasteboard();
        [p clearContents];
        NSString *plain = (!csv && s.count() == 1) ? NSStr(data->cell(v.row(s.row), s.col)) : text;
        if (![p setString:plain forType:NSPasteboardTypeString]) {
            NSBeep();
            return;
        }
        if (!csv)
            [p setString:text forType:NSStr(customType)];
        if (cut) {
            if (v.result != self.grid.visibleRows) {
                [self status:PKL(@"Фильтр изменился. Данные скопированы без удаления.")];
                return;
            }
            [self.grid select:s reveal:NO];
            [self clearCells:nil];
        } else
            [self status:[NSString stringWithFormat:PKL(@"Скопировано ячеек — %@"), Count(s.count())]];
    };
    if (s.count() <= 12000) {
        try {
            done(NSStr(build({})));
        } catch (const std::exception& e) {
            Alert(self.window, PKL(@"Ошибка копирования"), NSStr(e.what()));
        }
    } else {
        auto token = [self begin:PKL(@"Копирование…")];
        Worker(^{
            try {
                NSString *text = NSStr(build(token));
                Main(^{
                    if ([self end:token] && !token->load())
                        done(text);
                });
            } catch (const Cancelled&) {
                Main(^{
                    [self end:token];
                });
            } catch (const std::exception& e) {
                NSString *msg = NSStr(e.what());
                Main(^{
                    if ([self end:token])
                        Alert(self.window, PKL(@"Ошибка копирования"), msg);
                });
            }
        });
    }
}
- (void)copy:(id)sender {
    [self copyRegion:NO cut:NO];
}
- (void)copyCSV:(id)sender {
    [self copyRegion:YES cut:NO];
}
- (void)cut:(id)sender {
    [self copyRegion:NO cut:YES];
}
- (void)paste:(id)sender {
    [self pasteUsingCSV:NO];
}
- (void)pasteCSV:(id)sender {
    [self pasteUsingCSV:YES];
}
- (void)pasteUsingCSV:(BOOL)csv {
    [self commitControls];
    if (!_grid.rowCount || _busy)
        return;
    auto pb = gridPasteboard();
    NSString *internal = csv ? nil : [pb stringForType:NSStr(customType)];
    NSString *text = internal ?: [pb stringForType:NSPasteboardTypeString];
    if (!text) {
        NSBeep();
        return;
    }
    if (!csv && !internal &&
        [text rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"\t\n\r"]].location ==
            NSNotFound) {
        [self fill:UTF(text) name:PKAction(@"Вставка из буфера")];
        return;
    }
    auto v = [self visibleSelection];
    auto s = v.s;
    auto initial = Selection::cell(v.row(s.top()) - v.first, s.left());
    auto build = [=](const Table& t, const Cancel& stop) {
        Options opts{Encoding::UTF8, static_cast<uint8_t>(csv ? 0 : '\t'), static_cast<uint8_t>(csv ? 255 : '"')};
        opts.recognizeDirective = csv;
        Table data(parse(UTF(text), opts, stop));
        Table out = t;
        if (data.width() == 1 && data.height() == 1 && s.count() > 1) {
            auto value = data.cell(0, 0);
            for (Id r = s.top(); r <= s.bottom(); ++r) {
                if ((r & 511) == 0)
                    poll(stop);
                for (Id c = s.left(); c <= s.right(); ++c)
                    out.put(v.row(r), c, value);
            }
        } else if (!v.result)
            out.paste(v.row(s.top()), s.left(), data, stop);
        else {
            if (s.top() + data.height() > v.result->rows.size())
                throw std::runtime_error(pk::tr("Отключите фильтр или выберите меньше строк для вставки."));
            if (s.left() + data.width() > out.width())
                out.addColumns(out.width(), s.left() + data.width() - out.width(), true);
            Reader rd(data);
            for (Id r = 0; r < data.height(); ++r) {
                if ((r & 511) == 0)
                    poll(stop);
                rd.select(r);
                Id cols = rd.count();
                for (Id c = 0; c < cols; ++c)
                    out.put(v.row(s.top() + r), s.left() + c, string(rd.value(c)));
            }
        }
        return out;
    };
    if (text.length > 100000 || s.count() > 12000)
        [self asyncChange:PKAction(@"Вставка из буфера") select:initial build:build];
    else {
        try {
            auto fresh = std::make_shared<Table>(build(*_table, {}));
            [self apply:fresh action:PKAction(@"Вставка из буфера") select:initial];
        } catch (const std::exception& e) {
            Alert(self.window, PKL(@"Не удалось вставить данные"), NSStr(e.what()));
        }
    }
}
- (void)sortDirection:(BOOL)ascending {
    [self commitControls];
    if (!_table || _busy || !_grid.rowCount)
        return;
    Id col = _grid.selection.col, skip = _header ? 1 : 0;
    [self asyncChange:PKAction(@"Сортировка строк")
               select:Selection::cell(0, col)
                build:[=](const Table& t, const Cancel& stop) { return sorted(t, col, ascending, skip, stop); }];
}
- (void)sortAscending:(id)sender {
    [self sortDirection:YES];
}
- (void)sortDescending:(id)sender {
    [self sortDirection:NO];
}
- (void)autoSizeColumn:(id)sender {
    [_grid autoSize:_grid.selection.col];
}
- (void)showTextForRow:(Id)r col:(Id)c title:(NSString *)title {
    if (!_table || _busy || r >= _table->height())
        return;
    [self commitControls];
    auto alert = [NSAlert new];
    alert.messageText = title;
    alert.informativeText = PKL(@"Enter добавляет новую строку. Нажмите ⌘Enter, чтобы применить изменения.");
    auto sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 530, 215)];
    sv.borderType = NSBezelBorder;
    sv.hasVerticalScroller = YES;
    sv.autohidesScrollers = YES;
    auto text = [[NSTextView alloc] initWithFrame:sv.contentView.bounds];
    text.minSize = NSMakeSize(0, NSHeight(sv.contentView.bounds));
    text.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    text.verticallyResizable = YES;
    text.horizontallyResizable = NO;
    text.autoresizingMask = NSViewWidthSizable;
    text.textContainer.containerSize = NSMakeSize(NSWidth(sv.contentView.bounds), CGFLOAT_MAX);
    text.textContainer.widthTracksTextView = YES;
    text.richText = NO;
    text.importsGraphics = NO;
    text.allowsUndo = YES;
    text.automaticQuoteSubstitutionEnabled = NO;
    text.automaticDashSubstitutionEnabled = NO;
    text.automaticSpellingCorrectionEnabled = NO;
    text.automaticTextReplacementEnabled = NO;
    text.continuousSpellCheckingEnabled = NO;
    text.font = [NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular];
    text.textContainerInset = NSMakeSize(10, 10);
    text.string = NSStr(_table->cell(r, c));
    sv.documentView = text;
    alert.accessoryView = sv;
    auto ok = [alert addButtonWithTitle:PKL(@"Применить")];
    ok.keyEquivalent = @"\r";
    ok.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    [alert addButtonWithTitle:PKL(@"Отмена")];
    [alert beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse response) {
                      if (response == NSAlertFirstButtonReturn)
                          [self editValue:text.string row:r col:c];
                      [self focusGrid];
                  }];
    [alert.window makeFirstResponder:text];
    if (_results && _results->contains(r, c) && !_results->query.regex) {
        auto query = _results->query;
        NSRange match = [text.string rangeOfString:NSStr(query.text)
                                           options:query.sensitive ? 0 : NSCaseInsensitiveSearch];
        if (match.location != NSNotFound) {
            text.selectedRange = match;
            [text scrollRangeToVisible:match];
        }
    }
}
- (void)openCellSheet:(id)sender {
    if (!_grid.rowCount)
        return;
    Id r = [_grid physical:_grid.selection.row], c = _grid.selection.col;
    [self showTextForRow:r
                     col:c
                   title:[NSString
                             stringWithFormat:PKL(@"Ячейка %@%u"), NSStr(columnName(c)), r + (_header ? 0 : 1)]];
}
- (void)renameColumn:(id)sender {
    if (!_header || !_table)
        return;
    Id c = _grid.selection.col;
    [self showTextForRow:0
                     col:c
                   title:[NSString stringWithFormat:PKL(@"Заголовок столбца %@"), NSStr(columnName(c))]];
}
- (void)showInsert:(id)sender {
    auto m = [NSMenu new];
    [m addItem:MenuIcon(PKL(@"Строку выше"), @selector(rowAbove:), @"rectangle.topthird.inset.filled", self)];
    [m addItem:MenuIcon(PKL(@"Строку ниже"), @selector(rowBelow:), @"rectangle.bottomthird.inset.filled", self)];
    [m addItem:NSMenuItem.separatorItem];
    [m addItem:MenuIcon(PKL(@"Столбец слева"), @selector(columnLeft:), @"rectangle.leftthird.inset.filled", self)];
    [m addItem:MenuIcon(PKL(@"Столбец справа"), @selector(columnRight:), @"rectangle.rightthird.inset.filled",
                        self)];
    [m addItem:NSMenuItem.separatorItem];
    [m addItem:MenuIcon(PKL(@"Ячейки со сдвигом вправо"), @selector(insertCells:), @"arrow.right.to.line", self)];
    [m popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(_insert.bounds) + 3) inView:_insert];
}
- (void)addSortItems:(NSMenu *)m {
    [m addItem:MenuIcon(PKL(@"По возрастанию"), @selector(sortAscending:), @"arrow.up", self)];
    [m addItem:MenuIcon(PKL(@"По убыванию"), @selector(sortDescending:), @"arrow.down", self)];
}
- (NSMenu *)menuForArea:(GridArea)part {
    auto m = [NSMenu new];
    if (part == GridArea::Columns) {
        [m addItem:MenuIcon(PKL(@"Фильтр…"), @selector(filterCurrentColumn:), @"line.3.horizontal.decrease",
                            self)];
        [m addItem:MenuIcon(PKL(@"Значения столбца…"), @selector(inspectColumn:), @"list.number", self)];
        [m addItem:MenuIcon(PKL(@"Искать в этом столбце…"), @selector(findInColumn:), @"magnifyingglass", self)];
        if (_header)
            [m addItem:MenuIcon(PKL(@"Изменить заголовок…"), @selector(renameColumn:), @"pencil", self)];
        [m addItem:MenuIcon(PKL(@"Подобрать ширину"), @selector(autoSizeColumn:), @"arrow.left.and.right", self)];
        [m addItem:NSMenuItem.separatorItem];
        [self addSortItems:m];
        [m addItem:NSMenuItem.separatorItem];
    }
    if (part != GridArea::Corner) {
        [m addItem:MenuIcon(PKL(@"Массовая правка…"), @selector(openStudio:), @"wand.and.stars", self)];
        [m addItem:NSMenuItem.separatorItem];
    }
    if (part == GridArea::Cells) {
        [m addItem:MenuIcon(PKL(@"Редактировать ячейку…"), @selector(openCellSheet:), @"square.and.pencil", self)];
        [m addItem:MenuIcon(PKL(@"Найти такое же значение"), @selector(findSelection:), @"magnifyingglass", self)];
        [m addItem:MenuIcon(PKL(@"Фильтр по этому значению"), @selector(filterValue:),
                            @"line.3.horizontal.decrease.circle", self)];
        if (_grid.filtered)
            [m addItem:MenuIcon(PKL(@"Снять фильтры"), @selector(clearFilters:), @"xmark.circle", self)];
        [m addItem:NSMenuItem.separatorItem];
    }
    [m addItem:MenuIcon(PKL(@"Вырезать"), @selector(cut:), @"scissors", self)];
    [m addItem:MenuIcon(PKL(@"Копировать"), @selector(copy:), @"doc.on.doc", self)];
    [m addItem:MenuIcon(PKL(@"Вставить"), @selector(paste:), @"doc.on.clipboard", self)];
    [m addItem:MenuIcon(PKL(@"Очистить содержимое"), @selector(clearCells:), @"delete.left", self)];
    [m addItem:NSMenuItem.separatorItem];
    if (part == GridArea::Cells) {
        [m addItem:MenuIcon(PKL(@"Вставить ячейки со сдвигом вправо"), @selector(insertCells:), @"arrow.right",
                            self)];
        [m addItem:MenuIcon(PKL(@"Удалить ячейки со сдвигом влево"), @selector(removeCells:), @"arrow.left",
                            self)];
        [m addItem:NSMenuItem.separatorItem];
    }
    if (part != GridArea::Columns) {
        [m addItem:MenuIcon(PKL(@"Строка выше"), @selector(rowAbove:), @"rectangle.topthird.inset.filled", self)];
        [m addItem:MenuIcon(PKL(@"Строка ниже"), @selector(rowBelow:), @"rectangle.bottomthird.inset.filled",
                            self)];
        if (part == GridArea::Rows)
            [m addItem:MenuIcon(PKL(@"Дублировать строки"), @selector(duplicateRows:), @"plus.square.on.square",
                                self)];
        [m addItem:MenuIcon(_grid.selection.height() > 1 ? PKL(@"Удалить строки") : PKL(@"Удалить строку"),
                            @selector(removeRows:), @"trash", self)];
    }
    if (part != GridArea::Rows) {
        if (part != GridArea::Columns)
            [m addItem:NSMenuItem.separatorItem];
        [m addItem:MenuIcon(PKL(@"Столбец слева"), @selector(columnLeft:), @"rectangle.leftthird.inset.filled",
                            self)];
        [m addItem:MenuIcon(PKL(@"Столбец справа"), @selector(columnRight:), @"rectangle.rightthird.inset.filled",
                            self)];
        [m addItem:MenuIcon(_grid.selection.width() > 1 ? PKL(@"Удалить столбцы") : PKL(@"Удалить столбец"),
                            @selector(removeColumns:), @"trash", self)];
    }
    return m;
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    SEL a = item.action;
    if (a == @selector(cancelJob:))
        return _busy;
    if (_busy || !_table || self.window.attachedSheet)
        return NO;
    if (a == @selector(undoChange:) || a == @selector(redoChange:)) {
        BOOL undo = a == @selector(undoChange:);
        if ([self.window.firstResponder isKindOfClass:NSTextView.class]) {
            NSUndoManager *mgr = [(NSTextView *)self.window.firstResponder undoManager];
            return undo ? mgr.canUndo : mgr.canRedo;
        }
        auto& stack = undo ? _undo : _redo;
        NSString *verb = undo ? PKL(@"Отменить") : PKL(@"Повторить");
        item.title = stack.empty()
                         ? verb
                         : [NSString stringWithFormat:PKL(@"%@ «%@»"), verb, PKL(NSStr(stack.back().action))];
        return !stack.empty();
    }
    if (a == @selector(changeHeader:)) {
        item.state = _header ? NSControlStateValueOn : NSControlStateValueOff;
        return _table->height() > 1;
    }
    if (a == @selector(renameColumn:))
        return _header;
    if (a == @selector(revealFile:))
        return self.fileURL && !_sample;
    if (a == @selector(reopenFile:))
        return self.fileURL != nil;
    if (a == @selector(exportVisible:))
        return _grid.filtered && _grid.rowCount && !_waitingFind;
    if (a == @selector(fillDown:))
        return _grid.selection.height() > 1;
    if (a == @selector(filterResults:))
        item.state = _filter.selected ? NSControlStateValueOn : NSControlStateValueOff;
    if (a == @selector(nextMatch:) || a == @selector(previousMatch:))
        return _results && !_results->cells.empty() && !_waitingFind;
    if (a == @selector(zoomIn:))
        return _grid.zoom < 1.999;
    if (a == @selector(zoomOut:))
        return _grid.zoom > .701;
    if (!_grid.rowCount &&
        (a == @selector(copy:) || a == @selector(cut:) || a == @selector(removeRows:) ||
         a == @selector(removeCells:) || a == @selector(insertCells:) || a == @selector(clearCells:) ||
         a == @selector(paste:) || a == @selector(sortAscending:) || a == @selector(sortDescending:) ||
         a == @selector(saveSelection:)))
        return NO;
    return YES;
}
@end
