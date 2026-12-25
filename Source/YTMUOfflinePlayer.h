#import <UIKit/UIKit.h>

// A saved file named "Artist - Title.m4a"
@interface YTMUOfflineSong : NSObject
@property (nonatomic, copy) NSString *fileName;
@property (nonatomic, copy) NSDate *date;
@property (nonatomic, readonly) NSString *title;
@property (nonatomic, readonly) NSString *artist; // Empty if unknown
@property (nonatomic, readonly) NSURL *audioURL;
@property (nonatomic, readonly) NSURL *coverURL;
- (UIImage *)loadCover;
@end

typedef NS_ENUM(NSInteger, YTMUOfflineSort) {
    YTMUOfflineSortNewest,
    YTMUOfflineSortOldest,
    YTMUOfflineSortTitle,
    YTMUOfflineSortArtist
};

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

// Called by the app's own player, which takes over again
+ (void)appWillPlay;

+ (NSArray<YTMUOfflineSong *> *)savedSongs; // Sorted
@property (nonatomic) YTMUOfflineSort sort;

@property (nonatomic, readonly) BOOL isActive; // Playing or paused, but not replaced by the app's player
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
- (void)playPrevious;
- (void)seekToTime:(NSTimeInterval)time;
- (void)deactivate;

- (void)didRenameFile:(NSString *)fileName to:(NSString *)newFileName;
- (void)didRemoveFile:(NSString *)fileName; // nil for all
@end
