#pragma once
#import "Support.h"
@interface PKFormat : PKFlipped
- (instancetype)initRead:(NSURL *)url;
- (instancetype)initWrite:(pk::Format)format normalized:(BOOL)normalize;
- (pk::Options)options;
- (pk::Format)format;
- (BOOL)normalize;
- (BOOL)valid:(NSWindow *)parent;
@end
