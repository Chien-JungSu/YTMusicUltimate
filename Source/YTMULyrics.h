#import "YTMUOfflineLibrary.h"
#import "YTMUJapanese.h"

extern NSString *const YTMULyricsDidSave; // The object is the name of the song, or the ID of the video if it isn't saved
extern NSString *const YTMULyricsDidMove; // The object are the lyrics whose offset changed, others of the same song have to be reloaded

typedef NS_ENUM(NSInteger, YTMULyricsResult) {
    YTMULyricsFound,
    YTMULyricsNotFound,
    YTMULyricsFailed // No connection
};

@interface YTMULyricsLine : NSObject
@property (nonatomic) NSTimeInterval time; // With the offset
@property (nonatomic) NSTimeInterval savedTime; // Without it
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSArray<NSArray *> *readings; // That the user only chose here, see YTMUJapanese
@end

// What lyrics are for, a saved song or one that the app plays
@interface YTMULyricsSource : NSObject
+ (instancetype)sourceForSong:(YTMUOfflineSong *)song;
+ (instancetype)sourceForVideoID:(NSString *)videoID artist:(NSString *)artist title:(NSString *)title duration:(NSTimeInterval)duration;
@property (nonatomic, copy, readonly) NSString *artist;
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, readonly) NSURL *coverURL; // Of a saved song
@end

// Lyrics are saved beside the song as "Artist - Title.lrc". They come from YouTube Music, or from
// lrclib.net if it has none or none with times. Both only get the artist and title, or the video. All methods must be called on the main thread.
@interface YTMULyrics : NSObject
@property (nonatomic, copy, readonly) NSArray<YTMULyricsLine *> *lines;
@property (nonatomic, readonly) BOOL isSynced; // Otherwise the times mean nothing
@property (nonatomic) NSTimeInterval offset; // Added to all times by the user, saved with the lyrics
@property (nonatomic, readonly) BOOL isJapanese;
- (NSArray<YTMUJapaneseWord *> *)wordsOfLine:(NSInteger)line;
- (NSString *)romajiOfLine:(NSInteger)line; // nil if it looks the same
// Reading all lines takes long enough to stop the screen for a moment, this does it in the background if the options
// for Japanese need it. The completion is called at once if there is nothing to do.
- (void)prepare:(void (^)(void))completion;
// Readings chosen by the user
- (BOOL)setReading:(NSString *)reading forWord:(NSString *)word at:(NSUInteger)location ofLine:(NSInteger)line; // Only there, nil removes it
- (BOOL)setReading:(NSString *)reading forWord:(NSString *)word; // nil removes it, also for all songs
- (BOOL)setReadingInAllSongs:(NSString *)reading forWord:(NSString *)word;
- (instancetype)reloaded; // With the current readings
- (NSInteger)lineIndexAtTime:(NSTimeInterval)time; // -1 before the first line

+ (BOOL)shouldFetchForSong:(YTMUOfflineSong *)song; // There are none, or only romaji that the user didn't choose
+ (instancetype)savedForSong:(YTMUOfflineSong *)song; // nil if there are none

// Finds and saves the best match, but never Japanese lyrics that are written only in romaji
+ (void)fetchForSong:(YTMUOfflineSong *)song completion:(void (^)(YTMULyricsResult result))completion;

// The same for a song that isn't saved. Its lyrics are only kept until iOS needs the space, unless the user wrote
// them. Only the last request matters, the completion of others may not be called.
+ (instancetype)cachedForVideoID:(NSString *)videoID; // nil if there are none
+ (void)fetchForAppSource:(YTMULyricsSource *)source completion:(void (^)(YTMULyricsResult result))completion;

// For choosing them by hand. Also searches with other titles of the song if there are none. The results are nil without a connection.
+ (void)search:(NSString *)query forSource:(YTMULyricsSource *)source completion:(void (^)(NSArray<NSDictionary *> *results))completion;
+ (NSString *)descriptionOfResult:(NSDictionary *)result;
+ (BOOL)saveResult:(NSDictionary *)result forSource:(YTMULyricsSource *)source;

// By the user, see YTMULyricsDraft. The readings that were chosen for this song stay.
- (instancetype)initWithText:(NSString *)text; // Isn't saved
+ (BOOL)saveWrittenText:(NSString *)text forSource:(YTMULyricsSource *)source;

// One after another, only those that shouldFetchForSong:
+ (void)downloadForSongs:(NSArray<YTMUOfflineSong *> *)songs completion:(void (^)(NSUInteger foundCount, BOOL failed))completion;
+ (void)downloadForName:(NSString *)name; // A song that was just saved
+ (void)stopDownloading;
@property (class, nonatomic, readonly) BOOL isDownloading; // Not for single names
@property (class, nonatomic, readonly) NSUInteger remainingCount;
@end
