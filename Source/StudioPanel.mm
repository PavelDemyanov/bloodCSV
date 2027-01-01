#import "StudioPanel.h"
#import "UserFile.h"
#import "StudioJSON.h"
using namespace pk;
using namespace pk::studio;
using namespace pk::ui;
using Response = void (^)(id, NSString *);
namespace {
NSString *const libraryKey = @"bloodCSVStudioLibrary2";
NSURL *assets() {
    return [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"Studio" isDirectory:YES];
}
NSURL *indexPage() {
    return [assets() URLByAppendingPathComponent:@"index.html"];
}
NSData *json(id obj) {
    if (![NSJSONSerialization isValidJSONObject:obj])
        throw std::runtime_error(pk::tr("Проверьте параметры рецепта."));
    NSData *encoded = [NSJSONSerialization dataWithJSONObject:obj options:NSJSONWritingSortedKeys error:nullptr];
    if (!encoded || encoded.length > 8 * 1024 * 1024)
        throw std::runtime_error(pk::tr("Рецепты не должны превышать 8 МБ."));
    return encoded;
}
NSDictionary *decode(NSData *data) {
    if (!data || data.length > 8 * 1024 * 1024)
        throw std::runtime_error(pk::tr("Нужен JSON размером до 8 МБ."));
    id d = [NSJSONSerialization JSONObjectWithData:data options:0 error:nullptr];
    if (![d isKindOfClass:NSDictionary.class])
        throw std::runtime_error(pk::tr("Неверный формат рецепта."));
    return d;
}
NSDictionary *library() {
    auto data = [NSUserDefaults.standardUserDefaults dataForKey:libraryKey];
    if (data) {
        try {
            return decode(data);
        } catch (const std::exception&) {
        }
    }
    return @{};
}
} // namespace
@interface PKStudio ()
- (instancetype)initWithOwner:(PKEditor *)owner
                         tool:(NSString *)tool
                    workspace:(std::shared_ptr<Workspace>)session;
- (void)start;
@end

@implementation PKEditor (StudioActions)
- (void)openStudio:(id)sender {
    [self launchStudio:@"edit"];
}
- (void)openCharts:(id)sender {
    [self launchStudio:@"chart"];
}
- (void)openRecipes:(id)sender {
    [self launchStudio:@"recipe"];
}
- (void)openDataTool:(NSMenuItem *)sender {
    [self launchStudio:sender.representedObject];
}
- (void)launchStudio:(NSString *)tool {
    if (!_table || _busy || _studio || self.window.attachedSheet)
        return;
    [self commitControls];
    if (_waitingFind && _filter.selected) {
        [self status:PKL(@"Дождитесь окончания поиска")];
        return;
    }
    auto session = std::make_shared<Workspace>();
    session->base = _table;
    session->header = _header;
    session->selection = _grid.selection;
    session->visible = _grid.visibleRows;
    if (_grid.rowCount) {
        session->first = [_grid physical:_grid.selection.top()];
        session->last = [_grid physical:_grid.selection.bottom()] + 1;
    }
    session->name = UTF(self.window.title);
    if (self.fileURL)
        session->basePath = self.fileURL.fileSystemRepresentation;
    for (NSString *value in _variants)
        session->variants.push_back(UTF(value));
    _studio = [[PKStudio alloc] initWithOwner:self tool:tool workspace:std::move(session)];
    [_studio start];
}
- (void)studioClosed {
    _studio = nil;
    [self focusGrid];
}
@end
@implementation PKStudio {
    __weak PKEditor *_owner;
    std::shared_ptr<Workspace> _session;
    NSString *_tool;
    WKWebView *_web;
    Cancel _job;
    BOOL _closing;
    NSString *_lastPath;
}
- (instancetype)initWithOwner:(PKEditor *)owner
                         tool:(NSString *)tool
                    workspace:(std::shared_ptr<Workspace>)session {
    NSScreen *screen = owner.window.screen ?: NSScreen.mainScreen;
    auto bounds = screen.visibleFrame;
    CGFloat w = MIN(1190, NSWidth(bounds) - 48), h = MIN(758, NSHeight(bounds) - 84);
    auto mask = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable;
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                                styleMask:mask
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    if ((self = [super initWithWindow:win])) {
        _owner = owner;
        _tool = tool;
        _session = std::move(session);
        win.delegate = self;
        win.releasedWhenClosed = NO;
        win.title = PKL(@"Данные");
        win.contentMinSize = NSMakeSize(MIN(w, 840), MIN(h, 500));
        win.backgroundColor = Panel();
        win.appearance = owner.window.appearance;
        auto cfg = [WKWebViewConfiguration new];
        NSString *language =
            pk::english() ? @"window.bloodCSVLanguage = 'en';" : @"window.bloodCSVLanguage = 'ru';";
        WKUserScript *localization = [[WKUserScript alloc] initWithSource:language
                                                            injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                         forMainFrameOnly:YES];
        [cfg.userContentController addUserScript:localization];
        cfg.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = NO;
        [cfg.userContentController addScriptMessageHandlerWithReply:self
                                                       contentWorld:WKContentWorld.pageWorld
                                                               name:@"blood"];
        _web = [[WKWebView alloc] initWithFrame:win.contentView.bounds configuration:cfg];
        _web.navigationDelegate = self;
        _web.autoresizingMask = NSViewHeightSizable | NSViewWidthSizable;
        _web.underPageBackgroundColor = Panel();
        _web.accessibilityLabel = PKL(@"Массовая правка и анализ данных");
        [win.contentView addSubview:_web];
    }
    return self;
}
- (WKWebView *)web {
    return _web;
}
- (void)start {
    [_web loadFileURL:indexPage() allowingReadAccessToURL:assets()];
    __weak PKStudio *weak = self;
    [_owner.window beginSheet:self.window
            completionHandler:^(NSModalResponse result) {
                PKStudio *s = weak;
                if (!s)
                    return;
                [s teardown];
                [s->_owner studioClosed];
            }];
    [self.window makeFirstResponder:_web];
}
- (void)teardown {
    if (_closing)
        return;
    _closing = YES;
    if (_job)
        _job->store(true);
    [_web.configuration.userContentController removeScriptMessageHandlerForName:@"blood"
                                                                   contentWorld:WKContentWorld.pageWorld];
    _web.navigationDelegate = nil;
    [_web stopLoading];
}
- (void)dismiss {
    if (_closing)
        return;
    [self teardown];
    [self.window.sheetParent endSheet:self.window];
}
- (BOOL)windowShouldClose:(NSWindow *)window {
    if (_job) {
        _job->store(true);
        return NO;
    }
    [self dismiss];
    return NO;
}
- (void)cancelOperation:(id)sender {
    if (_job)
        _job->store(true);
    else
        [self dismiss];
}
- (void)webView:(WKWebView *)webView
    decidePolicyForNavigationAction:(WKNavigationAction *)event
                    decisionHandler:(void (^)(WKNavigationActionPolicy))decision {
    BOOL valid = event.targetFrame.isMainFrame && event.request.URL.fileURL &&
                 [event.request.URL.standardizedURL.path isEqual:indexPage().standardizedURL.path];
    decision(valid ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (!_closing && error.code != NSURLErrorCancelled) {
        [self dismiss];
        Alert(_owner.window, PKL(@"Не удалось открыть инструменты"), error.localizedDescription);
    }
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    if (!_closing) {
        [self dismiss];
        [_owner status:PKL(@"Панель закрыта. Исходная таблица сохранена в памяти.")];
    }
}
- (void)choose:(NSString *)cmd reply:(Response)reply message:(NSDictionary *)message {
    BOOL folder = [@[ @"writeBatch", @"writeParts", @"batch" ] containsObject:cmd];
    BOOL output = [cmd isEqual:@"export"] || [cmd isEqual:@"saveRecipe"];
    BOOL recipe = [cmd isEqual:@"loadRecipe"] || [cmd isEqual:@"saveRecipe"];
    void (^chosen)(NSArray<NSURL *> *) = ^(NSArray<NSURL *> *urls) {
        if (!urls.count || self->_closing) {
            reply(@{@"cancelled" : @YES}, nil);
            return;
        }
        if (!recipe) {
            [self compute:message urls:urls reply:reply];
            return;
        }
        NSURL *url = urls.firstObject;
        try {
            if (output) {
                auto value = object(message[@"recipe"]);
                stepsFrom(value[@"steps"]);
                auto data = json(value);
                string target = url.fileSystemRepresentation;
                writeUserFile(View(static_cast<const char *>(data.bytes), data.length), target,
                              self->_session->destination(target));
                self->_lastPath = url.path;
                reply(@{@"path" : url.path}, nil);
            } else {
                auto attrs = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:nullptr];
                if (!attrs || attrs.fileSize > 8 * 1024 * 1024)
                    throw std::runtime_error(pk::tr("Максимальный размер рецепта — 8 МБ."));
                auto value = decode([NSData dataWithContentsOfURL:url]);
                if (text(value[@"version"]) != "1")
                    throw std::runtime_error(pk::tr("Версия рецепта не поддерживается."));
                stepsFrom(value[@"steps"]);
                reply(value, nil);
            }
        } catch (const std::exception& e) {
            reply(nil, NSStr(e.what()));
        }
    };
#ifdef BLOODCSV_TESTS
    if (self.testSelection) {
        chosen(self.testSelection(cmd));
        return;
    }
#endif
    NSSavePanel *panel;
    if (output) {
        panel = NSSavePanel.savePanel;
        panel.canCreateDirectories = YES;
        panel.nameFieldStringValue = recipe ? PKL(@"Рецепт bloodCSV.json") : PKL(@"Результат bloodCSV.csv");
        panel.allowedContentTypes =
            recipe ? @[ UTTypeJSON ] : @[ UTTypeCommaSeparatedText, UTTypeTabSeparatedText, UTTypePlainText ];
        panel.prompt = PKL(@"Сохранить");
    } else {
        NSOpenPanel *open = NSOpenPanel.openPanel;
        open.canChooseDirectories = folder;
        open.canChooseFiles = !folder;
        open.canCreateDirectories = folder;
        open.allowsMultipleSelection = [cmd isEqual:@"merge"];
        if (recipe)
            open.allowedContentTypes = @[ UTTypeJSON ];
        open.prompt = folder ? PKL(@"Выбрать папку") : PKL(@"Открыть");
        panel = open;
    }
    panel.title = [cmd isEqual:@"batch"]   ? PKL(@"Проверить файлы в папке")
                  : folder                 ? PKL(@"Создать новую папку с результатами")
                  : recipe                 ? PKL(@"Рецепт bloodCSV")
                  : output                 ? PKL(@"Сохранить копию")
                  : [cmd isEqual:@"merge"] ? PKL(@"Объединить с текущей таблицей")
                                           : PKL(@"Выбрать вторую таблицу");
    [panel beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse response) {
                      chosen(response != NSModalResponseOK ? @[]
                             : output                      ? @[ panel.URL ]
                                                           : [(NSOpenPanel *)panel URLs]);
                  }];
}
- (void)compute:(NSDictionary *)message urls:(NSArray<NSURL *> *)urls reply:(Response)reply {
    auto job = _job = std::make_shared<std::atomic_bool>();
    auto state = _session;
    NSString *command = message[@"cmd"];
    __weak PKStudio *weak = self;
    Progress progress = [weak, job](size_t i, size_t n) {
        if (n > 200 && i != n && i % (1 + n / 100))
            return;
        Main(^{
            PKStudio *s = weak;
            if (!s || s->_closing || s->_job != job)
                return;
            NSString *js = [NSString stringWithFormat:@"window.progress?.(%zu,%zu)", i, n];
            [s.web evaluateJavaScript:js completionHandler:nil];
        });
    };
    Worker(^{
        try {
            NSDictionary *result = nil;
            Snapshot replacement;
            std::shared_ptr<const Results> focus;
            Id target = none;
            if ([command isEqual:@"apply"] || [command isEqual:@"show"] || [command isEqual:@"range"]) {
                state->check(message[@"version"]);
                auto exclude = indices(message[@"excluded"]);
                RowSet skipped(exclude.begin(), exclude.end());
                if ([command isEqual:@"apply"]) {
                    if (state->plan) {
                        replacement = materialize(*state->plan, skipped, job);
                        if (!state->plan->added.empty())
                            target = state->base->width();
                    } else
                        replacement = state->prepared;
                    if (!replacement || replacement == state->base)
                        throw std::runtime_error(pk::tr("Нет изменений для применения."));
                } else {
                    auto rows = std::make_shared<Results>();
                    if ([command isEqual:@"range"]) {
                        auto s = state->scope(text(message[@"scope"]));
                        auto rule = state->read(message, job);
                        auto eligible = selectRows(*state->base, s, rule, job);
                        auto x = rule.keys.empty() ? none : rule.keys.front();
                        double shift = x == none && !s.header ? 1 : 0;
                        rows->rows = timeRange(*state->base, eligible, x, [message[@"min"] doubleValue] - shift,
                                               [message[@"max"] doubleValue] - shift, job);
                        if (rows->rows.empty())
                            throw std::runtime_error(pk::tr("В диапазоне нет строк."));
                        target = rule.primary();
                    } else {
                        if (!state->plan || text(message[@"category"]) == "extra")
                            throw std::runtime_error(pk::tr("Выберите строки текущего файла."));
                        rows->rows = state->plan->rowsFor(text(message[@"category"]), skipped);
                    }
                    focus = rows;
                }
                poll(job);
                result = @{@"ok" : @YES};
            } else {
                if ([command isEqual:@"preview"]) {
                    NSDictionary *early = state->firstExamples(message, job);
                    if (early) {
                        Main(^{
                            PKStudio *s = weak;
                            if (!s || s->_closing || s->_job != job || job->load())
                                return;
                            [s.web callAsyncJavaScript:@"window.partialPreview(info)"
                                             arguments:@{@"info" : early}
                                               inFrame:nil
                                        inContentWorld:WKContentWorld.pageWorld
                                     completionHandler:nil];
                        });
                    }
                }
                result = state->perform(message, urls, job, progress);
            }
            Main(^{
                if (self->_job == job)
                    self->_job.reset();
                // A late cancellation must not hide an already committed file.
                if (self->_closing || (job->load() && !result[@"path"])) {
                    reply(@{@"cancelled" : @YES}, nil);
                    return;
                }
                auto owner = self->_owner;
                if (!owner || owner.table != state->base) {
                    reply(nil, PKL(@"Таблица изменилась. Откройте инструменты снова."));
                    return;
                }
                if (result[@"path"])
                    self->_lastPath = result[@"path"];
                reply(result, nil);
                if (!replacement && !focus)
                    return;
                [self dismiss];
                if (replacement) {
                    auto name = state->action.empty() ? PKAction(@"Массовая правка") : NSStr(state->action);
                    auto sel = state->selection;
                    Id start = state->first ? state->first - Id(state->header) : 0;
                    Id c = target == none ? sel.col : target;
                    [owner apply:replacement
                               action:name
                               select:Selection::cell(start, c)
                        appendColumns:target != none];
                    [owner.grid select:owner.grid.selection reveal:YES];
                    [owner status:[NSString stringWithFormat:PKL(@"%@   ·   Отменить ⌘Z"), PKL(name)]];
                } else {
                    [owner showFilteredRows:focus];
                    [owner.grid select:Selection::cell(0, target == none ? state->selection.col : target)
                                reveal:YES];
                }
            });
        } catch (const Cancelled&) {
            Main(^{
                if (self->_job == job)
                    self->_job.reset();
                reply(@{@"cancelled" : @YES}, nil);
            });
        } catch (const std::exception& e) {
            NSString *error = NSStr(e.what());
            Main(^{
                if (self->_job == job)
                    self->_job.reset();
                reply(nil, error);
            });
        }
    });
}
- (void)userContentController:(WKUserContentController *)controller
      didReceiveScriptMessage:(WKScriptMessage *)incoming
                 replyHandler:(Response)reply {
    if (_closing || !incoming.frameInfo.isMainFrame ||
        ![incoming.webView.URL.standardizedURL.path isEqual:indexPage().standardizedURL.path]) {
        reply(nil, PKL(@"Панель закрыта."));
        return;
    }
    try {
        auto message = object(incoming.body);
        NSString *cmd = NSStr(text(message[@"cmd"]));
        if ([cmd isEqual:@"cancel"]) {
            if (_job)
                _job->store(true);
            reply(@{}, nil);
            return;
        }
        if (_job) {
            reply(nil, PKL(@"Дождитесь завершения операции."));
            return;
        }
        if ([cmd isEqual:@"close"]) {
            reply(@{}, nil);
            [self dismiss];
            return;
        }
        if ([cmd isEqual:@"init"]) {
            auto& w = *_session;
            NSMutableDictionary *d = [describe(w.base, w.header, 0, w.selection.col) mutableCopy];
            d[@"name"] = NSStr(w.name);
            d[@"tool"] = _tool ?: @"edit";
            d[@"visible"] = @(w.visible ? w.visible->rows.size() : w.base->height() - w.header);
            d[@"filtered"] = @(bool(w.visible));
            d[@"selection"] = @{
                @"col" : @(w.selection.col),
                @"left" : @(w.selection.left()),
                @"right" : @(w.selection.right()),
                @"row" : @(w.first + !w.header),
                @"size" : @(w.last ? w.selection.height() : 0)
            };
            auto variants = [NSMutableArray array];
            for (auto& value : w.variants)
                [variants addObject:NSStr(value)];
            d[@"variants"] = variants;
            d[@"library"] = library();
            reply(d, nil);
            return;
        }
        if ([cmd isEqual:@"library"]) {
            auto value = object(message[@"library"]);
            [NSUserDefaults.standardUserDefaults setObject:json(value) forKey:libraryKey];
            reply(@{}, nil);
            return;
        }
        if ([cmd isEqual:@"earth"]) {
            NSError *error = nil;
            auto data = [NSString stringWithContentsOfURL:[assets() URLByAppendingPathComponent:@"earth.json"]
                                                 encoding:NSUTF8StringEncoding
                                                    error:&error];
            reply(data, error.localizedDescription);
            return;
        }
        if ([cmd isEqual:@"reveal"]) {
            if (_lastPath)
                [NSWorkspace.sharedWorkspace
                    activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:_lastPath] ]];
            reply(@{}, nil);
            return;
        }
        if ([cmd isEqual:@"jump"]) {
            auto& w = *_session;
            Id r = column(message[@"row"]), c = column(message[@"column"]);
            if (!r || r > w.base->height() - w.header || c >= w.base->width())
                throw std::runtime_error(pk::tr("Ячейка вне таблицы."));
            auto owner = _owner;
            if (owner.table != w.base)
                throw std::runtime_error(pk::tr("Таблица изменилась."));
            r -= !w.header;
            reply(@{}, nil);
            [self dismiss];
            if ([owner.grid display:r] == none)
                [owner clearFilters:nil];
            [owner.grid selectPhysical:r column:c];
            return;
        }
        if ([@[
                @"export", @"reference", @"merge", @"batch", @"writeBatch", @"writeParts", @"loadRecipe",
                @"saveRecipe"
            ] containsObject:cmd]) {
            [self choose:cmd reply:reply message:message];
            return;
        }
        [self compute:message urls:@[] reply:reply];
    } catch (const std::exception& e) {
        reply(nil, NSStr(e.what()));
    }
}
@end
