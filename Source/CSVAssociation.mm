#import "CSVAssociation.h"
#import "Preferences.h"

namespace {
NSString *const priorKey = @"PreviousCSVApplicationIdentifier";

bool sameApp(NSURL *a, NSURL *b) {
    if (!a || !b)
        return a == b;
    return [a.URLByResolvingSymlinksInPath.path isEqual:b.URLByResolvingSymlinksInPath.path];
}

NSError *failure(NSString *reason) {
    return [NSError errorWithDomain:@"app.bloodcsv.association"
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey : reason}];
}
} // namespace

@implementation PKCSVAssociation {
    NSWorkspace *_workspace;
    NSBundle *_bundle;
    NSUserDefaults *_defaults;
}
- (instancetype)init {
    return [self initWithWorkspace:NSWorkspace.sharedWorkspace
                       application:NSBundle.mainBundle
                          defaults:NSUserDefaults.standardUserDefaults];
}
- (instancetype)initWithWorkspace:(NSWorkspace *)workspace
                      application:(NSBundle *)application
                         defaults:(NSUserDefaults *)defaults {
    if ((self = [super init])) {
        _workspace = workspace;
        _bundle = application;
        _defaults = defaults;
    }
    return self;
}
- (NSURL *)applicationURL {
    return _bundle.bundleURL;
}
- (NSURL *)currentApplication {
    return [_workspace URLForApplicationToOpenContentType:UTTypeCommaSeparatedText];
}
- (BOOL)isOurApplication:(NSURL *)url {
    return url && sameApp(url, self.applicationURL);
}
- (NSURL *)previousApplication {
    auto identifier = [_defaults stringForKey:priorKey];
    if (!identifier.length || [identifier isEqual:_bundle.bundleIdentifier])
        return nil;
    auto url = [_workspace URLForApplicationWithBundleIdentifier:identifier];
    if (!url || ![[NSBundle bundleWithURL:url].bundleIdentifier isEqual:identifier])
        return nil;
    return url;
}
- (void)changeFrom:(NSURL *)current to:(NSURL *)target completion:(void (^)(NSError *))completion {
    if (_changing) {
        completion(failure(PKL(@"Дождитесь ответа macOS.")));
        return;
    }
    // A Finder change while the confirmation sheet is open must not be overwritten.
    if (!sameApp(current, self.currentApplication)) {
        completion(failure(PKL(@"Программа для CSV уже изменилась. Откройте настройку ещё раз.")));
        return;
    }
    bool assigning = [self isOurApplication:target];
    if (!target ||
        (!assigning && (![self isOurApplication:current] || !sameApp(target, self.previousApplication)))) {
        completion(failure(PKL(@"Прежняя программа недоступна.")));
        return;
    }
    if (sameApp(current, target)) {
        completion(nil);
        return;
    }
    auto oldID = current ? [NSBundle bundleWithURL:current].bundleIdentifier : nil;
    _changing = YES;
    NSWorkspace *workspace = _workspace;
    [workspace setDefaultApplicationAtURL:target
                        toOpenContentType:UTTypeCommaSeparatedText
                        completionHandler:^(NSError *error) {
                            dispatch_async(dispatch_get_main_queue(), ^{
                                self->_changing = NO;
                                if (!sameApp(target, self.currentApplication)) {
                                    completion(error ?: failure(PKL(@"macOS сохранила прежнюю настройку.")));
                                    return;
                                }
                                if (assigning && oldID.length && ![oldID isEqual:self->_bundle.bundleIdentifier])
                                    [self->_defaults setObject:oldID forKey:priorKey];
                                else
                                    [self->_defaults removeObjectForKey:priorKey];
                                completion(nil);
                            });
                        }];
}
@end
