#pragma once
#import "Grid.h"
#include "Studio.hpp"
#include <deque>
#import <Carbon/Carbon.h>

struct Revision {
    pk::Snapshot table;
    Selection selection;
    bool header = false;
    std::string action;
    bool preserveLeadingColumns = false;
};
@class PKEditor, PKStudio;
@protocol PKOwner
- (void)closed:(PKEditor *)editor;
- (void)rememberURL:(NSURL *)url;
- (void)ready:(PKEditor *)editor;
@end

@interface PKEditor : NSWindowController <PKGridDelegate, NSWindowDelegate, NSTextFieldDelegate,
                                          NSSearchFieldDelegate, NSMenuItemValidation> {
  @protected
    NSURL *_fileURL;
    pk::Snapshot _table, _saved;
    pk::Stamp _stamp;
    size_t _historyLimit;
    std::deque<Revision> _undo, _redo;
    std::shared_ptr<const pk::Results> _results;
    pk::Cancel _task, _pendingFind;
    std::map<pk::Id, pk::studio::Condition> _columnFilters;
    std::shared_ptr<const pk::Results> _quickRows, _fixedRows;
    NSPopover *_quickPopover;
    PKStudio *_studio;
    NSArray<NSString *> *_variants;
    PKTool *_quickTool, *_clearFilters, *_bulk;
    BOOL _sample, _closing, _saving, _header, _busy, _isFind, _replaceMode, _editingBar, _suppressSearch;
    BOOL _waitingFind, _needsScope, _pendingRows;
    uint64_t _statusEpoch, _searchVersion, _recentBytes;
    NSString *_message, *_originalValue;
    pk::Id _barRow, _barCol;
    std::function<void(bool)> _afterSave;
    PKPane *_root, *_toolbar, *_searchRow, *_replaceRow, *_formula, *_foot, *_cover;
    PKGrid *_grid;
    PKTool *_open, *_save, *_undoTool, *_redoTool, *_insert, *_sort, *_format, *_replaceToggle, *_frequencies,
        *_expand, *_pin, *_summary, *_zoom, *_discardDraft, *_confirmDraft;
    PKTool *_matchCase, *_whole, *_regex, *_filter, *_previous, *_following, *_done, *_cancel;
    NSView *_sep1, *_sep2, *_sep3, *_sep4, *_sep5;
    NSSearchField *_search;
    NSPopUpButton *_scope;
    NSTextField *_address, *_value, *_counts, *_info, *_progressText, *_found, *_newText, *_replacementCaption;
    NSButton *_replaceOne, *_replaceAll;
    NSProgressIndicator *_wheel;
}
@property (nonatomic, weak) id<PKOwner> coordinator;
@property (nonatomic, readonly) NSURL *fileURL;
@property (nonatomic, readonly) BOOL dirty;
@property (nonatomic, readonly) BOOL busy;
@property (nonatomic, readonly) BOOL sample;
@property (nonatomic, readonly) PKGrid *grid;
@property (nonatomic, readonly) pk::Snapshot table;
- (instancetype)initWithOwner:(id<PKOwner>)owner;
- (void)start:(NSURL *)url options:(pk::Options)o sample:(BOOL)sample;
- (void)newDocument;
- (void)buildInterface;
- (void)arrange:(NSSize)size;
- (void)refresh;
- (void)refreshStatus;
- (void)status:(NSString *)message;
- (void)updateUndo;
- (void)applyHistoryLimit;
- (void)refreshLanguage;
- (void)presentTable:(pk::Snapshot)table reset:(BOOL)reset selection:(Selection)selection;
- (void)apply:(pk::Snapshot)table action:(NSString *)action select:(Selection)selection;
- (void)apply:(pk::Snapshot)table action:(NSString *)action select:(Selection)selection appendColumns:(BOOL)append;
- (void)mutate:(NSString *)action select:(Selection)selection change:(std::function<void(pk::Table&)>)fn;
- (void)asyncChange:(NSString *)action
             select:(Selection)selection
              build:(std::function<pk::Table(const pk::Table&, const pk::Cancel&)>)fn;
- (pk::Cancel)begin:(NSString *)title;
- (BOOL)end:(pk::Cancel)job;
- (void)cancelJob:(id)sender;
- (void)requestClose:(void (^)(BOOL allow))handler;
- (void)changeHeader:(id)sender;
- (void)goTo:(id)sender;
- (void)fitColumns:(id)sender;
- (void)zoomIn:(id)sender;
- (void)zoomOut:(id)sender;
- (void)zoomReset:(id)sender;
- (void)showZoom:(id)sender;
- (void)undoChange:(id)sender;
- (void)redoChange:(id)sender;
- (void)focusGrid;
- (void)commitControls;
- (void)finishValue;
- (void)publishRows;
- (void)publishWhenIdle;
@end

@interface PKEditor (StudioActions)
- (void)openStudio:(id)sender;
- (void)openCharts:(id)sender;
- (void)openRecipes:(id)sender;
- (void)openDataTool:(id)sender;
- (void)launchStudio:(NSString *)tool;
- (void)studioClosed;
@end
@interface PKEditor (QuickFilter) <NSPopoverDelegate>
- (void)quickFilter:(pk::Id)column anchor:(NSRect)box;
- (void)filterCurrentColumn:(id)sender;
- (void)clearFilters:(id)sender;
- (void)filterWith:(pk::studio::Condition)condition;
- (void)showFilteredRows:(std::shared_ptr<const pk::Results>)rows;
- (void)updateQuickState;
- (void)reapplyFilters;
- (void)filterAtRow:(pk::Id)physical column:(pk::Id)column;
- (void)popoverDidClose:(NSNotification *)notification;
- (void)toggleSort:(id)sender;
@end
@interface PKEditor (Values)
- (void)inspectColumn:(id)sender;
@end

@interface PKEditor (EditActions)
- (void)clearCells:(id)sender;
- (void)openCellSheet:(id)sender;
- (void)renameColumn:(id)sender;
- (NSMenu *)menuForArea:(GridArea)area;
- (void)showInsert:(id)sender;
- (void)rowAbove:(id)sender;
- (void)rowBelow:(id)sender;
- (void)columnLeft:(id)sender;
- (void)columnRight:(id)sender;
- (void)insertCells:(id)sender;
- (void)removeCells:(id)sender;
- (void)removeRows:(id)sender;
- (void)removeColumns:(id)sender;
- (void)copy:(id)sender;
- (void)cut:(id)sender;
- (void)copyCSV:(id)sender;
- (void)paste:(id)sender;
- (void)pasteCSV:(id)sender;
- (void)selectAll:(id)sender;
- (void)selectRow:(id)sender;
- (void)selectColumn:(id)sender;
- (void)sortAscending:(id)sender;
- (void)sortDescending:(id)sender;
- (void)autoSizeColumn:(id)sender;
- (void)fillDown:(id)sender;
- (void)duplicateRows:(id)sender;
- (void)editCell:(id)sender;
@end
@interface PKEditor (FindActions)
- (pk::Query)currentQuery;
- (void)refreshFind:(BOOL)jump;
- (void)activateFind:(BOOL)replace;
- (void)scopeOptions;
- (void)updateFindButtons;
- (void)findText:(id)sender;
- (void)findInColumn:(id)sender;
- (void)findSelection:(id)sender;
- (void)filterValue:(id)sender;
- (void)findAndReplace:(id)sender;
- (void)nextMatch:(id)sender;
- (void)previousMatch:(id)sender;
- (void)changeSearch:(id)sender;
- (void)filterResults:(id)sender;
- (void)replaceOne:(id)sender;
- (void)replaceAll:(id)sender;
- (void)toggleReplace:(id)sender;
- (void)closeFind:(id)sender;
@end
@interface PKEditor (Files)
- (void)closeAfterSaving:(std::function<void(bool)>)handler;
- (void)showFormat:(id)sender;
- (void)write:(NSURL *)url table:(pk::Snapshot)table exportOnly:(BOOL)exportOnly check:(BOOL)check;
- (void)saveFile:(id)sender;
- (void)saveFileAs:(id)sender;
- (void)saveSelection:(id)sender;
- (void)exportVisible:(id)sender;
- (void)reopenFile:(id)sender;
- (void)outputSettings:(id)sender;
- (void)revealFile:(id)sender;
@end
