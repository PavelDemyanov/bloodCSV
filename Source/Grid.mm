#import "Grid.h"
#import <Carbon/Carbon.h>
using namespace pk;

@interface PKGrid ()
- (void)paint:(GridArea)part dirty:(NSRect)dirty;
- (void)mouse:(NSEvent *)event part:(GridArea)part;
- (void)drag:(NSEvent *)event part:(GridArea)part;
- (void)endDrag;
- (void)context:(NSEvent *)event part:(GridArea)part;
- (void)cursors;
- (void)hoverHeader:(NSEvent *)event;
- (NSString *)voiceValue;
@end
@interface PKPart : PKFlipped
@property (nonatomic, weak) PKGrid *grid;
@property (nonatomic) GridArea part;
@end
@implementation PKPart {
    NSTrackingArea *_tracking;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_part != GridArea::Columns)
        return;
    if (_tracking)
        [self removeTrackingArea:_tracking];
    auto options = NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingInVisibleRect |
                   NSTrackingActiveInKeyWindow;
    _tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:options owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}
- (void)mouseExited:(NSEvent *)event {
    if (_part == GridArea::Columns)
        [_grid hoverHeader:nil];
}
- (void)mouseMoved:(NSEvent *)event {
    if (_part == GridArea::Columns)
        [_grid hoverHeader:event];
}
- (void)mouseEntered:(NSEvent *)event {
    if (_part == GridArea::Columns)
        [_grid hoverHeader:event];
}
- (BOOL)isOpaque {
    return YES;
}
- (BOOL)acceptsFirstResponder {
    return _part == GridArea::Cells;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return YES;
}
- (void)drawRect:(NSRect)dirty {
    NSRectClip(self.bounds);
    [_grid paint:_part dirty:NSIntersectionRect(dirty, self.bounds)];
}
- (void)mouseDown:(NSEvent *)e {
    if (e.modifierFlags & NSEventModifierFlagControl)
        [self rightMouseDown:e];
    else
        [_grid mouse:e part:_part];
}
- (void)mouseDragged:(NSEvent *)e {
    [_grid drag:e part:_part];
}
- (void)mouseUp:(NSEvent *)e {
    [_grid endDrag];
}
- (void)rightMouseDown:(NSEvent *)e {
    [_grid context:e part:_part];
}
- (void)keyDown:(NSEvent *)e {
    [_grid handleKey:e];
}
- (void)scrollWheel:(NSEvent *)e {
    [_grid.scroll scrollWheel:e];
}
- (void)resetCursorRects {
    [super resetCursorRects];
    if (_part == GridArea::Columns)
        [_grid cursors];
}
- (void)selectAll:(id)sender {
    [_grid selectAll:sender];
}
- (BOOL)isAccessibilityElement {
    return _part == GridArea::Cells;
}
- (NSString *)accessibilityRole {
    return NSAccessibilityGroupRole;
}
- (NSString *)accessibilityLabel {
    return PKL(@"Таблица CSV");
}
- (NSString *)accessibilityValue {
    return [_grid voiceValue];
}
- (BOOL)accessibilityPerformPress {
    [_grid edit:nil];
    return YES;
}
@end

// The pivot lives in unscaled document coordinates. Reusing the same point throughout a
// gesture avoids accumulating scroll-view pixel rounding errors, even millions of rows down.
struct ZoomPivot {
    NSPoint location, document;
    CGFloat scale;
};

@implementation PKGrid {
    ZoomPivot _pivot;
    BOOL _pinching;
    PKPart *_cells, *_left, *_top, *_corner;
    Snapshot _table;
    std::shared_ptr<const Results> _results, _visibleRows;
    std::vector<CGFloat> _widths, _x;
    std::vector<bool> _numeric;
    NSMutableDictionary<NSNumber *, NSString *> *_cache, *_headers;
    CGFloat _gutter, _head, _rowH;
    NSTextField *_editor;
    NSString *_barDraft;
    Id _editingRow, _editingCol;
    Id _resizing, _hoverArrow;
    CGFloat _initialX, _initialWidth;
    BOOL _dragging;
    BOOL _finishing;
}
- (PKPart *)piece:(GridArea)area {
    PKPart *part = [PKPart new];
    part.grid = self;
    part.part = area;
    return part;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _zoom = 1;
        _resizing = _hoverArrow = none;
        _cache = [NSMutableDictionary dictionary];
        _headers = [NSMutableDictionary dictionary];
        _scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
        _scroll.hasVerticalScroller = YES;
        _scroll.hasHorizontalScroller = YES;
        _scroll.autohidesScrollers = YES;
        _scroll.borderType = NSNoBorder;
        _scroll.drawsBackground = NO;
        _scroll.verticalScrollElasticity = NSScrollElasticityNone;
        _scroll.horizontalScrollElasticity = NSScrollElasticityNone;
        _scroll.contentView.postsBoundsChangedNotifications = YES;
        _scroll.allowsMagnification = NO;
        [self addGestureRecognizer:[[NSMagnificationGestureRecognizer alloc] initWithTarget:self
                                                                                     action:@selector(pinch:)]];
        _cells = [self piece:GridArea::Cells];
        _left = [self piece:GridArea::Rows];
        _top = [self piece:GridArea::Columns];
        _corner = [self piece:GridArea::Corner];
        [self refreshLanguage];
        _scroll.documentView = _cells;
        for (NSView *v in @[ _scroll, _left, _top, _corner ])
            [self addSubview:v];
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(scrolled:)
                                                   name:NSViewBoundsDidChangeNotification
                                                 object:_scroll.contentView];
    }
    return self;
}
- (void)refreshLanguage {
    _top.toolTip = PKL(@"Стрелка — фильтр. С ⌥ — сразу по значению в текущей строке.\nЩелчок по названию выделит "
                       @"столбец, двойной щелчок изменит заголовок.");
    _corner.toolTip = PKL(@"Выделить таблицу (⌘A)");
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
- (NSView *)body {
    return _cells;
}
- (BOOL)editing {
    return _editor != nil;
}
- (void)focus {
    if (!_editor)
        [self.window makeFirstResponder:_cells];
}
- (Id)rowCount {
    if (!_table)
        return 0;
    if (_filtered && _visibleRows)
        return (Id)_visibleRows->rows.size();
    return _table->height() - (_header ? 1 : 0);
}
- (Id)physical:(Id)r {
    if (r >= self.rowCount)
        return none;
    if (_filtered && _visibleRows)
        return _visibleRows->rows[r];
    return r + (_header ? 1 : 0);
}
- (Id)display:(Id)r {
    if (!_table || r >= _table->height() || (_header && r == 0))
        return none;
    if (_filtered && _visibleRows) {
        auto& rows = _visibleRows->rows;
        auto it = std::lower_bound(rows.begin(), rows.end(), r);
        if (it == rows.end() || *it != r)
            return none;
        return (Id)(it - rows.begin());
    }
    return r - (_header ? 1 : 0);
}
- (void)install:(Snapshot)table header:(BOOL)header resetWidths:(BOOL)reset {
    [self finishEditing:NO];
    Id oldWidth = _table ? _table->width() : 0;
    _table = std::move(table);
    _header = header && _table && _table->height() > 1;
    _hoverArrow = none;
    _results.reset();
    _visibleRows.reset();
    _filtered = NO;
    [_cache removeAllObjects];
    [_headers removeAllObjects];
    if (!_table)
        return;
    Id n = _table->width();
    if (reset || oldWidth != n) {
        _widths.assign(n, 146);
        _numeric.assign(n, false);
        [self sample:0 end:std::min<Id>(n, 240)];
    }
    [self updateDimensions];
    if (reset)
        [_scroll.contentView scrollToPoint:NSZeroPoint];
    [self select:reset ? Selection{} : _selection reveal:NO];
}
- (void)updateCellIn:(Snapshot)table row:(Id)r column:(Id)c {
    // A scalar edit invalidates one cached label and no grid geometry.
    bool sortChanged = _table->sortColumn != table->sortColumn;
    _table = std::move(table);
    [_cache removeObjectForKey:@(addr(r, c))];
    if (_header && r == 0) {
        [_headers removeObjectForKey:@(c)];
        _top.needsDisplay = YES;
    } else {
        auto i = [self display:r];
        if (i != none)
            [_cells setNeedsDisplayInRect:[self boundsOf:i column:c]];
    }
    if (sortChanged)
        _top.needsDisplay = YES;
}
- (std::shared_ptr<const Results>)visibleRows {
    return _visibleRows;
}
- (void)setFilterColumns:(NSIndexSet *)columns {
    _filterColumns = [columns copy];
    _top.needsDisplay = YES;
}
- (void)setResults:(std::shared_ptr<const Results>)results filter:(BOOL)filter {
    [self setResults:results filter:filter within:nullptr];
}
- (void)setResults:(std::shared_ptr<const Results>)results
            filter:(BOOL)filter
            within:(std::shared_ptr<const Results>)scope {
    auto visible = filter && results ? results : scope;
    BOOL changed = visible != _visibleRows;
    if (changed && _editor)
        [self finishEditing:YES];
    Id prior = [self physical:_selection.row];
    _results = std::move(results);
    _visibleRows = std::move(visible);
    _filtered = bool(_visibleRows);
    if (changed) {
        [self updateDimensions];
        Id r = [self display:prior];
        if (r == none && _filtered && prior != none && !_visibleRows->rows.empty()) {
            auto it = std::lower_bound(_visibleRows->rows.begin(), _visibleRows->rows.end(), prior);
            r = std::min<Id>(it - _visibleRows->rows.begin(), _visibleRows->rows.size() - 1);
        }
        [self select:Selection::cell(r == none ? 0 : r, _selection.col) reveal:YES];
    } else
        [self refresh];
}
- (ZoomPivot)pivotAt:(NSPoint)location {
    NSPoint pos = _scroll.contentView.bounds.origin;
    pos.x += MAX(0, location.x - _gutter);
    pos.y += MAX(0, location.y - _head);
    return {location, NSMakePoint(pos.x / _zoom, pos.y / _zoom), _zoom};
}
- (void)zoomTo:(CGFloat)z around:(ZoomPivot)pivot {
    if (!std::isfinite(z))
        return;
    z = std::clamp<CGFloat>(z, .7, 2);
    if (fabs(z - _zoom) < .000001)
        return;
    _zoom = z;
    [self updateDimensions];
    if (_editor)
        [self layoutEditor:_editor inCell:[self boundsOf:_selection.row column:_editingCol]];
    auto clip = _scroll.contentView;
    NSRect rect = clip.bounds;
    rect.origin.x = pivot.document.x * z - MAX(0, pivot.location.x - _gutter);
    rect.origin.y = pivot.document.y * z - MAX(0, pivot.location.y - _head);
    [clip scrollToPoint:[clip constrainBoundsRect:rect].origin];
    [_scroll reflectScrolledClipView:clip];
    [_delegate gridZoomChanged];
}
- (void)pinch:(NSMagnificationGestureRecognizer *)gesture {
    if (_locked || !_table) {
        _pinching = NO;
        return;
    }
    switch (gesture.state) {
    case NSGestureRecognizerStateBegan:
        _pinching = YES;
        _pivot = [self pivotAt:[gesture locationInView:self]];
        break;
    case NSGestureRecognizerStateChanged:
    case NSGestureRecognizerStateEnded:
        if (!_pinching)
            return;
        _pinching = gesture.state != NSGestureRecognizerStateEnded;
        break;
    case NSGestureRecognizerStateCancelled:
    case NSGestureRecognizerStateFailed:
        if (_pinching)
            [self zoomTo:_pivot.scale around:_pivot];
        _pinching = NO;
        return;
    default:
        return;
    }
    [self zoomTo:_pivot.scale * (1 + gesture.magnification) around:_pivot];
}
- (void)setZoom:(CGFloat)z {
    _pinching = NO;
    NSPoint center = NSMakePoint(NSMidX(_scroll.frame), NSMidY(_scroll.frame));
    if (_table && self.rowCount && _selection.col < _widths.size()) {
        auto cell = [self boundsOf:_selection.row column:_selection.col];
        auto visible = NSIntersectionRect(cell, _scroll.contentView.bounds);
        if (!NSIsEmptyRect(visible))
            center = [_cells convertPoint:NSMakePoint(NSMidX(visible), NSMidY(visible)) toView:self];
    }
    [self zoomTo:z around:[self pivotAt:center]];
}
- (void)sample:(Id)begin end:(Id)end {
    if (!_table || begin >= end)
        return;
    Reader rd(*_table);
    std::vector<CGFloat> widths(end - begin, 0);
    std::vector<int> full(end - begin), nums(end - begin);
    NSFont *font = Font(13);
    NSDictionary *attrs = @{NSFontAttributeName : font};
    Id inspect = std::min<Id>(_table->height(), 64);
    if (_table->width() > 16384)
        inspect = std::min<Id>(inspect, 5);
    for (Id r = 0; r < inspect; r++) {
        rd.select(r);
        for (Id c = begin; c < end; ++c) {
            View val = rd.value(c);
            if (val.empty())
                continue;
            Id i = c - begin;
            double num;
            if (r || !_header) {
                ++full[i];
                if (number(val, num))
                    ++nums[i];
            }
            CGFloat w = val.size() > 256 ? 266 : ceil([DisplayValue(NSStr(val)) sizeWithAttributes:attrs].width);
            widths[i] = std::max(widths[i], w + ((r == 0 && _header) ? 69 : 29));
        }
    }
    for (Id i = 0; i < end - begin; i++) {
        _numeric[begin + i] = full[i] && nums[i] * 5 >= full[i] * 4;
        _widths[begin + i] = std::clamp<CGFloat>(widths[i], _numeric[begin + i] ? 84 : 100, 310);
    }
}
- (void)fitAll {
    if (!_table)
        return;
    [self sample:0 end:std::min<Id>(1024, _table->width())];
    [self updateDimensions];
    [self refresh];
}
- (void)autoSize:(Id)c {
    if (c >= _widths.size())
        return;
    [self sample:c end:c + 1];
    [self updateDimensions];
    [self refresh];
}
- (void)updateDimensions {
    // Filters keep physical row numbers, including a long last row at 200%.
    if (_table)
        _gutter = std::max<CGFloat>(55, ceil(28 + std::to_string(_table->height()).size() * 8 * _zoom));
    _rowH = 30 * _zoom;
    _head = round((_header ? 37 : 30) * _zoom);
    _x.resize(_widths.size() + 1);
    _x[0] = 0;
    for (size_t c = 0; c < _widths.size(); ++c)
        _x[c + 1] = _x[c] + _widths[c] * _zoom;
    _scroll.verticalLineScroll = _rowH;
    _scroll.horizontalLineScroll = 60;
    self.needsLayout = YES;
    [self positionParts];
    [self refresh];
}
- (void)positionParts {
    if (!_table || _x.empty())
        return;
    NSSize s = self.bounds.size;
    CGFloat w = MAX(0, s.width - _gutter), h = MAX(0, s.height - _head);
    _scroll.frame = NSMakeRect(_gutter, _head, w, h);
    _corner.frame = NSMakeRect(0, 0, _gutter, _head);

    auto viewport = _scroll.contentSize;
    _cells.frame = NSMakeRect(0, 0, MAX(viewport.width, _x.back()), MAX(viewport.height, _rowH * self.rowCount));
    viewport = _scroll.contentSize;
    _left.frame = NSMakeRect(0, _head, _gutter, MIN(h, viewport.height));
    _top.frame = NSMakeRect(_gutter, 0, MIN(w, viewport.width), _head);
}
- (void)layout {
    [super layout];
    [self positionParts];
}
- (void)scrolled:(NSNotification *)n {
    _top.needsDisplay = YES;
    _left.needsDisplay = YES;
    [self.window invalidateCursorRectsForView:_top];
}
- (void)refresh {
    _cells.needsDisplay = YES;
    _top.needsDisplay = YES;
    _left.needsDisplay = YES;
    _corner.needsDisplay = YES;
    [self.window invalidateCursorRectsForView:_top];
}
- (Id)columnAt:(CGFloat)x {
    if (_x.size() < 2 || x < 0)
        return 0;
    return std::min<Id>((Id)_x.size() - 2, Id(std::upper_bound(_x.begin(), _x.end(), x) - _x.begin() - 1));
}
- (Id)edgeAt:(CGFloat)x {
    auto it = std::lower_bound(_x.begin() + 1, _x.end(), x - 4);
    if (it != _x.end() && fabs(*it - x) <= 4)
        return Id(it - _x.begin() - 1);
    return none;
}
- (void)hoverHeader:(NSEvent *)event {
    Id next = none;
    if (event && _table && !_locked && _resizing == none) {
        CGFloat x = [_cells convertPoint:event.locationInWindow fromView:nil].x;
        if (x >= 0 && x < _x.back()) {
            Id c = [self columnAt:x];
            CGFloat distance = _x[c + 1] - x;
            if (distance > 4 && distance < 28 * _zoom)
                next = c;
        }
    }
    if (_hoverArrow != next) {
        _hoverArrow = next;
        _top.needsDisplay = YES;
    }
}
- (void)cursors {
    if (!_table)
        return;
    CGFloat scrollX = _scroll.contentView.bounds.origin.x;
    for (Id c = [self columnAt:scrollX]; c < _table->width() && _x[c] < scrollX + NSWidth(_top.bounds); ++c) {
        [_top addCursorRect:NSMakeRect(_x[c + 1] - scrollX - 28 * _zoom, 0, 28 * _zoom - 4, _head)
                     cursor:NSCursor.pointingHandCursor];
        [_top addCursorRect:NSMakeRect(_x[c + 1] - scrollX - 4, 0, 8, _head)
                     cursor:NSCursor.resizeLeftRightCursor];
    }
}
- (NSRect)boundsOf:(Id)r column:(Id)c {
    if (c >= _widths.size())
        return NSZeroRect;
    return NSMakeRect(_x[c], _rowH * r, _x[c + 1] - _x[c], _rowH);
}
- (NSString *)nameAt:(Id)c {
    if (!_header)
        return @"";
    if (!_headers[@(c)]) {
        Reader rd(*_table);
        auto v = rd.one(0, c).value_or(View{});
        _headers[@(c)] = DisplayValue(NSStr(preview(v, 2048)));
    }
    return _headers[@(c)];
}
- (void)paint:(GridArea)part dirty:(NSRect)dirty {
    bool body = part == GridArea::Cells;
    [(body ? Paper() : Panel()) setFill];
    NSRectFill(dirty);
    if (!_table || _x.empty())
        return;
    auto viewport = _scroll.contentView.bounds;
    Id height = self.rowCount, width = _table->width();
    CGFloat sx = NSMinX(viewport), sy = NSMinY(viewport);
    NSColor *headerFocus = Tone(0xe4efff, 0x243f61);
    NSColor *line = Tone(0xe5e9ef, 0x33373e);
    NSColor *edge = Tone(0xd3dae3, 0x41464f);
    NSColor *selected = Tone(0xe6f0ff, 0x233d61);
    NSColor *hit = Tone(0xffedb5, 0x695122);
    NSFont *small = Digits(11.5 * _zoom, NSFontWeightMedium);
    NSFont *regular = Font(13 * _zoom);
    NSFont *digits = Digits(13 * _zoom);
    NSFont *strong = Font(12.5 * _zoom, NSFontWeightSemibold);
    if (part == GridArea::Corner) {
        DrawSymbol(@"square.grid.3x3", _corner.bounds, Quiet(), 13 * _zoom);
        [edge setFill];
        NSRectFill(NSMakeRect(_gutter - 1, 0, 1, _head));
        NSRectFill(NSMakeRect(0, _head - 1, _gutter, 1));
        return;
    }
    if (part == GridArea::Columns) {
        for (Id c = [self columnAt:sx]; c < width && _x[c] < NSMaxX(viewport) + 24; c++) {
            NSRect b = [self boundsOf:0 column:c];
            b.origin.x -= sx;
            b.size.height = _head;
            bool sel = height && c >= _selection.left() && c <= _selection.right();
            if (sel) {
                [headerFocus setFill];
                NSRectFill(b);
            }
            NSString *letter = NSStr(columnName(c));
            NSString *title = _header ? [self nameAt:c] : @"";
            bool sorted = c == _table->sortColumn;
            if (title.length) {
                CGFloat l = std::max<CGFloat>(25, 11 + letter.length * 8) * _zoom;
                DrawText(letter, NSMakeRect(NSMinX(b) + 9 * _zoom, 0, l - 3, _head), small,
                         sel ? Accent() : Quiet());
                DrawText(title, NSMakeRect(NSMinX(b) + l + 6 * _zoom, 0, NSWidth(b) - l - 34 * _zoom, _head),
                         strong, sel ? Accent() : Ink());
            } else
                DrawText(letter, b, strong, sel ? Accent() : Quiet(), NSTextAlignmentCenter);
            BOOL filtering = [_filterColumns containsIndex:c];
            NSRect arrow =
                NSMakeRect(NSMaxX(b) - 25 * _zoom, floor((_head - 19 * _zoom) / 2), 20 * _zoom, 19 * _zoom);
            bool hovered = c == _hoverArrow;
            if (filtering || sorted || hovered)
                FillRound(arrow, 5 * _zoom,
                          filtering ? Accent() : [Accent() colorWithAlphaComponent:hovered ? .25 : .15]);
            DrawSymbol(filtering ? @"line.3.horizontal.decrease"
                       : sorted  ? (_table->ascending ? @"arrow.up" : @"arrow.down")
                                 : @"chevron.down",
                       arrow,
                       filtering                    ? Tone(0xffffff, 0x102138)
                       : (sorted || sel || hovered) ? Accent()
                                                    : Quiet(),
                       (sorted || filtering ? 11 : 9) * _zoom);
            [edge setFill];
            NSRectFill(NSMakeRect(NSMaxX(b) - 1, 0, 1, _head));
        }
        [edge setFill];
        NSRectFill(NSMakeRect(0, _head - 1, NSWidth(_top.bounds), 1));
        return;
    }
    Id first = std::min(height, Id(MAX(0, floor(((body ? 0 : sy) + NSMinY(dirty)) / _rowH))));
    Id last = std::min(height, Id(MAX(0, ceil(((body ? 0 : sy) + NSMaxY(dirty)) / _rowH))));
    if (part == GridArea::Rows) {
        for (Id r = first; r < last; ++r) {
            NSRect box = NSMakeRect(0, _rowH * r - sy, _gutter, _rowH);
            bool sel = r >= _selection.top() && r <= _selection.bottom();
            if (sel) {
                [headerFocus setFill];
                NSRectFill(box);
            }
            DrawText([NSString stringWithFormat:@"%u", [self physical:r] + (_header ? 0 : 1)],
                     NSInsetRect(box, 9, 0), small, sel ? Accent() : Quiet(), NSTextAlignmentRight);
            [edge setFill];
            NSRectFill(NSMakeRect(0, NSMaxY(box) - 1, _gutter, 1));
        }
        [edge setFill];
        NSRectFill(NSMakeRect(_gutter - 1, 0, 1, NSHeight(_left.bounds)));
        return;
    }
    if (!height) {
        DrawText(PKL(@"Нет подходящих строк"), NSMakeRect(sx, sy + 60, NSWidth(viewport), 28),
                 Font(16, NSFontWeightMedium), Quiet(), NSTextAlignmentCenter);
        return;
    }
    if (_cache.count > 12000)
        [_cache removeAllObjects];
    Id c0 = [self columnAt:NSMinX(dirty)], c1 = std::min(width, [self columnAt:NSMaxX(dirty)] + 1);
    Reader rd(*_table);
    NSColor *zebra = Tone(0xfafbfd, 0x202327);
    for (Id r = first; r < last; ++r) {
        CGFloat y = _rowH * r;
        if (r & 1) {
            [zebra setFill];
            NSRectFill(NSMakeRect(0, y, _x.back(), _rowH));
        }
        Id physical = [self physical:r];
        bool active = r >= _selection.top() && r <= _selection.bottom(), loaded = false;
        for (Id c = c0; c < c1; ++c) {
            NSRect cell = [self boundsOf:r column:c];
            bool marked = _results && _results->contains(physical, c);
            bool sel = active && c >= _selection.left() && c <= _selection.right();
            if (sel || marked) {
                [(marked ? hit : selected) setFill];
                NSRectFill(cell);
            }
            // AppKit places a transparent shared field editor over the cell.
            // While editing, that view is the sole owner of its glyphs.
            if (_editor && physical == _editingRow && c == _editingCol) {
                [Paper() setFill];
                NSRectFill(NSInsetRect(cell, 1, 1));
                continue;
            }
            NSNumber *key = @(addr(physical, c));
            NSString *value = _barDraft && r == _selection.row && c == _selection.col ? _barDraft : _cache[key];
            if (!value) {
                if (!loaded) {
                    rd.select(physical);
                    loaded = true;
                }
                View v = rd.value(c);
                v = preview(v, 2048);
                value = DisplayValue(NSStr(v));
                _cache[key] = value;
            }
            if (value.length)
                DrawText(value, NSInsetRect(cell, 10 * _zoom, 0), _numeric[c] ? digits : regular, Ink(),
                         _numeric[c] ? NSTextAlignmentRight : NSTextAlignmentLeft);
        }
        [line setFill];
        NSRectFill(NSMakeRect(0, y + _rowH - 1, _x.back(), 1));
    }
    [line setFill];
    for (Id c = c0; c < c1; c++)
        NSRectFill(NSMakeRect(_x[c + 1] - 1, 0, 1, height * _rowH));
    auto a = [self boundsOf:_selection.top() column:_selection.left()];
    auto b = [self boundsOf:_selection.bottom() column:_selection.right()];
    NSRect range = NSUnionRect(a, b);
    [Accent() setStroke];
    StrokeRound(NSInsetRect(range, 1, 1), 0, Accent(), 2);
    if (_selection.count() > 1) {
        [[Accent() colorWithAlphaComponent:.8] setStroke];
        StrokeRound(NSInsetRect([self boundsOf:_selection.row column:_selection.col], .75, .75), 0,
                    [Accent() colorWithAlphaComponent:.8], 1.5);
    }
}

- (NSString *)voiceValue {
    if (!self.rowCount)
        return PKL(@"Нет данных");
    Id r = [self physical:_selection.row], c = _selection.col;
    NSString *text = _barDraft;
    if (_editor && r == _editingRow && c == _editingCol)
        text = _editor.currentEditor.string ?: _editor.stringValue;
    if (!text) {
        Reader reader(*_table);
        text = NSStr(preview(reader.one(r, c).value_or(View{}), 8192));
    }
    return [NSString
        stringWithFormat:@"%@%u, %@, %@", NSStr(columnName(c)), r + (_header ? 0 : 1), [self nameAt:c], text];
}
- (void)select:(Selection)sel reveal:(BOOL)show {
    if (!_table)
        return;
    Id last = self.rowCount ? self.rowCount - 1 : 0, c = _table->width() - 1;
    sel.row = std::min(sel.row, last);
    sel.endRow = std::min(sel.endRow, last);
    sel.col = std::min(sel.col, c);
    sel.endCol = std::min(sel.endCol, c);
    auto old = _selection;
    _selection = sel;
    if (show && self.rowCount)
        [self reveal:sel.endRow column:sel.endCol];
    auto invalidate = [&](Selection s) {
        auto a = [self boundsOf:s.top() column:s.left()], b = [self boundsOf:s.bottom() column:s.right()];
        [_cells setNeedsDisplayInRect:NSInsetRect(NSUnionRect(a, b), -3, -3)];
    };
    invalidate(old);
    invalidate(sel);
    _top.needsDisplay = YES;
    _left.needsDisplay = YES;
    [_delegate gridSelectionChanged];
    NSAccessibilityPostNotification(_cells, NSAccessibilityValueChangedNotification);
}
- (void)reveal:(Id)r column:(Id)c {
    auto rect = [self boundsOf:r column:c];
    NSRect vp = _scroll.contentView.bounds;
    rect.size.width = std::min(rect.size.width, NSWidth(vp));
    [_cells scrollRectToVisible:rect];
}
- (void)selectPhysical:(Id)r column:(Id)c {
    Id pos = [self display:r];
    if (pos != none)
        [self select:Selection::cell(pos, c) reveal:YES];
}
- (void)selectAll:(id)sender {
    [self finishEditing:YES];
    if (!self.rowCount)
        return;
    [self select:{0, 0, self.rowCount - 1, _table->width() - 1} reveal:NO];
}
- (void)selectRow:(id)sender {
    if (!self.rowCount)
        return;
    [self select:{_selection.row, 0, _selection.endRow, _table->width() - 1} reveal:NO];
}
- (void)selectColumn:(id)sender {
    if (!self.rowCount)
        return;
    [self select:{0, _selection.col, self.rowCount - 1, _selection.endCol} reveal:NO];
}
- (void)moveByRows:(int)dr columns:(int)dc extend:(BOOL)extend {
    if (!_table || !self.rowCount)
        return;
    Id r =
        Id(std::clamp<int64_t>(int64_t(extend ? _selection.endRow : _selection.row) + dr, 0, self.rowCount - 1));
    Id c =
        Id(std::clamp<int64_t>(int64_t(extend ? _selection.endCol : _selection.col) + dc, 0, _table->width() - 1));
    Selection sel = extend ? Selection{_selection.row, _selection.col, r, c} : Selection::cell(r, c);
    [self select:sel reveal:YES];
}
- (void)mouse:(NSEvent *)e part:(GridArea)part {
    if (!_table || _locked)
        return;
    [self finishEditing:YES];
    [self focus];
    if (part == GridArea::Corner) {
        [self selectAll:nil];
        return;
    }
    NSPoint pos = [_cells convertPoint:e.locationInWindow fromView:nil];
    Id c = [self columnAt:pos.x];
    Id r = self.rowCount ? std::min(self.rowCount - 1, Id(MAX(0, floor(pos.y / _rowH)))) : 0;
    BOOL shift = (e.modifierFlags & NSEventModifierFlagShift) != 0;
    Selection s = shift ? _selection : Selection::cell(r, c);
    s.endRow = r;
    s.endCol = c;
    if (part == GridArea::Columns) {
        if (pos.x > _x.back() + 4)
            return;
        auto edge = [self edgeAt:pos.x];
        if (edge != none) {
            if (e.clickCount == 2) {
                [self autoSize:edge];
                return;
            }
            _resizing = edge;
            _initialX = e.locationInWindow.x;
            _initialWidth = _widths[edge];
            [NSCursor.resizeLeftRightCursor push];
            return;
        }
        if (_x[c + 1] - pos.x < 28 * _zoom) {
            if (e.modifierFlags & NSEventModifierFlagOption) {
                [_delegate filterAtRow:[self physical:_selection.row] column:c];
                return;
            }
            NSRect anchor =
                NSMakeRect(_x[c + 1] - _scroll.contentView.bounds.origin.x - 26 * _zoom, 0, 22 * _zoom, _head);
            [_delegate quickFilter:c anchor:[_top convertRect:anchor toView:self]];
            return;
        }
        s.row = 0;
        s.endRow = self.rowCount ? self.rowCount - 1 : 0;
        [self select:s reveal:NO];
        if (e.clickCount == 2 && _header) {
            [_delegate renameColumn:nil];
            return;
        }
    } else if (part == GridArea::Rows) {
        if (pos.y >= _rowH * self.rowCount)
            return;
        s.col = 0;
        s.endCol = _table->width() - 1;
        [self select:s reveal:NO];
    } else {
        if (pos.x >= _x.back() || pos.y >= _rowH * self.rowCount)
            return;
        [self select:s reveal:NO];
        if (e.clickCount == 2) {
            [self edit:nil];
            return;
        }
    }
    _dragging = YES;
}
- (void)drag:(NSEvent *)e part:(GridArea)part {
    if (_resizing != none && _resizing < _widths.size()) {
        _widths[_resizing] =
            std::clamp<CGFloat>(_initialWidth + (e.locationInWindow.x - _initialX) / _zoom, 52, 1600);
        [self updateDimensions];
        return;
    }
    if (!_dragging || !self.rowCount)
        return;
    if (part == GridArea::Cells)
        [_cells autoscroll:e];
    NSPoint pos = [_cells convertPoint:e.locationInWindow fromView:nil];
    Selection s = _selection;
    if (part != GridArea::Columns)
        s.endRow = std::min(self.rowCount - 1, Id(MAX(0, floor(pos.y / _rowH))));
    if (part != GridArea::Rows)
        s.endCol = [self columnAt:pos.x];
    if (s.endRow != _selection.endRow || s.endCol != _selection.endCol)
        [self select:s reveal:NO];
}
- (void)endDrag {
    _dragging = NO;
    if (_resizing != none) {
        [NSCursor pop];
        _resizing = none;
        [self.window invalidateCursorRectsForView:_top];
    }
}
- (void)context:(NSEvent *)e part:(GridArea)part {
    if (!_table || _locked)
        return;
    [self finishEditing:YES];
    [self focus];
    NSPoint pos = [_cells convertPoint:e.locationInWindow fromView:nil];
    Id c = [self columnAt:pos.x];
    Id r = self.rowCount ? std::min(self.rowCount - 1, Id(MAX(0, floor(pos.y / _rowH)))) : 0;
    if (part == GridArea::Columns) {
        if (c < _selection.left() || c > _selection.right() || _selection.height() != self.rowCount)
            [self select:{0, c, self.rowCount ? self.rowCount - 1 : 0, c} reveal:NO];
    } else if (part == GridArea::Rows) {
        if (r < _selection.top() || r > _selection.bottom() || _selection.width() != _table->width())
            [self select:{r, 0, r, _table->width() - 1} reveal:NO];
    } else if (c < _selection.left() || c > _selection.right() || r < _selection.top() ||
               r > _selection.bottom()) {
        [self select:Selection::cell(r, c) reveal:NO];
    }
    NSMenu *menu = [_delegate menuForArea:part];
    if (menu)
        [NSMenu popUpContextMenu:menu withEvent:e forView:self];
}
- (void)mirrorDraft:(NSString *)draft {
    if (!_barDraft && !draft)
        return;
    if (draft.length > 2048) {
        NSRange prefix = [draft rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 2048)];
        draft = [[draft substringWithRange:prefix] stringByAppendingString:@"…"];
    }
    _barDraft = draft ? [DisplayValue(draft) copy] : nil;
    if (self.rowCount)
        [_cells setNeedsDisplayInRect:[self boundsOf:_selection.row column:_selection.col]];
}
- (void)layoutEditor:(NSTextField *)field inCell:(NSRect)cell {
    field.font = _numeric[_editingCol] ? Digits(13 * _zoom) : Font(13 * _zoom);
    field.currentEditor.font = field.font;
    CGFloat inset = MAX(3, round(10 * _zoom) - 2);
    CGFloat height = MIN(_rowH - 4, ceil(field.intrinsicContentSize.height));
    field.frame = NSMakeRect(NSMinX(cell) + inset, NSMinY(cell) + floor((_rowH - height) / 2),
                             MAX(8, NSWidth(cell) - 2 * inset), height);
}
- (void)edit:(NSString *)seed {
    if (_locked || _editor || !_table || !self.rowCount)
        return;
    _editingRow = [self physical:_selection.row];
    _editingCol = _selection.col;
    if (_selection.count() > 1)
        [self select:Selection::cell(_selection.row, _selection.col) reveal:NO];
    NSString *value = seed ?: NSStr(_table->cell(_editingRow, _editingCol));
    if (!seed && (value.length > 8192 ||
                  [value rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound)) {
        [_delegate openCellSheet:nil];
        return;
    }
    [self reveal:_selection.row column:_selection.col];
    NSRect cell = [self boundsOf:_selection.row column:_editingCol];
    auto field = Input(@"", 13 * _zoom);
    field.bordered = NO;
    field.bezeled = NO;
    field.drawsBackground = YES;
    field.backgroundColor = Paper();
    field.textColor = Ink();
    field.focusRingType = NSFocusRingTypeNone;
    field.alignment = _numeric[_editingCol] ? NSTextAlignmentRight : NSTextAlignmentLeft;
    field.accessibilityLabel = [NSString
        stringWithFormat:PKL(@"Ячейка %@%u"), NSStr(columnName(_editingCol)), _editingRow + (_header ? 0 : 1)];
    [self layoutEditor:field inCell:cell];
    field.stringValue = value;
    field.delegate = self;
    [_cells addSubview:field];
    _editor = field;
    [_cells setNeedsDisplayInRect:cell];
    if (![self.window makeFirstResponder:field]) {
        [self finishEditing:NO];
        return;
    }
    [_delegate showDraft:value];
    NSTextView *ed = (NSTextView *)field.currentEditor;
    ed.automaticQuoteSubstitutionEnabled = NO;
    ed.automaticDashSubstitutionEnabled = NO;
    ed.automaticTextReplacementEnabled = NO;
    ed.automaticSpellingCorrectionEnabled = NO;
    ed.continuousSpellCheckingEnabled = NO;
    ed.selectedRange = seed ? NSMakeRange(value.length, 0) : NSMakeRange(0, value.length);
}
- (void)finishEditing:(BOOL)commit {
    if (!_editor || _finishing)
        return;
    _finishing = YES;
    auto field = _editor;
    NSString *s = [field.currentEditor ? field.currentEditor.string : field.stringValue copy];
    NSRect oldFrame = field.frame;
    Id row = _editingRow, col = _editingCol;
    _editor = nil;
    field.delegate = nil;
    [field abortEditing];
    [field removeFromSuperview];
    [_cells setNeedsDisplayInRect:NSInsetRect(oldFrame, -14 * _zoom, -10 * _zoom)];
    if (commit)
        [_delegate editValue:s row:row col:col];
    _finishing = NO;
    [_delegate showDraft:nil];
}
- (void)controlTextDidChange:(NSNotification *)n {
    if (n.object == _editor)
        [_delegate showDraft:_editor.currentEditor.string ?: _editor.stringValue];
}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)action {
    BOOL cancel = action == @selector(cancelOperation:);
    int dx = action == @selector(insertTab:) ? 1 : action == @selector(insertBacktab:) ? -1 : 0;
    int dy = action == @selector(insertNewline:)
                 ? (NSApp.currentEvent.modifierFlags & NSEventModifierFlagShift ? -1 : 1)
             : action == @selector(moveUp:)   ? -1
             : action == @selector(moveDown:) ? 1
                                              : 0;
    if (!cancel && !dx && !dy)
        return NO;
    [self finishEditing:!cancel];
    [self focus];
    if (dx || dy)
        [self moveByRows:dy columns:dx extend:NO];
    return YES;
}
- (void)controlTextDidEndEditing:(NSNotification *)n {
    if (n.object == _editor)
        [self finishEditing:YES];
}
- (void)handleKey:(NSEvent *)e {
    if (!_table || _locked)
        return;
    auto mods = e.modifierFlags;
    BOOL shift = (mods & NSEventModifierFlagShift) != 0;
    BOOL cmd = (mods & NSEventModifierFlagCommand) != 0;
    int jump = cmd ? int(maxRows) : 1;
    int page = std::max(1, int(NSHeight(_scroll.contentView.bounds) / _rowH) - 1);
    int dr = 0, dc = 0;
    switch (e.keyCode) {
    case kVK_UpArrow:
        dr = -jump;
        break;
    case kVK_DownArrow:
        if ((mods & NSEventModifierFlagOption) && !cmd) {
            [self reveal:_selection.row column:_selection.col];
            NSRect anchor = NSMakeRect(_x[_selection.col + 1] - _scroll.contentView.bounds.origin.x - 26 * _zoom,
                                       0, 22 * _zoom, _head);
            [_delegate quickFilter:_selection.col anchor:[_top convertRect:anchor toView:self]];
            return;
        }
        dr = jump;
        break;
    case kVK_LeftArrow:
        dc = -jump;
        break;
    case kVK_RightArrow:
        dc = jump;
        break;
    case kVK_PageUp:
        dr = -page;
        break;
    case kVK_PageDown:
        dr = page;
        break;
    case kVK_Home:
        dr = -int(maxRows);
        dc = -int(maxColumns);
        break;
    case kVK_End:
        dr = int(maxRows);
        dc = int(maxColumns);
        break;
    case kVK_Tab:
        dc = shift ? -1 : 1;
        shift = NO;
        break;
    case kVK_Delete:
    case kVK_ForwardDelete:
        [_delegate clearCells:nil];
        return;
    case kVK_Return:
    case kVK_ANSI_KeypadEnter:
    case kVK_F2:
        if (mods & NSEventModifierFlagOption)
            [_delegate openCellSheet:nil];
        else
            [self edit:nil];
        return;
    case kVK_Escape:
        if ([_delegate hasFindBar])
            [_delegate closeFind:nil];
        else if (_filtered)
            [_delegate clearFilters:nil];
        else
            [self select:Selection::cell(_selection.row, _selection.col) reveal:YES];
        return;
    default: {
        NSString *str = e.characters;
        if (!cmd && !(mods & NSEventModifierFlagControl) && str.length && [str characterAtIndex:0] >= 32 &&
            [str characterAtIndex:0] < 0xf700) {
            [self edit:str];
            return;
        }
        NSBeep();
        return;
    }
    }
    [self moveByRows:dr columns:dc extend:shift];
}
@end
