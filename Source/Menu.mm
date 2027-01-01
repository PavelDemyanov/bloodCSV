#import "App.h"

static NSMenu *section(NSMenu *root, NSString *title) {
    auto item = [NSMenuItem new];
    item.title = title;
    [root addItem:item];
    auto m = [[NSMenu alloc] initWithTitle:title];
    item.submenu = m;
    return m;
}
static void divider(NSMenu *menu) {
    [menu addItem:NSMenuItem.separatorItem];
}

@implementation PKApp (Menus)
- (void)menus {
    auto root = [NSMenu new];
    auto app = section(root, @"bloodCSV");
    NSEventModifierFlags cmd = NSEventModifierFlagCommand, shift = cmd | NSEventModifierFlagShift,
                         opt = cmd | NSEventModifierFlagOption;
    [app addItem:Item(@"О программе «bloodCSV»", @selector(showAbout:), @"", self)];
    divider(app);
    NSApp.servicesMenu = section(app, @"Службы");
    divider(app);
    [app addItem:Item(@"Скрыть «bloodCSV»", @selector(hide:), @"h", NSApp)];
    [app addItem:Item(@"Скрыть остальные", @selector(hideOtherApplications:), @"h", NSApp, opt)];
    [app addItem:Item(@"Показать все", @selector(unhideAllApplications:), @"", NSApp)];
    divider(app);
    [app addItem:Item(@"Завершить «bloodCSV»", @selector(terminate:), @"q", NSApp)];
    auto file = section(root, @"Файл");
    [file addItem:Item(@"Новая таблица", @selector(newDocument:), @"n", self)];
    [file addItem:Item(@"Открыть…", @selector(openDocument:), @"o", self)];
    self.recent = section(file, @"Открыть недавние");
    self.recent.delegate = self;
    [file addItem:Item(@"Открыть пример", @selector(openDemo:), @"", self)];
    [file addItem:Item(@"Открыть пример журнала", @selector(openLog:), @"", self)];
    divider(file);
    [file addItem:Item(@"Закрыть окно", @selector(performClose:), @"w")];
    [file addItem:Item(@"Сохранить", @selector(saveFile:), @"s")];
    [file addItem:Item(@"Сохранить как…", @selector(saveFileAs:), @"s", nil, shift)];
    [file addItem:Item(@"Экспорт выделения…", @selector(saveSelection:))];
    [file addItem:Item(@"Экспорт отфильтрованных строк…", @selector(exportVisible:))];
    divider(file);
    [file addItem:Item(@"Параметры чтения…", @selector(reopenFile:))];
    [file addItem:Item(@"Параметры сохранения…", @selector(outputSettings:))];
    [file addItem:Item(@"Показать в Finder", @selector(revealFile:), @"r", nil, shift)];
    auto edit = section(root, @"Правка");
    [edit addItem:Item(@"Отменить", @selector(undoChange:), @"z")];
    [edit addItem:Item(@"Повторить", @selector(redoChange:), @"z", nil, shift)];
    divider(edit);
    [edit addItem:Item(@"Вырезать", @selector(cut:), @"x")];
    [edit addItem:Item(@"Скопировать", @selector(copy:), @"c")];
    [edit addItem:Item(@"Скопировать как CSV", @selector(copyCSV:), @"c", nil, shift)];
    [edit addItem:Item(@"Вставить", @selector(paste:), @"v")];
    [edit addItem:Item(@"Вставить как CSV", @selector(pasteCSV:), @"v", nil, shift)];
    [edit addItem:Item(@"Очистить ячейки", @selector(clearCells:))];
    divider(edit);
    [edit addItem:Item(@"Выделить всё", @selector(selectAll:), @"a")];
    [edit addItem:Item(@"Выделить строку", @selector(selectRow:))];
    [edit addItem:Item(@"Выделить столбец", @selector(selectColumn:))];
    divider(edit);
    [edit addItem:Item(@"Редактировать ячейку", @selector(editCell:))];
    [edit addItem:Item(@"Полный текст ячейки…", @selector(openCellSheet:))];
    [edit addItem:Item(@"Заполнить вниз", @selector(fillDown:), @"d")];
    auto grid = section(root, @"Таблица");
    [grid addItem:Item(@"Первая строка — заголовок", @selector(changeHeader:), @"h", nil, shift)];
    [grid addItem:Item(@"Изменить заголовок…", @selector(renameColumn:))];
    divider(grid);
    [grid addItem:Item(@"Добавить строку выше", @selector(rowAbove:), @"r", nil, opt)];
    [grid addItem:Item(@"Добавить строку ниже", @selector(rowBelow:), @"r")];
    [grid addItem:Item(@"Дублировать строки", @selector(duplicateRows:), @"d", nil, shift)];
    [grid addItem:Item(@"Удалить строки", @selector(removeRows:))];
    divider(grid);
    [grid addItem:Item(@"Добавить столбец слева", @selector(columnLeft:), @"k", nil, opt)];
    [grid addItem:Item(@"Добавить столбец справа", @selector(columnRight:), @"k")];
    [grid addItem:Item(@"Удалить столбцы", @selector(removeColumns:))];
    divider(grid);
    [grid addItem:Item(@"Вставить ячейки со сдвигом вправо", @selector(insertCells:))];
    [grid addItem:Item(@"Удалить ячейки со сдвигом влево", @selector(removeCells:))];
    divider(grid);
    [grid addItem:Item(@"Сортировать по возрастанию", @selector(sortAscending:))];
    [grid addItem:Item(@"Сортировать по убыванию", @selector(sortDescending:))];
    auto data = section(root, @"Данные");
    [data addItem:Item(@"Массовая правка…", @selector(openStudio:), @"m", nil, shift)];
    auto tool = [&](NSString *title, NSString *op) {
        auto item = Item(title, @selector(openDataTool:));
        item.representedObject = op;
        [data addItem:item];
    };
    tool(@"Фильтр по условиям…", @"filter");
    tool(@"Заменить по словарю…", @"dict");
    tool(@"Преобразовать по примеру…", @"example");
    tool(@"Вычисляемый столбец…", @"formula");
    tool(@"Найти дубликаты…", @"dedup");
    tool(@"Проверить данные…", @"validate");
    divider(data);
    tool(@"Сравнить таблицы…", @"compare");
    tool(@"Объединить файлы…", @"merge");
    tool(@"Разделить файл…", @"splitFiles");
    [data addItem:Item(@"Рецепты и обработка папки…", @selector(openRecipes:), @"b", nil, opt)];
    divider(data);
    [data addItem:Item(@"Графики…", @selector(openCharts:), @"g", nil, opt)];
    tool(@"Карта маршрута…", @"map");
    tool(@"Синхронизировать по времени…", @"sync");
    tool(@"Помощник…", @"assistant");
    auto find = section(root, @"Поиск");
    [find addItem:Item(@"Найти…", @selector(findText:), @"f")];
    [find addItem:Item(@"Найти такое же значение", @selector(findSelection:), @"e")];
    [find addItem:Item(@"Значения столбца…", @selector(inspectColumn:), @"i", nil, opt)];
    [find addItem:Item(@"Искать в выбранном столбце…", @selector(findInColumn:))];
    [find addItem:Item(@"Фильтр столбца…", @selector(filterCurrentColumn:))];
    [find addItem:Item(@"Снять все фильтры", @selector(clearFilters:))];
    [find addItem:Item(@"Фильтр по значению ячейки", @selector(filterValue:), @"e", nil, shift)];
    [find addItem:Item(@"Найти и заменить…", @selector(findAndReplace:), @"f", nil, opt)];
    [find addItem:Item(@"Следующее совпадение", @selector(nextMatch:), @"g")];
    [find addItem:Item(@"Предыдущее совпадение", @selector(previousMatch:), @"g", nil, shift)];
    [find addItem:Item(@"Показать только совпадения", @selector(filterResults:), @"f", nil, shift)];
    [find addItem:Item(@"Завершить поиск", @selector(closeFind:))];
    divider(find);
    [find addItem:Item(@"Перейти к ячейке…", @selector(goTo:), @"l")];
    auto view = section(root, @"Вид");
    [view addItem:Item(@"Увеличить", @selector(zoomIn:), @"=")];
    [view addItem:Item(@"Уменьшить", @selector(zoomOut:), @"-")];
    [view addItem:Item(@"Масштаб 100%", @selector(zoomReset:), @"0")];
    divider(view);
    [view addItem:Item(@"Подобрать ширину столбца", @selector(autoSizeColumn:))];
    [view addItem:Item(@"Подобрать ширину всех столбцов", @selector(fitColumns:))];
    divider(view);
    [view
        addItem:Item(@"На весь экран", @selector(toggleFullScreen:), @"f", nil, cmd | NSEventModifierFlagControl)];
    auto window = section(root, @"Окно");
    NSApp.windowsMenu = window;
    [window addItem:Item(@"Свернуть", @selector(performMiniaturize:), @"m")];
    [window addItem:Item(@"Изменить масштаб", @selector(performZoom:))];
    [window addItem:Item(@"Все окна на передний план", @selector(arrangeInFront:), @"", NSApp)];
    divider(window);
    [window addItem:Item(@"Начальный экран", @selector(startScreen:), @"", self)];
    auto help = section(root, @"Справка");
    NSApp.helpMenu = help;
    [help addItem:Item(@"Управление и сочетания клавиш", @selector(showShortcuts:), @"/", self, shift)];
    [help addItem:Item(@"Открыть пример", @selector(openDemo:), @"", self)];
    [help addItem:Item(@"Открыть пример журнала", @selector(openLog:), @"", self)];
    divider(help);
    [help addItem:Item(@"bloodCSV на GitHub", @selector(openProject:), @"", self)];
    NSApp.mainMenu = root;
}
- (void)openProject:(id)sender {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://github.com/PavelDemyanov/bloodCSV"]];
}
- (void)showAbout:(id)sender {
    auto credits = [[NSAttributedString alloc]
        initWithString:@"Нативный редактор CSV и TSV\nЯдро Blood 0.0.30  ·  Apple Silicon"
            attributes:@{
                NSFontAttributeName : Font(12),
                NSForegroundColorAttributeName : NSColor.secondaryLabelColor
            }];
    [NSApp orderFrontStandardAboutPanelWithOptions:@{NSAboutPanelOptionCredits : credits}];
}
- (void)showShortcuts:(id)sender {
    auto alert = [NSAlert new];
    alert.messageText = @"bloodCSV";
    alert.informativeText = @"Начните печатать, чтобы заменить значение. Двойной щелчок открывает ячейку для "
                            @"правки. Стрелка в заголовке открывает фильтр.";
    NSArray *rows = @[
        @[ @"Подтвердить ввод или отменить", @"↩   /   Esc" ],
        @[ @"Следующая или предыдущая ячейка", @"Tab   /   ⇧Tab" ],
        @[ @"Фильтр столбца", @"⌥↓" ],
        @[ @"По значению в строке или снять фильтр", @"⌥ + щелчок по ∨" ],
        @[ @"Массовая правка", @"⇧⌘M" ],
        @[ @"Графики и рецепты", @"⌥⌘G   /   ⌥⌘B" ],
        @[ @"Открыть файл или создать таблицу", @"⌘O   /   ⌘N" ],
        @[ @"Сохранить или сохранить как…", @"⌘S   /   ⇧⌘S" ],
        @[ @"Найти или заменить", @"⌘F   /   ⌥⌘F" ],
        @[ @"Следующее или предыдущее совпадение", @"⌘G   /   ⇧⌘G" ],
        @[ @"Значения столбца и число повторений", @"⌥⌘I" ],
        @[ @"Найти значение или включить его фильтр", @"⌘E   /   ⇧⌘E" ],
        @[ @"Показать только совпадения", @"⇧⌘F" ],
        @[ @"К адресу ячейки или номеру строки", @"⌘L" ],
        @[ @"К первой или последней строке", @"⌘↑   /   ⌘↓" ],
        @[ @"Расширить выделение", @"⇧ + стрелки" ],
        @[ @"Редактировать или открыть полный текст", @"↩   /   ⌥↩" ],
        @[ @"Добавить строку снизу или столбец справа", @"⌘R   /   ⌘K" ],
        @[ @"Вставить текст как CSV", @"⇧⌘V" ],
        @[ @"Заполнить выделение вниз", @"⌘D" ],
        @[ @"Отменить или повторить", @"⌘Z   /   ⇧⌘Z" ]
    ];
    auto box = [[PKFlipped alloc] initWithFrame:NSMakeRect(0, 0, 458, rows.count * 25 + 6)];
    for (NSUInteger i = 0; i < rows.count; i++) {
        auto l = Label(rows[i][0], 12.5), r = Label(rows[i][1], 13, NSFontWeightMedium, Accent());
        r.alignment = NSTextAlignmentRight;
        l.frame = NSMakeRect(0, i * 25 + 4, 330, 20);
        r.frame = NSMakeRect(331, i * 25 + 3, 122, 20);
        [box addSubview:l];
        [box addSubview:r];
    }
    auto scroll = [[NSScrollView alloc]
        initWithFrame:NSMakeRect(0, 0, 476, MIN(401, NSHeight(NSScreen.mainScreen.visibleFrame) - 324))];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.drawsBackground = NO;
    scroll.documentView = box;
    alert.accessoryView = scroll;
    [alert addButtonWithTitle:@"Готово"];
    if (NSApp.keyWindow)
        [alert beginSheetModalForWindow:NSApp.keyWindow completionHandler:nil];
    else
        [alert runModal];
}
@end
