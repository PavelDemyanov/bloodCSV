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
    [app addItem:Item(PKL(@"О программе «bloodCSV»"), @selector(showAbout:), @"", self)];
    divider(app);
    [app addItem:Item(PKL(@"Настройки…"), @selector(showSettings:), @",", self)];
    self.csvMenuItem = Item(PKL(@"Открывать CSV по умолчанию…"), @selector(configureCSV:), @"", self);
    [app addItem:self.csvMenuItem];
    app.delegate = self;
    divider(app);
    NSApp.servicesMenu = section(app, PKL(@"Службы"));
    divider(app);
    [app addItem:Item(PKL(@"Скрыть «bloodCSV»"), @selector(hide:), @"h", NSApp)];
    [app addItem:Item(PKL(@"Скрыть остальные"), @selector(hideOtherApplications:), @"h", NSApp, opt)];
    [app addItem:Item(PKL(@"Показать все"), @selector(unhideAllApplications:), @"", NSApp)];
    divider(app);
    [app addItem:Item(PKL(@"Завершить «bloodCSV»"), @selector(terminate:), @"q", NSApp)];
    // AppKit represents Command-Shift-letter shortcuts by the uppercase equivalent.
    auto file = section(root, PKL(@"Файл"));
    [file addItem:Item(PKL(@"Новая таблица"), @selector(newDocument:), @"n", self)];
    [file addItem:Item(PKL(@"Открыть…"), @selector(openDocument:), @"o", self)];
    self.recent = section(file, PKL(@"Открыть недавние"));
    self.recent.delegate = self;
    [file addItem:Item(PKL(@"Открыть пример"), @selector(openDemo:), @"", self)];
    [file addItem:Item(PKL(@"Открыть пример журнала"), @selector(openLog:), @"", self)];
    divider(file);
    [file addItem:Item(PKL(@"Закрыть окно"), @selector(performClose:), @"w")];
    [file addItem:Item(PKL(@"Сохранить"), @selector(saveFile:), @"s")];
    [file addItem:Item(PKL(@"Сохранить как…"), @selector(saveFileAs:), @"S")];
    [file addItem:Item(PKL(@"Экспорт выделения…"), @selector(saveSelection:))];
    [file addItem:Item(PKL(@"Экспорт отфильтрованных строк…"), @selector(exportVisible:))];
    divider(file);
    [file addItem:Item(PKL(@"Параметры чтения…"), @selector(reopenFile:))];
    [file addItem:Item(PKL(@"Параметры сохранения…"), @selector(outputSettings:))];
    [file addItem:Item(PKL(@"Показать в Finder"), @selector(revealFile:), @"R")];
    auto edit = section(root, PKL(@"Правка"));
    [edit addItem:Item(PKL(@"Отменить"), @selector(undoChange:), @"z")];
    [edit addItem:Item(PKL(@"Повторить"), @selector(redoChange:), @"Z")];
    divider(edit);
    [edit addItem:Item(PKL(@"Вырезать"), @selector(cut:), @"x")];
    [edit addItem:Item(PKL(@"Скопировать"), @selector(copy:), @"c")];
    [edit addItem:Item(PKL(@"Скопировать как CSV"), @selector(copyCSV:), @"C")];
    [edit addItem:Item(PKL(@"Вставить"), @selector(paste:), @"v")];
    [edit addItem:Item(PKL(@"Вставить как CSV"), @selector(pasteCSV:), @"V")];
    [edit addItem:Item(PKL(@"Очистить ячейки"), @selector(clearCells:))];
    divider(edit);
    [edit addItem:Item(PKL(@"Выделить всё"), @selector(selectAll:), @"a")];
    [edit addItem:Item(PKL(@"Выделить строку"), @selector(selectRow:))];
    [edit addItem:Item(PKL(@"Выделить столбец"), @selector(selectColumn:))];
    divider(edit);
    [edit addItem:Item(PKL(@"Редактировать ячейку"), @selector(editCell:))];
    [edit addItem:Item(PKL(@"Полный текст ячейки…"), @selector(openCellSheet:))];
    [edit addItem:Item(PKL(@"Заполнить вниз"), @selector(fillDown:), @"d")];
    auto grid = section(root, PKL(@"Таблица"));
    [grid addItem:Item(PKL(@"Первая строка — заголовок"), @selector(changeHeader:), @"H")];
    [grid addItem:Item(PKL(@"Изменить заголовок…"), @selector(renameColumn:))];
    divider(grid);
    [grid addItem:Item(PKL(@"Добавить строку выше"), @selector(rowAbove:), @"r", nil, opt)];
    [grid addItem:Item(PKL(@"Добавить строку ниже"), @selector(rowBelow:), @"r")];
    [grid addItem:Item(PKL(@"Дублировать строки"), @selector(duplicateRows:), @"D")];
    [grid addItem:Item(PKL(@"Удалить строки"), @selector(removeRows:))];
    divider(grid);
    [grid addItem:Item(PKL(@"Добавить столбец слева"), @selector(columnLeft:), @"k", nil, opt)];
    [grid addItem:Item(PKL(@"Добавить столбец справа"), @selector(columnRight:), @"k")];
    [grid addItem:Item(PKL(@"Удалить столбцы"), @selector(removeColumns:))];
    divider(grid);
    [grid addItem:Item(PKL(@"Вставить ячейки со сдвигом вправо"), @selector(insertCells:))];
    [grid addItem:Item(PKL(@"Удалить ячейки со сдвигом влево"), @selector(removeCells:))];
    divider(grid);
    [grid addItem:Item(PKL(@"Сортировать по возрастанию"), @selector(sortAscending:))];
    [grid addItem:Item(PKL(@"Сортировать по убыванию"), @selector(sortDescending:))];
    auto data = section(root, PKL(@"Данные"));
    [data addItem:Item(PKL(@"Массовая правка…"), @selector(openStudio:), @"M")];
    auto tool = [&](NSString *title, NSString *op) {
        auto item = Item(title, @selector(openDataTool:));
        item.representedObject = op;
        [data addItem:item];
    };
    tool(PKL(@"Фильтр по условиям…"), @"filter");
    tool(PKL(@"Заменить по словарю…"), @"dict");
    tool(PKL(@"Преобразовать по примеру…"), @"example");
    tool(PKL(@"Вычисляемый столбец…"), @"formula");
    tool(PKL(@"Найти дубликаты…"), @"dedup");
    tool(PKL(@"Проверить данные…"), @"validate");
    divider(data);
    tool(PKL(@"Сравнить таблицы…"), @"compare");
    tool(PKL(@"Объединить файлы…"), @"merge");
    tool(PKL(@"Разделить файл…"), @"splitFiles");
    [data addItem:Item(PKL(@"Рецепты и обработка папки…"), @selector(openRecipes:), @"b", nil, opt)];
    divider(data);
    [data addItem:Item(PKL(@"Графики…"), @selector(openCharts:), @"g", nil, opt)];
    tool(PKL(@"Карта маршрута…"), @"map");
    tool(PKL(@"Синхронизировать по времени…"), @"sync");
    tool(PKL(@"Помощник…"), @"assistant");
    auto find = section(root, PKL(@"Поиск"));
    [find addItem:Item(PKL(@"Найти…"), @selector(findText:), @"f")];
    [find addItem:Item(PKL(@"Найти такое же значение"), @selector(findSelection:), @"e")];
    [find addItem:Item(PKL(@"Значения столбца…"), @selector(inspectColumn:), @"i", nil, opt)];
    [find addItem:Item(PKL(@"Искать в выбранном столбце…"), @selector(findInColumn:))];
    [find addItem:Item(PKL(@"Фильтр столбца…"), @selector(filterCurrentColumn:))];
    [find addItem:Item(PKL(@"Снять все фильтры"), @selector(clearFilters:))];
    [find addItem:Item(PKL(@"Фильтр по значению ячейки"), @selector(filterValue:), @"E")];
    [find addItem:Item(PKL(@"Найти и заменить…"), @selector(findAndReplace:), @"f", nil, opt)];
    [find addItem:Item(PKL(@"Следующее совпадение"), @selector(nextMatch:), @"g")];
    [find addItem:Item(PKL(@"Предыдущее совпадение"), @selector(previousMatch:), @"G")];
    [find addItem:Item(PKL(@"Показать только совпадения"), @selector(filterResults:), @"F")];
    [find addItem:Item(PKL(@"Завершить поиск"), @selector(closeFind:))];
    divider(find);
    [find addItem:Item(PKL(@"Перейти к ячейке…"), @selector(goTo:), @"l")];
    auto view = section(root, PKL(@"Вид"));
    [view addItem:Item(PKL(@"Увеличить"), @selector(zoomIn:), @"=")];
    [view addItem:Item(PKL(@"Уменьшить"), @selector(zoomOut:), @"-")];
    [view addItem:Item(PKL(@"Масштаб 100%"), @selector(zoomReset:), @"0")];
    divider(view);
    [view addItem:Item(PKL(@"Подобрать ширину столбца"), @selector(autoSizeColumn:))];
    [view addItem:Item(PKL(@"Подобрать ширину всех столбцов"), @selector(fitColumns:))];
    divider(view);
    [view addItem:Item(PKL(@"На весь экран"), @selector(toggleFullScreen:), @"f", nil,
                       cmd | NSEventModifierFlagControl)];
    auto window = section(root, PKL(@"Окно"));
    NSApp.windowsMenu = window;
    [window addItem:Item(PKL(@"Свернуть"), @selector(performMiniaturize:), @"m")];
    [window addItem:Item(PKL(@"Изменить масштаб"), @selector(performZoom:))];
    [window addItem:Item(PKL(@"Все окна на передний план"), @selector(arrangeInFront:), @"", NSApp)];
    divider(window);
    [window addItem:Item(PKL(@"Начальный экран"), @selector(startScreen:), @"", self)];
    auto help = section(root, PKL(@"Справка"));
    NSApp.helpMenu = help;
    [help addItem:Item(PKL(@"Управление и сочетания клавиш"), @selector(showShortcuts:), @"/", self, shift)];
    [help addItem:Item(PKL(@"Открыть пример"), @selector(openDemo:), @"", self)];
    [help addItem:Item(PKL(@"Открыть пример журнала"), @selector(openLog:), @"", self)];
    divider(help);
    [help addItem:Item(PKL(@"Поддержка bloodCSV"), @selector(openSupport:), @"", self)];
    [help addItem:Item(PKL(@"Политика конфиденциальности"), @selector(openPrivacy:), @"", self)];
    [help addItem:Item(PKL(@"bloodCSV на GitHub"), @selector(openProject:), @"", self)];
    NSApp.mainMenu = root;
}
- (void)openSupport:(id)sender {
    NSString *url =
        pk::english() ? @"https://bloodcsv.vercel.app/#contact" : @"https://bloodcsv.vercel.app/ru.html#contact";
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:url]];
}
- (void)openPrivacy:(id)sender {
    NSString *url = pk::english() ? @"https://bloodcsv.vercel.app/privacy.html"
                                  : @"https://bloodcsv.vercel.app/privacy-ru.html";
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:url]];
}
- (void)openProject:(id)sender {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://github.com/PavelDemyanov/bloodCSV"]];
}
- (void)showAbout:(id)sender {
    auto credits = [[NSAttributedString alloc]
        initWithString:PKL(@"Нативный редактор CSV и TSV\nЯдро Blood 0.0.30  ·  Apple Silicon")
            attributes:@{
                NSFontAttributeName : Font(12),
                NSForegroundColorAttributeName : NSColor.secondaryLabelColor
            }];
    [NSApp orderFrontStandardAboutPanelWithOptions:@{NSAboutPanelOptionCredits : credits}];
}
- (void)showShortcuts:(id)sender {
    auto alert = [NSAlert new];
    alert.messageText = @"bloodCSV";
    alert.informativeText = PKL(@"Начните печатать, чтобы заменить значение. Двойной щелчок открывает ячейку для "
                                @"правки. Стрелка в заголовке открывает фильтр.");
    NSArray *rows = @[
        @[ PKL(@"Подтвердить ввод или отменить"), @"↩   /   Esc" ],
        @[ PKL(@"Следующая или предыдущая ячейка"), @"Tab   /   ⇧Tab" ],
        @[ PKL(@"Фильтр столбца"), @"⌥↓" ],
        @[ PKL(@"По значению в строке или снять фильтр"), PKL(@"⌥ + щелчок по ∨") ],
        @[ PKL(@"Массовая правка"), @"⇧⌘M" ],
        @[ PKL(@"Графики и рецепты"), @"⌥⌘G   /   ⌥⌘B" ],
        @[ PKL(@"Открыть файл или создать таблицу"), @"⌘O   /   ⌘N" ],
        @[ PKL(@"Сохранить или сохранить как…"), @"⌘S   /   ⇧⌘S" ],
        @[ PKL(@"Найти или заменить"), @"⌘F   /   ⌥⌘F" ],
        @[ PKL(@"Следующее или предыдущее совпадение"), @"⌘G   /   ⇧⌘G" ],
        @[ PKL(@"Значения столбца и число повторений"), @"⌥⌘I" ],
        @[ PKL(@"Найти значение или включить его фильтр"), @"⌘E   /   ⇧⌘E" ],
        @[ PKL(@"Показать только совпадения"), @"⇧⌘F" ],
        @[ PKL(@"К адресу ячейки или номеру строки"), @"⌘L" ],
        @[ PKL(@"К первой или последней строке"), @"⌘↑   /   ⌘↓" ],
        @[ PKL(@"Расширить выделение"), PKL(@"⇧ + стрелки") ],
        @[ PKL(@"Редактировать или открыть полный текст"), @"↩   /   ⌥↩" ],
        @[ PKL(@"Добавить строку снизу или столбец справа"), @"⌘R   /   ⌘K" ],
        @[ PKL(@"Вставить текст как CSV"), @"⇧⌘V" ],
        @[ PKL(@"Заполнить выделение вниз"), @"⌘D" ],
        @[ PKL(@"Масштаб трекпадом"), PKL(@"Два пальца") ],
        @[ PKL(@"Масштаб и возврат к 100%"), @"⌘+   ⌘−   ⌘0" ],
        @[ PKL(@"Настройки"), @"⌘," ],
        @[ PKL(@"Отменить или повторить"), @"⌘Z   /   ⇧⌘Z" ]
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
    [alert addButtonWithTitle:PKL(@"Готово")];
    if (NSApp.keyWindow)
        [alert beginSheetModalForWindow:NSApp.keyWindow completionHandler:nil];
    else
        [alert runModal];
}
@end
