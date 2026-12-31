#import <Foundation/Foundation.h>

// Reads the songs of a playlist link, then opens them in the app one after another
// so that YTMUAutoDownloader can save them. All methods must be called on the main thread.
@interface YTMUPlaylistDownloader : NSObject
+ (instancetype)sharedInstance;
@property (nonatomic, readonly) BOOL isRunning;
@property (nonatomic, readonly) NSUInteger finishedCount;
@property (nonatomic, readonly) NSUInteger totalCount;
@property (nonatomic, copy, readonly) NSString *playlistTitle; // nil if unknown
@property (nonatomic, readonly) BOOL isWaitingForForeground; // It didn't work in the background
@property (nonatomic, readonly) NSString *statusText; // Of the current song
// Last playlist page that was opened in the app
@property (nonatomic, copy) NSString *lastBrowseID;
- (void)startWithLink:(NSString *)link;
- (void)startWithVideoID:(NSString *)videoID folder:(NSString *)folder; // Only one song, without asking
// Starts with a playlist (VL...) or album (MPRE...) page, or offers to stop the running download.
- (void)toggleWithBrowseID:(NSString *)browseID;
- (void)stop;
@end
