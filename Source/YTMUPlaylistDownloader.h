#import <Foundation/Foundation.h>

// Reads the songs of a playlist link, then opens them in the app one after another
// so that YTMUAutoDownloader can save them. All methods must be called on the main thread.
@interface YTMUPlaylistDownloader : NSObject
+ (instancetype)sharedInstance;
@property (nonatomic, readonly) BOOL isRunning;
@property (nonatomic, readonly) NSUInteger finishedCount;
@property (nonatomic, readonly) NSUInteger totalCount;
- (void)startWithLink:(NSString *)link;
- (void)stop;
@end
