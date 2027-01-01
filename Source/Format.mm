#import "Format.h"
using namespace pk;

@interface PKPreview : PKFlipped
@property (nonatomic) Snapshot table;
@property (nonatomic, copy) NSString *error;
@end
@implementation PKPreview
- (void)drawRect:(NSRect)dirty {
    FillRound(self.bounds, 6, Paper());
    if (!_table || _error) {
        auto label = _error ?: PKL(@"Читаю начало файла…");
        auto paragraph = [NSMutableParagraphStyle new];
        paragraph.lineBreakMode = NSLineBreakByWordWrapping;
        [label drawInRect:NSInsetRect(self.bounds, 14, 16)
            withAttributes:@{
                NSFontAttributeName : Font(12.5),
                NSForegroundColorAttributeName : Quiet(),
                NSParagraphStyleAttributeName : paragraph
            }];
    } else {
        Reader rd(*_table);
        auto count = std::min<Id>(5, _table->width());
        CGFloat w = floor(NSWidth(self.bounds) / count);
        for (Id r = 0; r < std::min<Id>(5, _table->height()); ++r) {
            rd.select(r);
            bool header = r == 0 && _table->source->header;
            if (header) {
                [Panel() setFill];
                NSRectFill(NSMakeRect(0, 0, NSWidth(self.bounds), 25));
            }
            for (Id c = 0; c < count; c++) {
                auto v = rd.value(c);
                NSRect b = NSMakeRect(c * w, r * 25, w, 25);
                DrawText(DisplayValue(NSStr(preview(v, 400))), NSInsetRect(b, 7, 0),
                         Font(11.5, header ? NSFontWeightSemibold : NSFontWeightRegular), Ink());
                if (c + 1 < count) {
                    [Hairline() setFill];
                    NSRectFill(NSMakeRect(NSMaxX(b) - 1, NSMinY(b), 1, 25));
                }
            }
            [Hairline() setFill];
            NSRectFill(NSMakeRect(0, (r + 1) * 25 - 1, NSWidth(self.bounds), 1));
        }
    }
    StrokeRound(NSInsetRect(self.bounds, .5, .5), 6, Hairline());
}
@end

@implementation PKFormat {
    NSPopUpButton *_enc, *_separator, *_quote, *_ending;
    NSButton *_bom, *_directive, *_last;
    NSTextField *_custom, *_hint;
    PKPreview *_preview;
    NSURL *_url;
    Format _initial;
    uint64_t _version;
}
- (NSPopUpButton *)popup:(NSString *)caption y:(CGFloat)y {
    auto title = Label(caption, 12.5, NSFontWeightMedium, Quiet());
    title.frame = NSMakeRect(14, y + 6, 124, 19);
    [self addSubview:title];
    auto picker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(143, y, 273, 28) pullsDown:NO];
    picker.target = self;
    picker.action = @selector(changed:);
    [picker setAccessibilityLabel:caption];
    [self addSubview:picker];
    return picker;
}
- (void)common:(BOOL)input {
    _enc = [self popup:PKL(@"Кодировка") y:1];
    for (int i = input ? 0 : 1; i < int(Encoding::Count); ++i) {
        [_enc addItemWithTitle:NSStr(name(static_cast<Encoding>(i)))];
        _enc.lastItem.tag = i;
    }
    _separator = [self popup:PKL(@"Разделитель") y:35];
    if (input) {
        [_separator addItemWithTitle:PKL(@"Авто")];
        _separator.lastItem.tag = 0;
    }
    for (uint8_t c : {',', ';', '\t', '|', ' ', ':', '^', '~'}) {
        NSString *s = SepName(c);
        if (c == ',' || c == ';' || c == ':')
            s = [s stringByAppendingFormat:@"   %c", c];
        [_separator addItemWithTitle:s];
        _separator.lastItem.tag = c;
    }
    [_separator addItemWithTitle:PKL(@"Другой символ…")];
    _separator.lastItem.tag = 254;
    _custom = Input(PKL(@"Знак"));
    _custom.frame = NSMakeRect(425, 37, 77, 25);
    _custom.hidden = YES;
    [self addSubview:_custom];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(changed:)
                                               name:NSControlTextDidChangeNotification
                                             object:_custom];
    _quote = [self popup:PKL(@"Кавычки") y:69];
    if (input) {
        [_quote addItemWithTitle:PKL(@"Авто")];
        _quote.lastItem.tag = 255;
    }
    [_quote addItemWithTitle:PKL(@"Двойные   \"")];
    _quote.lastItem.tag = '"';
    [_quote addItemWithTitle:PKL(@"Одинарные   '")];
    _quote.lastItem.tag = 39;
    [_quote addItemWithTitle:PKL(@"Без кавычек")];
    _quote.lastItem.tag = 0;
}
- (instancetype)initRead:(NSURL *)url {
    if ((self = [super initWithFrame:NSMakeRect(0, 0, 520, 292)])) {
        _url = url;
        [self common:YES];
        _directive = Check(PKL(@"Распознавать служебную первую строку sep="), self, @selector(changed:));
        _directive.state = NSControlStateValueOn;
        _directive.frame = NSMakeRect(142, 104, 371, 22);
        [self addSubview:_directive];
        _hint = Label(PKL(@"Предпросмотр"), 12, NSFontWeightMedium, Quiet());
        _hint.frame = NSMakeRect(0, 137, 520, 20);
        [self addSubview:_hint];
        _preview = [[PKPreview alloc] initWithFrame:NSMakeRect(0, 163, 520, 125)];
        [self addSubview:_preview];
        [self changed:nil];
    }
    return self;
}
- (instancetype)initWrite:(Format)format normalized:(BOOL)normalize {
    if ((self = [super initWithFrame:NSMakeRect(0, 0, 510, 213)])) {
        _initial = format;
        [self common:NO];
        [_enc selectItemWithTag:NSInteger(format.encoding)];
        if (![_separator selectItemWithTag:format.separator]) {
            [_separator selectItemWithTag:254];
            _custom.stringValue = [NSString stringWithFormat:@"%c", format.separator];
        }
        [_quote selectItemWithTag:format.quote];
        _ending = [self popup:PKL(@"Конец строки") y:103];
        [_ending addItemWithTitle:PKL(@"Как в файле")];
        _ending.lastItem.tag = -1;
        for (auto line : {EOL::LF, EOL::CRLF, EOL::CR}) {
            [_ending addItemWithTitle:line == EOL::LF     ? PKL(@"LF — macOS и Linux")
                                      : line == EOL::CRLF ? @"CRLF — Windows"
                                                          : PKL(@"CR — старые Mac")];
            _ending.lastItem.tag = NSInteger(line);
        }
        [_ending selectItemWithTag:normalize ? NSInteger(format.line) : -1];
        _bom = Check(PKL(@"Добавить BOM"), self, @selector(changed:));
        _bom.frame = NSMakeRect(143, 140, 154, 22);
        _bom.state = format.bom;
        _last = Check(PKL(@"Завершить переносом"), self, @selector(changed:));
        _last.frame = NSMakeRect(303, 140, 204, 22);
        _last.state = format.finalEOL;
        _directive = Check(PKL(@"Указать разделитель первой строкой (sep=)"), self, @selector(changed:));
        _directive.frame = NSMakeRect(143, 170, 365, 22);
        _directive.state = format.directive;
        [self addSubview:_bom];
        [self addSubview:_last];
        [self addSubview:_directive];
        [self changed:nil];
    }
    return self;
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
- (uint8_t)sep {
    if (_separator.selectedTag != 254)
        return (uint8_t)_separator.selectedTag;
    string s = UTF(_custom.stringValue);
    if (s.size() != 1 || uint8_t(s.front()) < 32 || uint8_t(s.front()) > 126)
        return 0;
    return s.front();
}
- (Options)options {
    Options o{static_cast<Encoding>(_enc.selectedTag), [self sep], uint8_t(_quote.selectedTag)};
    o.recognizeDirective = _directive.state == NSControlStateValueOn;
    NSString *ext = _url.pathExtension.lowercaseString;
    if ([ext isEqualToString:@"tsv"] || [ext isEqualToString:@"tab"])
        o.hint = '\t';
    if ([ext isEqualToString:@"psv"])
        o.hint = '|';
    return o;
}
- (Format)format {
    Format f = _initial;
    f.encoding = static_cast<Encoding>(_enc.selectedTag);
    f.separator = [self sep];
    f.quote = uint8_t(_quote.selectedTag);
    if (_ending.selectedTag >= 0)
        f.line = static_cast<EOL>(_ending.selectedTag);
    f.bom = _bom.enabled && _bom.state;
    f.finalEOL = _last.state;
    f.directive = _directive.state;
    return f;
}
- (BOOL)normalize {
    return _ending.selectedTag >= 0;
}
- (NSString *)issue {
    if (_separator.selectedTag == 254 && ![self sep])
        return PKL(@"Введите один печатный символ ASCII в качестве разделителя.");
    if ([self sep] && [self sep] == _quote.selectedTag)
        return PKL(@"Разделитель и кавычки должны отличаться.");
    return nil;
}
- (BOOL)valid:(NSWindow *)window {
    auto msg = [self issue];
    if (msg) {
        Alert(window, PKL(@"Проверьте параметры CSV"), msg);
        return NO;
    }
    return YES;
}
- (void)changed:(id)sender {
    _custom.hidden = _separator.selectedTag != 254;
    if (!_url) {
        auto encoding = static_cast<Encoding>(_enc.selectedTag);
        _bom.enabled = hasBOM(encoding);
        if (sender == _enc)
            _bom.state = hasBOM(encoding) && (encoding != Encoding::UTF8 || _initial.bom);
        return;
    }
    uint64_t version = ++_version;
    auto opts = self.options;
    _preview.error = [self issue];
    _preview.needsDisplay = YES;
    if (_preview.error)
        return;
    NSURL *url = _url;
    __weak PKFormat *weak = self;
    Worker(^{
        NSString *error = nil;
        Snapshot doc;
        try {
            NSError *err = nil;
            auto handle = [NSFileHandle fileHandleForReadingFromURL:url error:&err];
            NSData *sample = [handle readDataUpToLength:131072 error:&err];
            [handle closeAndReturnError:nil];
            if (err)
                throw std::runtime_error(UTF(err.localizedDescription));
            string data(sample.length ? static_cast<const char *>(sample.bytes) : "", sample.length);
            if (data.size() == 131072) {
                auto n = data.find_last_of("\r\n");
                bool wide = data.find('\0') != string::npos;
                if (n != string::npos && n > 100 && !wide)
                    data.resize(n + 1);
            }
            doc = std::make_shared<Table>(parse(std::move(data), opts));
        } catch (const std::exception& e) {
            error = NSStr(e.what());
        }
        Main(^{
            PKFormat *s = weak;
            if (!s || s->_version != version)
                return;
            s->_preview.table = doc;
            s->_preview.error = error;
            s->_preview.needsDisplay = YES;
            if (doc) {
                auto& f = doc->output;
                s->_hint.stringValue =
                    [NSString stringWithFormat:PKL(@"Первые строки   ·   %@   ·   %@   ·   %@   ·   %@"),
                                               NSStr(name(f.encoding)), SepName(f.separator), NSStr(name(f.line)),
                                               Columns(doc->width())];
            } else
                s->_hint.stringValue = PKL(@"Предпросмотр недоступен");
        });
    });
}
@end
