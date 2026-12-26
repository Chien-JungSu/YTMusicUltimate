#import <UIKit/UIKit.h>
#import "YTMUOfflineLibrary.h"

typedef NS_ENUM(NSInteger, YTMUOfflineRepeat) {
    YTMUOfflineRepeatOff,
    YTMUOfflineRepeatAll,
    YTMUOfflineRepeatOne
};

// Another song, playing or paused, or a changed queue
extern NSString *const YTMUOfflinePlayerDidChange;
extern NSString *const YTMUOfflinePlayerDidProgress;

// Plays saved songs one after another. All methods must be called on the main thread.
@interface YTMUOfflinePlayer : NSObject
+ (instancetype)sharedInstance;

// Called by the app's own player, which takes over again. Not if it is muted, like a preview, or if it
// tries again without a connection.
+ (BOOL)appShouldPlay:(BOOL)isMuted;

// Shows the last song of the last launch, if it was the last one that was played or there is no connection
- (void)restore;
// The app has no connection anymore. YES if its song is saved and goes on, the last saved song is shown
// otherwise. That one goes away again with returnToApp, unless it was played.
- (BOOL)takeOverFromApp;
- (void)returnToApp;

@property (nonatomic, readonly) BOOL isActive; // Playing or paused, but not replaced by the app's player. Also with a restored song.
@property (nonatomic, readonly) BOOL isPlaying;
@property (nonatomic, readonly) YTMUOfflineSong *currentSong;
@property (nonatomic, readonly) NSArray<YTMUOfflineSong *> *queue;
@property (nonatomic, readonly) NSTimeInterval currentTime;
@property (nonatomic, readonly) NSTimeInterval duration; // 0 if unknown
@property (nonatomic) BOOL isShuffled;
@property (nonatomic) YTMUOfflineRepeat repeatMode;

- (void)playSongs:(NSArray<YTMUOfflineSong *> *)songs startingAt:(NSUInteger)index;
- (void)playQueueIndex:(NSUInteger)index;
- (void)moveSongFromIndex:(NSUInteger)from toIndex:(NSUInteger)to;
- (void)play;
- (void)pause;
- (void)togglePlaying;
- (void)playNext;
- (void)playPrevious; // Or the start of the song, like the button of other players
- (void)playPreviousSong; // For swipes, which look like they change the song
- (YTMUOfflineSong *)nextSong; // What playNext plays
- (YTMUOfflineSong *)previousSong; // nil for the first one
- (void)seekToTime:(NSTimeInterval)time;
- (void)deactivate;

- (void)didMovePaths:(NSDictionary<NSString *, NSString *> *)paths; // Old to new
- (void)didRemovePaths:(NSSet<NSString *> *)paths;
@end
