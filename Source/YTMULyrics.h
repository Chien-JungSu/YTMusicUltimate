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

// Lyrics are saved beside the song as "Artist - Title.lrc" and come from lrclib.net, which only gets
// the artist and title. All methods must be called on the main thread.
@interface YTMULyrics : NSObject
@property (nonatomic, copy, readonly) NSArray<YTMULyricsLine *> *lines;
@property (nonatomic, readonly) BOOL isSynced; // Otherwise the times mean nothing
@property (nonatomic, readonly) BOOL isJapanese;
// Chosen by the user, for this song or for all. See YTMUJapanese.
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSString *> *readings;
+ (BOOL)setReading:(NSString *)reading forWord:(NSString *)word ofSong:(YTMUOfflineSong *)song; // nil removes it, also for all songs
+ (BOOL)setReadingInAllSongs:(NSString *)reading forWord:(NSString *)word ofSong:(YTMUOfflineSong *)song;
- (NSInteger)lineIndexAtTime:(NSTimeInterval)time; // -1 before the first line

+ (BOOL)isSavedForSong:(YTMUOfflineSong *)song;
+ (instancetype)savedForSong:(YTMUOfflineSong *)song; // nil if there are none

// Finds and saves the best match
+ (void)fetchForSong:(YTMUOfflineSong *)song completion:(void (^)(YTMULyricsResult result))completion;

// For choosing them by hand. The results are nil without a connection.
+ (void)search:(NSString *)query completion:(void (^)(NSArray<NSDictionary *> *results))completion;
+ (NSString *)descriptionOfResult:(NSDictionary *)result;
+ (BOOL)saveResult:(NSDictionary *)result forSong:(YTMUOfflineSong *)song;

// One after another, songs that have lyrics are skipped
+ (void)downloadForSongs:(NSArray<YTMUOfflineSong *> *)songs completion:(void (^)(NSUInteger foundCount, BOOL failed))completion;
+ (void)downloadForName:(NSString *)name; // A song that was just saved
+ (void)stopDownloading;
@property (class, nonatomic, readonly) BOOL isDownloading; // Not for single names
@property (class, nonatomic, readonly) NSUInteger remainingCount;
@end
