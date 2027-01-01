#pragma once
#import "Support.h"
#include <cmath>

struct Selection {
    pk::Id row = 0, col = 0, endRow = 0, endCol = 0;
    pk::Id top() const { return std::min(row, endRow); }
    pk::Id bottom() const { return std::max(row, endRow); }
    pk::Id left() const { return std::min(col, endCol); }
    pk::Id right() const { return std::max(col, endCol); }
    pk::Id width() const { return right() - left() + 1; }
    pk::Id height() const { return bottom() - top() + 1; }
    uint64_t count() const { return uint64_t(width()) * height(); }
    static Selection cell(pk::Id r, pk::Id c) { return {r, c, r, c}; }
};
enum class GridArea { Cells, Columns, Rows, Corner };
@protocol PKGridDelegate
- (void)gridSelectionChanged;
- (void)gridZoomChanged;
- (void)showDraft:(NSString *)draft;
- (BOOL)hasFindBar;
- (void)editValue:(NSString *)value row:(pk::Id)physical col:(pk::Id)c;
@optional
- (void)openCellSheet:(id)sender;
- (void)renameColumn:(id)sender;
- (void)clearCells:(id)sender;
- (void)closeFind:(id)sender;
- (void)clearFilters:(id)sender;
- (void)quickFilter:(pk::Id)column anchor:(NSRect)box;
- (void)filterAtRow:(pk::Id)physical column:(pk::Id)column;
- (NSMenu *)menuForArea:(GridArea)area;
@end

@interface PKGrid : PKFlipped <NSTextFieldDelegate>
@property (nonatomic, weak) id<PKGridDelegate> delegate;
@property (nonatomic, readonly) Selection selection;
@property (nonatomic, readonly) BOOL header;
@property (nonatomic, readonly) BOOL filtered;
@property (nonatomic, readonly) std::shared_ptr<const pk::Results> visibleRows;
@property (nonatomic, copy) NSIndexSet *filterColumns;
@property (nonatomic, readonly) pk::Id rowCount;
@property (nonatomic, readonly) NSScrollView *scroll;
@property (nonatomic, readonly) NSView *body;
@property (nonatomic, readonly) BOOL editing;
@property (nonatomic) CGFloat zoom;
@property (nonatomic) BOOL locked;
- (void)install:(pk::Snapshot)table header:(BOOL)header resetWidths:(BOOL)reset;
- (void)updateCellIn:(pk::Snapshot)table row:(pk::Id)row column:(pk::Id)c;
- (void)setResults:(std::shared_ptr<const pk::Results>)results filter:(BOOL)filter;
- (void)setResults:(std::shared_ptr<const pk::Results>)results
            filter:(BOOL)filter
            within:(std::shared_ptr<const pk::Results>)scope;
- (pk::Id)physical:(pk::Id)display;
- (pk::Id)display:(pk::Id)physical;
- (void)select:(Selection)selection reveal:(BOOL)show;
- (void)selectPhysical:(pk::Id)row column:(pk::Id)col;
- (void)focus;
- (void)refreshLanguage;
- (void)finishEditing:(BOOL)commit;
- (void)mirrorDraft:(NSString *)draft;
- (void)edit:(NSString *)seed;
- (void)autoSize:(pk::Id)column;
- (void)fitAll;
- (void)moveByRows:(int)dr columns:(int)dc extend:(BOOL)extend;
- (void)selectAll:(id)sender;
- (void)selectRow:(id)sender;
- (void)selectColumn:(id)sender;
- (NSRect)boundsOf:(pk::Id)row column:(pk::Id)col;
- (void)handleKey:(NSEvent *)e;
@end
