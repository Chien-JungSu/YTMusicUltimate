#import "YTMUOfflineLibrary.h"

extern NSString *const YTMULyricsDidSave; // The object is the name of the song

typedef NS_ENUM(NSInteger, YTMULyricsResult) {
    YTMULyricsFound,
    YTMULyricsNotFound,
    YTMULyricsFailed // No connection
};

@interface YTMULyricsLine : NSObject
@property (nonatomic) NSTimeInterval time;
@property (nonatomic, copy) NSString *text;
@end

// Lyrics are saved beside the song as "Artist - Title.lrc". They come from YouTube Music, or from
// lrclib.net if it has none or none with times. Both only get the artist and title, or the video. All methods must be called on the main thread.
@interface YTMULyrics : NSObject
@property (nonatomic, copy, readonly) NSArray<YTMULyricsLine *> *lines;
@property (nonatomic, readonly) BOOL isSynced; // Otherwise the times mean nothing
@property (nonatomic, readonly) BOOL isJapanese;
// Chosen by the user, for this song or for all. See YTMUJapanese.
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSString *> *readings;
+ (BOOL)setReading:(NSString *)reading forWord:(NSString *)word ofSong:(YTMUOfflineSong *)song; // nil removes it, also for all songs
+ (BOOL)setReadingInAllSongs:(NSString *)reading forWord:(NSString *)word ofSong:(YTMUOfflineSong *)song;
- (NSInteger)lineIndexAtTime:(NSTimeInterval)time; // -1 before the first line

+ (BOOL)shouldFetchForSong:(YTMUOfflineSong *)song; // There are none, or only romaji that the user didn't choose
+ (instancetype)savedForSong:(YTMUOfflineSong *)song; // nil if there are none

// Finds and saves the best match, but never Japanese lyrics that are written only in romaji
+ (void)fetchForSong:(YTMUOfflineSong *)song completion:(void (^)(YTMULyricsResult result))completion;

// The same for a song that isn't saved. Its lyrics are only kept until iOS needs the space. Only the last
// request matters, the completion of others may not be called.
+ (instancetype)cachedForVideoID:(NSString *)videoID; // nil if there are none
+ (void)fetchForVideoID:(NSString *)videoID artist:(NSString *)artist title:(NSString *)title duration:(NSTimeInterval)duration completion:(void (^)(YTMULyricsResult result))completion;

// For choosing them by hand. Also searches with other titles of the song if there are none. The results are nil without a connection.
+ (void)search:(NSString *)query forSong:(YTMUOfflineSong *)song completion:(void (^)(NSArray<NSDictionary *> *results))completion;
+ (NSString *)descriptionOfResult:(NSDictionary *)result;
+ (BOOL)saveResult:(NSDictionary *)result forSong:(YTMUOfflineSong *)song;

// One after another, only those that shouldFetchForSong:
+ (void)downloadForSongs:(NSArray<YTMUOfflineSong *> *)songs completion:(void (^)(NSUInteger foundCount, BOOL failed))completion;
+ (void)downloadForName:(NSString *)name; // A song that was just saved
+ (void)stopDownloading;
@property (class, nonatomic, readonly) BOOL isDownloading; // Not for single names
@property (class, nonatomic, readonly) NSUInteger remainingCount;
@end
