// A controlled NSWorkspace stand-in. The integration suite never switches real file handlers.
@interface PKTestWorkspace : NSObject
@property NSURL *current, *prior;
@property BOOL reject;
@property NSUInteger writes;
@end
@implementation PKTestWorkspace
- (NSURL *)URLForApplicationToOpenContentType:(UTType *)type {
    CHECK([type isEqual:UTTypeCommaSeparatedText]);
    return self.current;
}
- (NSURL *)URLForApplicationWithBundleIdentifier:(NSString *)identifier {
    CHECK([identifier isEqual:[NSBundle bundleWithURL:self.prior].bundleIdentifier]);
    return self.prior;
}
- (void)setDefaultApplicationAtURL:(NSURL *)app
                 toOpenContentType:(UTType *)type
                 completionHandler:(void (^)(NSError *))callback {
    CHECK([type isEqual:UTTypeCommaSeparatedText]);
    ++_writes;
    if (_reject)
        callback([NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]);
    else {
        _current = app;
        callback(nil);
    }
}
@end

static NSControl *named(NSView *view, NSString *name) {
    if ([view.identifier isEqual:name])
        return (NSControl *)view;
    for (NSView *child in view.subviews)
        if (NSControl *found = named(child, name))
            return found;
    return nil;
}
static void verifyCSVAssociation() {
    auto workspace = [PKTestWorkspace new];
    auto original = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.apple.finder"];
    CHECK(original && NSBundle.mainBundle.bundleIdentifier);
    workspace.current = workspace.prior = original;
    auto defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:@"PreviousCSVApplicationIdentifier"];
    auto association = [[PKCSVAssociation alloc] initWithWorkspace:(NSWorkspace *)workspace
                                                       application:NSBundle.mainBundle
                                                          defaults:defaults];
    session.csvAssociation = association;
    [session startScreen:nil];
    CHECK(!workspace.writes && !association.changing && !association.previousApplication);
    [session.csvWelcomeButton performClick:nil];
    NSWindow *win = [(NSWindowController *)session.settings window];
    NSButton *button = (NSButton *)named(win.contentView, @"associateCSV");
    CHECK(win.visible && button.enabled && !session.csvMenuItem.state);
    CHECK([button.title isEqual:@"Сделать основной"]);
    workspace.reject = YES;
    [button sendAction:button.action to:button.target];
    CHECK(!button.enabled && association.changing && workspace.writes == 1);
    [association changeFrom:original
                         to:association.applicationURL
                 completion:^(NSError *err) {
                     CHECK(err && workspace.writes == 1);
                 }];
    Main(^{
        CHECK(button.enabled && !association.changing && !association.previousApplication && !win.attachedSheet);
        CHECK([association.currentApplication isEqual:original]);
        workspace.reject = NO;
        [button sendAction:button.action to:button.target];
        CHECK(workspace.writes == 2);
        Main(^{
            CHECK([association isOurApplication:association.currentApplication]);
            CHECK([association.previousApplication isEqual:original]);
            CHECK(session.csvMenuItem.state && [button.title isEqual:@"Вернуть прежнюю…"]);
            PKResetPreferences();
            CHECK([association.previousApplication isEqual:original] && workspace.writes == 2);
            [association changeFrom:original
                                 to:association.applicationURL
                         completion:^(NSError *err) {
                             CHECK(err && workspace.writes == 2);
                         }];
            [association changeFrom:association.currentApplication
                                 to:association.previousApplication
                         completion:^(NSError *err) {
                             CHECK(!err && workspace.writes == 3 && !association.previousApplication);
                             CHECK([association.currentApplication isEqual:original]);
                             [session refreshCSVPreference];
                             CHECK(session.csvMenuItem.state == NSControlStateValueOff);
                             done();
                         }];
        });
    });
}

@interface PKGrid (GestureQA)
- (void)pinch:(NSMagnificationGestureRecognizer *)gesture;
@end
@interface PKPinchInput : NSMagnificationGestureRecognizer
@property NSGestureRecognizerState phase;
@property NSPoint point;
@property CGFloat delta;
@end
@implementation PKPinchInput
- (NSPoint)locationInView:(NSView *)view {
    return _point;
}
- (NSGestureRecognizerState)state {
    return _phase;
}
- (CGFloat)magnification {
    return _delta;
}
@end

@implementation PKEditor (PreferencesQA)
- (void)verifyPinch {
    CHECK(_grid.rowCount == 1123421 && _grid.zoom == 1);
    CHECK(_grid.gestureRecognizers.count &&
          [_grid.gestureRecognizers.firstObject isKindOfClass:NSMagnificationGestureRecognizer.class]);
    CHECK(!_grid.scroll.allowsMagnification);
    [self.window setContentSize:NSMakeSize(900, 600)];
    [self.window layoutIfNeeded];
    auto clip = _grid.scroll.contentView;
    auto top = 1000000u;
    [clip scrollToPoint:NSMakePoint(0, top * 30)];
    auto input = [PKPinchInput new];
    input.point = NSMakePoint(NSMinX(_grid.scroll.frame) + 294, NSMinY(_grid.scroll.frame) + 218);
    auto previous = self.table;
    auto dispatch = [&](NSGestureRecognizerState phase, CGFloat delta) {
        input.phase = phase;
        input.delta = delta;
        [_grid pinch:input];
        [_grid layoutSubtreeIfNeeded];
    };
    auto target = [_grid.body convertPoint:input.point fromView:_grid];
    CHECK(fabs(target.y - 30000218) < 1);
    dispatch(NSGestureRecognizerStateBegan, 0);
    CGFloat maxError = 0;
    auto begin = Clock::now();
    for (int i = 0; i < 80; ++i) {
        CGFloat mag = (i + 1) * .00765;
        dispatch(NSGestureRecognizerStateChanged, mag);
        CHECK(fabs(_grid.zoom - (1 + mag)) < .00001);
        NSPoint point = [_grid.body convertPoint:input.point fromView:_grid];
        maxError = MAX(maxError, fabs(point.y - target.y * _grid.zoom));
        CHECK(fabs(point.y - target.y * _grid.zoom) <= 1);
        CHECK(fabs(point.x - target.x * _grid.zoom) <= 1);
    }
    printf("Pinch | 80 scale and layout changes %.2fms | max vertical error %.3fpt\n", millis(begin), maxError);
    CHECK([_zoom.title isEqual:@"161%"] && previous == self.table && _undo.empty() && !self.dirty);
    dispatch(NSGestureRecognizerStateEnded, .612);
    CHECK(fabs(_grid.zoom - 1.612) < .00001);
    dispatch(NSGestureRecognizerStateBegan, .09);
    dispatch(NSGestureRecognizerStateChanged, 3);
    CHECK(_grid.zoom == 2);
    dispatch(NSGestureRecognizerStateCancelled, 0);
    CHECK(fabs(_grid.zoom - 1.612) < .00001);
    dispatch(NSGestureRecognizerStateBegan, 0);
    dispatch(NSGestureRecognizerStateEnded, -.95);
    CHECK(_grid.zoom == .7 && [_zoom.title isEqual:@"70%"]);
    [self zoomReset:nil];
    CHECK(_grid.zoom == 1 && [_zoom.title isEqual:@"100%"]);
    [_grid select:Selection::cell(top + 3, 4) reveal:YES];
    [_grid edit:@"7,93"];
    CHECK(_grid.editing);
    auto editor = (NSTextView *)self.window.firstResponder;
    auto selection = editor.selectedRange;
    input.point = [_grid.body convertPoint:NSMakePoint(NSMidX([_grid boundsOf:top + 3 column:4]),
                                                       NSMidY([_grid boundsOf:top + 3 column:4]))
                                    toView:_grid];
    dispatch(NSGestureRecognizerStateBegan, 0);
    dispatch(NSGestureRecognizerStateEnded, .235);
    CHECK(_grid.editing && [editor.string isEqual:@"7,93"] && NSEqualRanges(selection, editor.selectedRange));
    CHECK([[_grid.body accessibilityValue] hasSuffix:@", 7,93"]);
    CHECK(_undo.empty() && [_value.stringValue isEqual:@"7,93"]);
    shot(self.window, @"pinch-draft");
    [_grid finishEditing:NO];
    CHECK(previous == self.table);
    _grid.locked = YES;
    dispatch(NSGestureRecognizerStateBegan, .2);
    dispatch(NSGestureRecognizerStateEnded, .4);
    CHECK(fabs(_grid.zoom - 1.235) < .0001);
    _grid.locked = NO;
    auto results = std::make_shared<Results>();
    results->rows = {10, 123456, 1000000};
    [_grid setResults:results filter:YES];
    [_grid select:Selection::cell(1, 1) reveal:YES];
    dispatch(NSGestureRecognizerStateBegan, 0);
    dispatch(NSGestureRecognizerStateEnded, .3);
    CHECK(_grid.filtered && _grid.selection.row == 1 && [_grid physical:1] == 123456);
    CHECK(previous == self.table && _undo.empty());
    done();
}

- (void)verifyPreferences {
    CHECK([PKLanguagePreference() isEqual:@"auto"] && !english());
    CHECK([PKLanguageFor(@"auto", @"ru") isEqual:@"ru"]);
    CHECK([PKLanguageFor(@"auto", @"ru-Cyrl-KZ") isEqual:@"ru"]);
    CHECK([PKLanguageFor(@"auto", @"ru_BY") isEqual:@"ru"]);
    CHECK([PKLanguageFor(@"auto", @"uk-UA") isEqual:@"en"]);
    CHECK([PKLanguageFor(@"auto", @"fr-FR") isEqual:@"en"]);
    CHECK([PKLanguageFor(@"ru", @"de") isEqual:@"ru"] && [PKLanguageFor(@"en", @"ru") isEqual:@"en"]);
    auto prefs = NSUserDefaults.standardUserDefaults;
    [prefs setInteger:-1 forKey:@"UndoHistoryLimit"];
    CHECK(PKHistoryLimit() == 100);
    [prefs setObject:@"broken" forKey:@"UndoHistoryLimit"];
    CHECK(PKHistoryLimit() == 100);
    PKResetPreferences();
    CHECK(_historyLimit == 100 && _undo.empty() && _redo.empty());
    CHECK(_table->cell(0, 1) == "Маршрут");
    for (int i = 0; i < 104; ++i)
        [self editValue:[NSString stringWithFormat:@"s%d", i] row:1 col:1];
    CHECK(_undo.size() == 100);
    auto appMenu = NSApp.mainMenu.itemArray.firstObject.submenu;
    auto item = [appMenu itemWithTitle:@"Настройки…"];
    CHECK(item && [item.keyEquivalent isEqual:@","] &&
          item.keyEquivalentModifierMask == NSEventModifierFlagCommand);
    [appMenu performActionForItemAtIndex:[appMenu indexOfItem:item]];
    NSWindow *win = [(NSWindowController *)session.settings window];
    CHECK(win.visible);
    win.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    auto field = (NSTextField *)named(win.contentView, @"historyLimit");
    auto language = (NSPopUpButton *)named(win.contentView, @"language");
    auto reset = (NSButton *)named(win.contentView, @"resetPreferences");
    auto close = (NSButton *)named(win.contentView, @"done");
    CHECK(field.integerValue == 100 && language.indexOfSelectedItem == 0 && reset && close);
    shot(win, @"settings-ru");
    [win makeFirstResponder:field];
    for (NSString *invalid in @[ @"", @"0", @"-1", @"1.5", @"1001", @"abc" ]) {
        writeText(field, invalid);
        CHECK(!close.enabled && PKHistoryLimit() == 100);
    }
    writeText(field, @"3");
    CHECK(close.enabled);
    [win makeFirstResponder:nil];
    CHECK(PKHistoryLimit() == 3 && _historyLimit == 3 && _undo.size() == 3);
    [close performClick:nil];
    CHECK(!win.visible);
    [self focusGrid];
    for (int step = 0; step < 3; ++step) {
        menu(self, kVK_ANSI_Z, @"z");
        CHECK(_table->cell(1, 1) == ("s" + std::to_string(102 - step)));
    }
    auto last = _table;
    [self undoChange:nil];
    CHECK(last == _table && _undo.empty() && _redo.size() == 3);
    menu(self, kVK_ANSI_Z, @"z", NSEventModifierFlagCommand | NSEventModifierFlagShift);
    CHECK(_table->cell(1, 1) == "s101" && _redo.size() == 2);
    PKSetHistoryLimit(2);
    [self applyHistoryLimit];
    CHECK(_undo.size() == 1 && _redo.size() == 1);
    [self redoChange:nil];
    CHECK(_table->cell(1, 1) == "s102");
    [self undoChange:nil];
    [self editValue:@"Новый столбец" row:1 col:1];
    CHECK(_redo.empty());
    auto second = [[PKEditor alloc] initWithOwner:session];
    [session.documents addObject:second];
    CHECK(second->_historyLimit == 2);
    [self focusGrid];
    [_grid select:Selection::cell(2, 1) reveal:YES];
    [self findAndReplace:nil];
    writeText(_search, @"Кавказ");
    until(
        ^BOOL {
            return !self->_waitingFind && self->_results != nullptr;
        },
        ^{
            CHECK(!self->_results->cells.empty());
            auto cell = self->_grid.selection;
            auto snapshot = self.table;
            auto result = self->_results;
            [session showSettings:nil];
            [language selectItemAtIndex:2];
            [language sendAction:language.action to:language.target];
            CHECK(english() && [PKLanguagePreference() isEqual:@"en"]);
            CHECK([win.title isEqual:@"Settings"] && [reset.title isEqual:@"Reset Settings…"]);
            CHECK([self->_bulk.title isEqual:@"Bulk Edit"] && [self->_insert.title isEqual:@"Insert"]);
            CHECK([NSApp.mainMenu itemWithTitle:@"File"] && [NSApp.mainMenu itemWithTitle:@"Data"]);
            CHECK([self->_search.stringValue isEqual:@"Кавказ"] && self->_results == result);
            CHECK(self->_grid.selection.row == cell.row && self->_grid.selection.col == cell.col);
            CHECK(self.table == snapshot && self.table->cell(1, 1) == "Новый столбец");
            CHECK(self->_undo.size() == 2 && [self->_undoTool.toolTip containsString:@"Edit Cell"]);
            CHECK([Rows(1) isEqual:@"1 row"] && [Rows(1111) isEqual:@"1,111 rows"]);
            CHECK([FileSize(12500000) isEqual:@"12.5 MB"]);
            CHECK(!strcmp(pk::name(Encoding::Auto), "Auto"));
            CHECK(!strcmp(pk::studio::kindName(pk::studio::Kind::Conflict), "Conflict"));
            win.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
            shot(win, @"settings-en");
            shot(self.window, @"english-preserve");
            [win makeFirstResponder:field];
            writeText(field, @"1000");
            [win makeFirstResponder:nil];
            CHECK(self->_historyLimit == 1000 && second->_historyLimit == 1000);
            [prefs setObject:@"test.favorite" forKey:@"PreviousCSVApplicationIdentifier"];
            [reset performClick:nil];
            until(
                ^BOOL {
                    return win.attachedSheet != nil;
                },
                ^{
                    CHECK([win.attachedSheet.defaultButtonCell.title isEqual:@"Reset"]);
                    [win.attachedSheet.defaultButtonCell performClick:nil];
                    until(
                        ^BOOL {
                            return !win.attachedSheet && !english();
                        },
                        ^{
                            CHECK([PKLanguagePreference() isEqual:@"auto"] && PKHistoryLimit() == 100);
                            CHECK(self->_historyLimit == 100 && second->_historyLimit == 100);
                            CHECK([win.title isEqual:@"Настройки"] && field.integerValue == 100);
                            CHECK([self->_bulk.title isEqual:@"Массовая правка"]);
                            CHECK(!strcmp(pk::name(Encoding::Auto), "Авто"));
                            CHECK(!strcmp(pk::studio::kindName(pk::studio::Kind::Conflict), "Конфликт"));
                            CHECK(self.table == snapshot && self->_undo.size() == 2 && self->_results == result);
                            CHECK([[prefs stringForKey:@"PreviousCSVApplicationIdentifier"]
                                isEqual:@"test.favorite"]);
                            [prefs removeObjectForKey:@"PreviousCSVApplicationIdentifier"];
                            done();
                        });
                });
        });
}

- (void)verifyStoreScreens {
    bool en = english();
    CHECK(en == [mode isEqual:@"store-en"]);
    CHECK(self.table->height() == 97 && self.table->width() == 10);
    [self.window setContentSize:NSMakeSize(1280, 800)];
    if (en)
        _grid.zoom = .9;
    self.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    [_grid select:Selection::cell(5, 7) reveal:YES];
    draw(self);
    shot(self.window, [mode stringByAppendingString:@"-table"]);
    self.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [_grid select:Selection::cell(en ? 1 : 5, 2) reveal:YES];
    [self findSelection:nil];
    until(
        ^BOOL {
            return !self->_waitingFind;
        },
        ^{
            CHECK(self->_results && self->_results->cells.size() >= 3);
            draw(self);
            shot(self.window, [mode stringByAppendingString:@"-find"]);
            [self closeFind:nil];
            self.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
            [self->_grid select:Selection::cell(5, 7) reveal:YES];
            [self openStudio:nil];
            auto web = self->_studio.web;
            CHECK(web && self.window.attachedSheet);
            [self.window.attachedSheet setContentSize:NSMakeSize(1280, 800)];
            until(
                ^BOOL {
                    return !web.loading && web.URL;
                },
                ^{
                    scenarios(
                        web,
                        @[
                            @[ @"wait", @"document.body.dataset.ready==='1'&&!task" ],
                            @[
                                @"run",
                                (@"switchOp('percent');rule.columns=[7];rule.params.value='10';scope='all';"
                                 @"rule.conditions=[{col:4,op:'gt',value:'5',sensitive:false}];update(true);")
                            ],
                            @[
                                @"wait",
                                @"latest && latest.matched>1 && latest.matched<96 && !task && currentPage?.rows?.length>0"
                            ],
                            @[ @"check", @"return document.querySelectorAll('#tabs button').length===3" ],
                            @[ @"capture", [mode stringByAppendingString:@"-bulk"] ],
                            @[ @"run", @"document.querySelector('[data-act=chooseOp]').click()" ],
                            @[ @"wait", @"document.querySelector('#pop').innerText.length>40" ],
                            @[ @"capture", [mode stringByAppendingString:@"-actions"] ],
                            @[ @"run", @"dismissPop();commandDialog()" ],
                            @[ @"wait", @"document.querySelectorAll('.cmdexample').length===5" ],
                            @[ @"capture", [mode stringByAppendingString:@"-assistant"] ],
                            @[
                                @"run", (@"dismissPop();toRecipe();switchOp('clean');rule.columns=[1,2,9];scope='"
                                         @"all';toRecipe();"
                                         @"switchOp('round');rule.columns=[7];rule.params.precision='0';scope='"
                                         @"all';toRecipe();"
                                         @"switchOp('formula');rule.params.value=formulaRef(6)+' * "
                                         @"'+formulaRef(7);scope='all';toRecipe();"
                                         @"switchOp('sequence');scope='all';toRecipe();document.querySelector('#"
                                         @"actions .primary').click()")
                            ],
                            @[ @"wait", @"latest?.type==='recipe'&&!task" ],
                            @[ @"check", @"return steps.length===5&&latest.issues===0&&latest.changed>=192" ],
                            @[ @"capture", [mode stringByAppendingString:@"-recipe"] ]
                        ],
                        ^{
                            done();
                        });
                });
        });
}

- (void)verifyEnglish {
    CHECK(english() && [PKLanguagePreference() isEqual:@"auto"] && [PKAutomaticLanguage() isEqual:@"en"]);
    CHECK([self.fileURL.lastPathComponent isEqual:@"Routes.csv"] && self.table->cell(0, 1) == "Route");
    CHECK([NSApp.mainMenu itemWithTitle:@"File"] && [NSApp.mainMenu itemWithTitle:@"View"]);
    CHECK([NSApp.helpMenu itemWithTitle:@"Privacy Policy"] && [NSApp.helpMenu itemWithTitle:@"bloodCSV Support"]);
    CHECK([_bulk.title isEqual:@"Bulk Edit"] && [_pin.title isEqual:@"Header"]);
    CHECK([self.window.title containsString:@"example"]);
    CHECK([Rows(21) isEqual:@"21 rows"] && [Columns(1) isEqual:@"1 column"]);
    CHECK(!strcmp(pk::name(Encoding::Auto), "Auto"));
    [self.window setContentSize:NSMakeSize(1280, 800)];
    self.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    [_grid select:Selection::cell(5, 7) reveal:YES];
    draw(self);
    shot(self.window, @"en-table");
    menu(self, kVK_ANSI_M, @"m", NSEventModifierFlagCommand | NSEventModifierFlagShift);
    auto web = _studio.web;
    CHECK(web && self.window.attachedSheet);
    until(
        ^BOOL {
            return !web.loading && web.URL;
        },
        ^{
            waitWeb(web, @"document.body.dataset.ready==='1'", ^{
                scenarios(
                    web,
                    @[
                        @[
                            @"check",
                            @"return document.documentElement.lang === 'en' && englishUI && !/[А-Яа-яЁё]/u.test(document.body.innerText)"
                        ],
                        @[
                            @"check",
                            @"const a=parseCommand('Increase H by 10% where H > 0');return a.fields[0]===7 && a.op==='percent' && a.params.value==='10' && a.conditions[0].op==='gt'"
                        ],
                        @[
                            @"check",
                            @"const a=parseCommand('Увеличь H на 10%, где H > 0');return a.op==='percent' && a.conditions[0].col===7"
                        ],
                        @[
                            @"check",
                            @"return parseCommand('Remove extra spaces in B').op==='clean' && parseCommand('Find duplicates by A').op==='dedup' && parseCommand('Find empty cells in H').params.style==='empty'"
                        ],
                        @[
                            @"check",
                            @"return parseCommand('Fill blanks in C with “Empty”').params.value==='Empty' && parseCommand('Replace “NYC” with “New York” in C').op==='substitute'"
                        ],
                        @[
                            @"check",
                            @"const a=parseCommand('Decrease H by 5% where C contains “Rock and Roll” and E is not empty');return a.params.value==='-5' && a.conditions.length===2 && a.conditions[0].value==='Rock and Roll' && a.conditions[1].op==='full'"
                        ],
                        @[
                            @"check",
                            @"const missing=[];for(const op of Object.keys(ops)){switchOp(op);clearTimeout(autoTimer); const text=document.body.innerText; if (/[А-Яа-яЁё]/u.test(text))missing.push(op); } return missing.length === 0"
                        ],
                        @[
                            @"run",
                            @"switchOp('percent');rule.columns=[7];rule.params.value='10';scope='all';update(true);"
                        ],
                        @[ @"wait", @"latest && latest.matched>0 && !task" ],
                        @[
                            @"check",
                            @"return !/[А-Яа-яЁё]/u.test(document.body.innerText) && document.body.innerText.includes('Apply')"
                        ],
                        @[ @"capture", @"en-bulk" ], @[ @"run", @"commandDialog()" ],
                        @[
                            @"check",
                            @"return document.querySelectorAll('.cmdexample').length===5 && Array.from(document.querySelectorAll('.cmdexample')).every(c=>{parseCommand(c.textContent);return true;}) && !/[А-Яа-яЁё]/u.test(document.body.innerText)"
                        ],
                        @[ @"capture", @"en-assistant" ],
                        @[ @"run", @"dismissPop();document.querySelector('[data-act=apply]').click()" ]
                    ],
                    ^{
                        until(
                            ^BOOL {
                                return !self.window.attachedSheet && !self.busy && self.dirty;
                            },
                            ^{
                                CHECK(self->_undo.size() == 1 && self.table->cell(1, 7) == "356.4");
                                CHECK([self->_undoTool.toolTip containsString:@"Adjust by percentage"]);
                                PKSetLanguage(@"ru");
                                [self refreshLanguage];
                                CHECK([self->_undoTool.toolTip containsString:@"Изменить на процент"]);
                                [self undoChange:nil];
                                CHECK(self.table->cell(1, 7) == "324" && self->_redo.size() == 1);
                                PKResetPreferences();
                                [self refreshLanguage];
                                CHECK([self->_redoTool.toolTip containsString:@"Adjust by percentage"]);
                                done();
                            });
                    });
            });
        });
}
@end
