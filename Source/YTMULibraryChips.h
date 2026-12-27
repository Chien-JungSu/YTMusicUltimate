#import <Foundation/Foundation.h>

// The chips above the songs of the library, such as Playlists and Downloads. The server describes them.
@interface YTMULibraryChips : NSObject
// Whether that is, or leads to, what the app downloaded itself
+ (BOOL)isDownloads:(NSData *)data;
// The description without the chip for the downloads and those below it. nil if it has none, or nothing else.
+ (NSData *)withoutDownloads:(NSData *)data;
@end
