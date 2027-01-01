#pragma once
#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// The system is the source of truth. Only the previous application's identifier is remembered.
@interface PKCSVAssociation : NSObject
- (instancetype)initWithWorkspace:(NSWorkspace *)workspace
                      application:(NSBundle *)application
                         defaults:(NSUserDefaults *)defaults;
@property (nonatomic, readonly) NSURL *applicationURL;
@property (nonatomic, readonly) NSURL *currentApplication;
@property (nonatomic, readonly) NSURL *previousApplication;
@property (nonatomic, readonly) BOOL changing;
- (BOOL)isOurApplication:(NSURL *)url;
- (void)changeFrom:(NSURL *)current to:(NSURL *)target completion:(void (^)(NSError *error))completion;
@end
