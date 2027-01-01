#import "Editor.h"
#import "UserFile.h"
#import "Format.h"
using namespace pk;

@implementation PKEditor (Files)
- (void)showFormat:(id)sender {
    auto m = [NSMenu new];
    if (_table) {
        auto f = _table->output;
        NSString *s = [NSString stringWithFormat:@"%@   ·   %@   ·   %@", NSStr(name(f.encoding)),
                                                 SepName(f.separator), NSStr(name(f.line))];
        [m addItem:[NSMenuItem sectionHeaderWithTitle:s]];
    }
    [m addItem:MenuIcon(PKL(@"Параметры чтения…"), @selector(reopenFile:), @"doc.text.magnifyingglass", self)];
    [m addItem:MenuIcon(PKL(@"Параметры сохранения…"), @selector(outputSettings:), @"square.and.arrow.down",
                        self)];
    [m addItem:NSMenuItem.separatorItem];
    auto header = Item(PKL(@"Первая строка — заголовок"), @selector(changeHeader:), @"", self);
    header.state = _header ? NSControlStateValueOn : NSControlStateValueOff;
    [m addItem:header];
    [m addItem:MenuIcon(PKL(@"Подобрать ширину столбцов"), @selector(fitColumns:), @"arrow.left.and.right", self)];
    [m popUpMenuPositioningItem:nil
                     atLocation:NSMakePoint(0, sender == _summary ? 0 : NSHeight(_format.bounds) + 3)
                         inView:sender == _summary ? _summary : _format];
}
- (void)showReader {
    if (!self.fileURL)
        return;
    auto panel = [[PKFormat alloc] initRead:self.fileURL];
    auto alert = [NSAlert new];
    alert.messageText = PKL(@"Параметры чтения");
    alert.informativeText =
        PKL(@"Проверьте, как разделены строки и столбцы. Файл откроется заново с выбранными параметрами.");
    alert.accessoryView = panel;
    [alert addButtonWithTitle:PKL(@"Открыть")];
    [alert addButtonWithTitle:PKL(@"Отмена")];
    [alert beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse r) {
                      if (r != NSAlertFirstButtonReturn) {
                          if (!self->_table)
                              [self close];
                          return;
                      }
                      if (![panel valid:self.window]) {
                          if (!self->_table)
                              [self close];
                          return;
                      }
                      [self start:self.fileURL options:panel.options sample:self->_sample];
                  }];
}
- (void)reopenFile:(id)sender {
    if (_busy || !self.fileURL)
        return;
    [self commitControls];
    if (self.dirty) {
        Confirm(
            self.window, PKL(@"Прочитать файл заново?"),
            PKL(@"При повторном открытии несохранённые изменения и история отмены будут потеряны. Сначала можно "
                @"сохранить копию через ⇧⌘S."),
            PKL(@"К параметрам чтения"), ^{
                [self showReader];
            });
    } else
        [self showReader];
}
- (void)outputSettings:(id)sender {
    if (_busy || !_table)
        return;
    [self commitControls];
    auto panel = [[PKFormat alloc] initWrite:_table->output normalized:_table->normalizeLines];
    auto alert = [NSAlert new];
    alert.messageText = PKL(@"Параметры сохранения");
    alert.informativeText =
        PKL(@"Применятся при следующем сохранении. Чтобы получить отдельный файл, нажмите ⇧⌘S.");
    alert.accessoryView = panel;
    [alert addButtonWithTitle:PKL(@"Применить")];
    [alert addButtonWithTitle:PKL(@"Отмена")];
    [alert beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse r) {
                      if (r != NSAlertFirstButtonReturn || ![panel valid:self.window])
                          return;
                      Format f = panel.format;
                      bool normalize = panel.normalize;
                      if (f != self->_table->output || normalize != self->_table->normalizeLines) {
                          [self mutate:PKAction(@"Формат файла")
                                select:self.grid.selection
                                change:[=](Table& t) {
                                    t.output = f;
                                    t.normalizeLines = normalize;
                                }];
                          [self status:PKL(@"Параметры применены. Сохраните файл по ⌘S")];
                          [self focusGrid];
                      }
                  }];
}
- (void)revealFile:(id)sender {
    if (self.fileURL && !_sample)
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[ self.fileURL ]];
}
- (void)finishSaveCallback:(BOOL)success {
    auto callback = std::move(_afterSave);
    _afterSave = {};
    if (callback)
        callback(success);
}
- (void)closeAfterSaving:(std::function<void(bool)>)handler {
    _afterSave = std::move(handler);
    [self saveFile:nil];
}
- (void)saveFile:(id)sender {
    if (_busy || !_table) {
        [self finishSaveCallback:NO];
        return;
    }
    [self commitControls];
    if (!self.fileURL || _sample) {
        [self saveFileAs:sender];
        return;
    }
    if (!self.dirty) {
        [self status:PKL(@"Изменения уже сохранены")];
        [self finishSaveCallback:YES];
        return;
    }
    if (_table->source->malformed) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = PKL(@"В файле есть незакрытая кавычка");
        alert.informativeText = PKL(
            @"Проверьте последнюю запись. Можно сохранить изменения отдельно и оставить оригинал без изменений.");
        [alert addButtonWithTitle:PKL(@"Сохранить как…")];
        [alert addButtonWithTitle:PKL(@"Отмена")];
        [alert addButtonWithTitle:PKL(@"Заменить оригинал")];
        [alert beginSheetModalForWindow:self.window
                      completionHandler:^(NSModalResponse result) {
                          if (result == NSAlertFirstButtonReturn)
                              [self saveFileAs:nil];
                          else if (result == NSAlertThirdButtonReturn)
                              [self write:self.fileURL table:self->_table exportOnly:NO check:YES];
                          else
                              [self finishSaveCallback:NO];
                      }];
        return;
    }
    [self write:self.fileURL table:_table exportOnly:NO check:YES];
}
- (void)saveFileAs:(id)sender {
    if (!_table || _busy) {
        [self finishSaveCallback:NO];
        return;
    }
    [self commitControls];
    [self savePanel:_table suffix:nil];
}
- (void)savePanel:(Snapshot)table suffix:(NSString *)suffix {
    auto dialog = [NSSavePanel savePanel];
    dialog.canCreateDirectories = YES;
    dialog.extensionHidden = NO;
    dialog.allowedContentTypes = table->output.separator == '\t'
                                     ? @[ UTTypeTabSeparatedText, UTTypeCommaSeparatedText ]
                                     : @[ UTTypeCommaSeparatedText, UTTypeTabSeparatedText ];
    dialog.allowsOtherFileTypes = YES;
    dialog.title = suffix ? PKL(@"Экспортировать таблицу") : PKL(@"Сохранить как");
    dialog.prompt = suffix ? PKL(@"Экспортировать") : PKL(@"Сохранить");
    NSString *base = self.fileURL ? self.fileURL.lastPathComponent.stringByDeletingPathExtension : PKL(@"Таблица");
    NSString *ext = table->output.separator == '\t' ? @"tsv" : @"csv";
    dialog.nameFieldStringValue = [NSString
        stringWithFormat:@"%@%@.%@", base, suffix ?: (_sample || !self.fileURL ? @"" : PKL(@" — копия")), ext];
    if (self.fileURL && !_sample)
        dialog.directoryURL = self.fileURL.URLByDeletingLastPathComponent;
#ifdef BLOODCSV_TESTS
    NSString *fixtureDirectory = NSProcessInfo.processInfo.environment[@"PK_FIXTURES"];
    if (fixtureDirectory)
        dialog.directoryURL = [NSURL fileURLWithPath:fixtureDirectory isDirectory:YES];
    dialog.nameFieldStringValue = [NSString stringWithFormat:@"export-%@.csv", NSUUID.UUID.UUIDString];
#endif
    auto options = [[PKFormat alloc] initWrite:table->output normalized:table->normalizeLines];
    dialog.accessoryView = options;
    [dialog
        beginSheetModalForWindow:self.window
               completionHandler:^(NSModalResponse response) {
                   if (response != NSModalResponseOK || ![options valid:self.window]) {
                       [self finishSaveCallback:NO];
                       return;
                   }
                   NSURL *url = dialog.URL.URLByResolvingSymlinksInPath;
                   if (!url.pathExtension.length) {
                       url = [url URLByAppendingPathExtension:options.format.separator == '\t' ? @"tsv" : @"csv"];
                       if ([NSFileManager.defaultManager fileExistsAtPath:url.path]) {
                           Alert(self.window, PKL(@"Выберите новое имя"),
                                 PKL(@"Файл с этим расширением уже существует. Укажите полное имя с расширением в "
                                     @"диалоге сохранения."));
                           [self finishSaveCallback:NO];
                           return;
                       }
                   }
                   if ((suffix || self->_sample) && [url.path isEqualToString:self.fileURL.path]) {
                       Alert(self.window, PKL(@"Выберите другой файл"), PKL(@"Оригинал останется без изменений."));
                       [self finishSaveCallback:NO];
                       return;
                   }
                   auto f = options.format;
                   if ([url.pathExtension.lowercaseString isEqualToString:@"tsv"] &&
                       f.separator == table->output.separator)
                       f.separator = '\t';
                   auto output = std::make_shared<Table>(*table);
                   output->output = f;
                   output->normalizeLines = options.normalize;
                   [self write:url
                            table:output
                       exportOnly:suffix != nil
                            check:[url.path isEqualToString:self.fileURL.path]];
               }];
}
- (void)saveSelection:(id)sender {
    if (!_table || _busy || !_grid.rowCount)
        return;
    [self commitControls];
    auto t = std::make_shared<Table>(*_table);
    auto s = _grid.selection;
    std::vector<Id> rows, cols;
    rows.reserve(s.height());
    cols.reserve(s.width());
    for (Id i = s.top(); i <= s.bottom(); ++i)
        rows.push_back(_table->rows[[_grid physical:i]]);
    for (Id i = s.left(); i <= s.right(); ++i)
        cols.push_back(_table->cols[i]);
    t->rows.project(std::move(rows));
    t->cols.project(std::move(cols));
    [self savePanel:t suffix:PKL(@" — выделение")];
}
- (void)exportVisible:(id)sender {
    if (!_table || _busy || _waitingFind || !_grid.filtered || !_grid.rowCount)
        return;
    [self commitControls];
    auto visible = _grid.visibleRows;
    if (!visible || _waitingFind)
        return;
    auto t = std::make_shared<Table>(*_table);
    std::vector<Id> rows;
    rows.reserve(visible->rows.size() + 1);
    if (_header)
        rows.push_back(_table->rows[0]);
    for (Id r : visible->rows)
        rows.push_back(_table->rows[r]);
    t->rows.project(std::move(rows));
    [self savePanel:t suffix:PKL(@" — фильтр")];
}
- (void)conflict:(NSURL *)url snapshot:(Snapshot)table {
    auto alert = [NSAlert new];
    alert.messageText = PKL(@"Файл на диске изменился");
    alert.informativeText = PKL(@"Изменения другой программы могут быть потеряны. Сохраните эту версию под другим "
                                @"именем или подтвердите замену.");
    [alert addButtonWithTitle:PKL(@"Сохранить как…")];
    [alert addButtonWithTitle:PKL(@"Отмена")];
    auto overwrite = [alert addButtonWithTitle:PKL(@"Заменить")];
    overwrite.hasDestructiveAction = YES;
    [alert beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse response) {
                      if (response == NSAlertFirstButtonReturn)
                          [self savePanel:table suffix:nil];
                      else if (response == NSAlertThirdButtonReturn)
                          [self write:url table:table exportOnly:NO check:NO];
                      else
                          [self finishSaveCallback:NO];
                  }];
}
- (void)write:(NSURL *)url table:(Snapshot)table exportOnly:(BOOL)exportOnly check:(BOOL)check {
    if (_busy || !table || !url) {
        [self finishSaveCallback:NO];
        return;
    }
    auto token = [self begin:PKL(@"Сохранение…")];
    _saving = YES;
    auto path = string(url.fileSystemRepresentation);
    std::optional<Stamp> expected;
    try {
        if (check)
            expected = _stamp;
        else if ([NSFileManager.defaultManager fileExistsAtPath:url.path])
            expected = statFile(path);
        else
            expected = Stamp{};
    } catch (const std::exception& e) {
        _saving = NO;
        [self end:token];
        Alert(self.window, PKL(@"Не удалось проверить файл"), NSStr(e.what()));
        [self finishSaveCallback:NO];
        return;
    }
    Worker(^{
        try {
            auto stamp = saveUserFile(*table, path, expected, token);
            Main(^{
                self->_saving = NO;
                if (![self end:token])
                    return;
                if (!exportOnly) {
                    self->_sample = NO;
                    self->_fileURL = url;
                    self->_stamp = stamp;
                    const bool swapped = self->_table != table;
                    self->_recentBytes = stamp.size;
                    self->_saved = table;
                    self->_table = table;
                    if (swapped) {
                        // Save As can change the encoding but preserves the visible selection.
                        [self.grid updateCellIn:table row:0 column:0];
                        if (self->_waitingFind)
                            [self refreshFind:NO];
                    }
                    [self refresh];
                }
                [self.coordinator rememberURL:url];
                [self status:exportOnly ? PKL(@"Экспорт завершён") : PKL(@"Сохранено")];
                [self finishSaveCallback:YES];
            });
        } catch (const Cancelled&) {
            Main(^{
                self->_saving = NO;
                [self end:token];
                [self finishSaveCallback:NO];
            });
        } catch (const Conflict& e) {
            NSString *why = NSStr(e.what());
            Main(^{
                self->_saving = NO;
                if (![self end:token])
                    return;
                if (check)
                    [self conflict:url snapshot:table];
                else {
                    Alert(self.window, PKL(@"Сохранение отменено"), why);
                    [self finishSaveCallback:NO];
                }
            });
        } catch (const std::exception& e) {
            NSString *why = NSStr(e.what());
            Main(^{
                self->_saving = NO;
                if ([self end:token]) {
                    Alert(self.window, PKL(@"Не удалось сохранить файл"), why);
                    [self finishSaveCallback:NO];
                }
            });
        }
    });
}
@end
