#pragma once
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "Table.hpp"
#import "Preferences.h"

NSString *NSStr(pk::View value);
std::string UTF(NSString *value);
NSString *Count(uint64_t n);
NSString *FileSize(uint64_t bytes);
NSString *SepName(uint8_t sep);
NSString *Columns(uint64_t n);
NSString *Rows(uint64_t n);
NSColor *Tone(unsigned light, unsigned dark);
NSColor *Accent(void);
NSColor *Hairline(void);
NSColor *Paper(void);
NSColor *Panel(void);
NSColor *Ink(void);
NSColor *Quiet(void);
NSFont *Font(CGFloat size, NSFontWeight weight = NSFontWeightRegular);
NSFont *Digits(CGFloat size, NSFontWeight weight = NSFontWeightRegular);
NSImage *Symbol(NSString *name, CGFloat size = 15, NSFontWeight weight = NSFontWeightRegular);
void FillRound(NSRect rect, CGFloat radius, NSColor *color);
void StrokeRound(NSRect rect, CGFloat radius, NSColor *color, CGFloat width = 1);
void DrawText(NSString *s, NSRect rect, NSFont *font, NSColor *color,
              NSTextAlignment alignment = NSTextAlignmentLeft);
void DrawSymbol(NSString *name, NSRect rect, NSColor *color, CGFloat size = 15);
NSTextField *Label(NSString *text, CGFloat size = 13, NSFontWeight weight = NSFontWeightRegular,
                   NSColor *color = nil);
NSTextField *Input(NSString *placeholder, CGFloat size = 13);
NSButton *Button(NSString *title, id target, SEL action);
NSButton *Check(NSString *title, id target, SEL action);
NSMenuItem *Item(NSString *title, SEL action, NSString *key = @"", id target = nil,
                 NSEventModifierFlags flags = NSEventModifierFlagCommand);
NSMenuItem *MenuIcon(NSString *title, SEL action, NSString *symbol, id target = nil);
void Alert(NSWindow *window, NSString *message, NSString *details);
void Confirm(NSWindow *window, NSString *message, NSString *details, NSString *button, void (^accept)(void));
void Main(void (^block)(void));
void Worker(void (^block)(void));
void Later(double delay, void (^block)(void));
void Voice(NSView *view, NSString *text);
NSArray<NSURL *> *DroppedFiles(id<NSDraggingInfo> sender);
void OpenFiles(NSArray<NSURL *> *urls);
NSString *DisplayValue(NSString *source);

@interface PKFlipped : NSView
@end
typedef NS_ENUM(NSInteger, PKSurface) { PKLight, PKChrome, PKFoot, PKSearch, PKPlain };
@interface PKPane : PKFlipped
@property (nonatomic) PKSurface style;
@property (nonatomic) BOOL lineTop;
@property (nonatomic) BOOL lineBottom;
@property (nonatomic) BOOL dragFiles;
@property (nonatomic, copy) void (^resizeBlock)(NSSize);
- (instancetype)initWithStyle:(PKSurface)style;
@end
@interface PKTool : NSButton
@property (nonatomic, copy) NSString *glyph;
@property (nonatomic) BOOL selected;
@property (nonatomic) BOOL primary;
@property (nonatomic) BOOL arrow;
@property (nonatomic) BOOL subtle;
@property (nonatomic) CGFloat iconSize;
@property (nonatomic) CGFloat textSize;
@end
PKTool *Tool(NSString *glyph, NSString *title, NSString *tip, id target, SEL action);
NSView *Divider(void);
