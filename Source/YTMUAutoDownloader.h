#import <Foundation/Foundation.h>
#import "Headers/YTPlayerViewController.h"
#import "Headers/YTMWatchViewController.h"
#import "YTMUOfflineLibrary.h"

// Saves songs that get played, one at a time, without interrupting playback.
// All methods must be called on the main thread.
@interface YTMUAutoDownloader : NSObject
+ (instancetype)sharedInstance;

// YES if on mobile data while downloading over it is turned off.
@property (nonatomic, readonly) BOOL isBlockedByCellular;
// Asks to turn it on in that case. The completion isn't called if it stays off.
- (void)askForCellular:(void (^)(void))completion;

// Safe to call often: does nothing unless the song changed.
- (void)playerDidUpdate:(YTPlayerViewController *)playerVC;

// Saves the song that is about to be opened, even if auto-download is turned off.
// The completion is called once, unless the request is cancelled or replaced.
- (void)requestVideoID:(NSString *)videoID folder:(NSString *)folder completion:(void (^)(BOOL success))completion;
- (void)cancelRequest;

// Saves a song that was chosen without opening it, after the ones that are waiting. Tells how it ended by itself.
- (void)saveVideoID:(NSString *)videoID playerData:(YTIPlayerResponse *)playerData folder:(NSString *)folder;

// About the requested song, nil or 0 until it is known
@property (nonatomic, readonly) NSString *requestedTitle;
@property (nonatomic, readonly) NSString *requestedAuthor;
@property (nonatomic, readonly) NSString *requestedCoverURL;
@property (nonatomic, readonly) float requestProgress;
@property (nonatomic, readonly) BOOL isWaitingForNetwork;

// While silent, songs are opened muted and get paused once they can be downloaded.
@property (nonatomic) BOOL isSilent;
// For the app's media players, before they start and when they are told to (un)mute
- (void)playerWillPlay:(id)mediaPlayer;
- (BOOL)mutedStateForState:(BOOL)muted;
- (void)pauseApp;
- (void)resumeApp;

// What the app plays, or would go on with
@property (nonatomic, readonly) BOOL isAppPlaying;
@property (nonatomic, readonly) NSTimeInterval appTime;
- (void)seekAppToTime:(NSTimeInterval)time; // Not during ads
- (YTMUOfflineSong *)savedSongOfApp; // nil if it isn't saved

// The same, but after a launch and before anything was played, it is the song that the app would start with
@property (nonatomic, weak) YTMWatchViewController *watchController;
@property (nonatomic, readonly) NSString *openVideoID;
@property (nonatomic, readonly) NSTimeInterval openTime;
- (NSString *)manifestURLOfOpenVideo; // Of its audio, nil before it was played
- (YTMUOfflineSong *)savedSongForVideoID:(NSString *)videoID title:(NSString *)title artist:(NSString *)artist;
// Not called if the app is silent, plays an ad or doesn't know the song yet. The duration is 0 for live streams.
- (void)getOpenSong:(void (^)(NSString *title, NSString *artist, NSString *coverURL, NSTimeInterval time, NSTimeInterval duration))handler;
// Also not if it is paused
- (void)getPlayingSong:(void (^)(NSString *title, NSString *artist, NSString *coverURL, NSTimeInterval time, NSTimeInterval duration))handler;

- (BOOL)isVideoDownloaded:(NSString *)videoID;
- (void)settingsDidChange;

// Which video a saved song is from, nil if unknown
+ (void)rememberName:(NSString *)name ofVideoID:(NSString *)videoID;
+ (NSString *)videoIDForName:(NSString *)name;
@end
