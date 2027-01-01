#import "UserFile.h"
#import <Foundation/Foundation.h>

namespace pk {
Stamp writeUserFile(View bytes, const string& path, std::optional<Stamp> expected, const Cancel& cancel) {
    poll(cancel);
    // AppKit grants the chosen file, not its parent. Ask Foundation for a private staging
    // directory on that volume, then use the same guarded atomic rename as batch saves.
    auto manager = NSFileManager.defaultManager;
    auto destination = [NSURL fileURLWithFileSystemRepresentation:path.c_str() isDirectory:NO relativeToURL:nil];
    NSURL *stage = [manager URLForDirectory:NSItemReplacementDirectory
                                   inDomain:NSUserDomainMask
                          appropriateForURL:destination
                                     create:YES
                                      error:nullptr];
    if (!stage)
        return writeAtomic(bytes, path, expected, cancel);
    @try {
        return writeAtomic(bytes, path, expected, cancel, stage.fileSystemRepresentation);
    } @finally {
        [manager removeItemAtURL:stage error:nullptr];
    }
}
} // namespace pk
