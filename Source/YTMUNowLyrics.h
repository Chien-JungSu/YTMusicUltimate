#import <Foundation/Foundation.h>

@class YTMULyrics, YTMULyricsSource, YTMULyricsLineView;

typedef NS_ENUM(NSInteger, YTMULyricsOption) {
    YTMULyricsInPlayer, // Of both players, between the cover and the title
    YTMULyricsInPictureInPicture
};

extern NSNotificationName const YTMUNowLyricsDidChange; // Another line, song or option

// The line that is sung right now, of the offline player or else of the app's own one, for everything except the page with all lyrics. The
// options are off by default, nothing is loaded without them. All methods must be called on the main thread.
@interface YTMUNowLyrics : NSObject
+ (void)start;
+ (void)updateForApp; // Regularly while the app's player shows the line or all lyrics
@property (class, nonatomic, readonly) YTMULyrics *lyricsOfApp; // All of them, also without times. nil until they are found.
@property (class, nonatomic, readonly) NSString *statusOfApp; // Why there are none
@property (class, nonatomic, readonly) YTMULyricsSource *sourceOfApp; // nil until the song is known
+ (void)retryForApp; // If there was no connection
+ (BOOL)isOn:(YTMULyricsOption)option;
+ (void)setOption:(YTMULyricsOption)option isOn:(BOOL)isOn;

@property (class, nonatomic, readonly) BOOL isAvailable; // The song has lyrics with times
@property (class, nonatomic, readonly) NSString *line; // ♪ where nothing is sung
// Like the options on the page with the lyrics, only for Japanese ones
@property (class, nonatomic, readonly) BOOL showsFurigana;
@property (class, nonatomic, readonly) BOOL showsRomaji;
@property (class, nonatomic, readonly) NSString *romaji; // Of the current line, nil if there is none
+ (void)setUpLineView:(YTMULyricsLineView *)view; // With the current line

// For YTMUTV, which shows all lines. The phone may show them later, see YTMUDelay.
+ (void)setIsNeededForTV:(BOOL)isNeeded; // Then they are also loaded if the options are off
@property (class, nonatomic, readonly) YTMULyrics *syncedLyrics; // nil if there are none
@property (class, nonatomic, readonly) NSInteger lineOnTV; // -1 before the first one
+ (BOOL)isPauseAtLine:(NSInteger)line;
+ (void)setUpLineView:(YTMULyricsLineView *)view line:(NSInteger)line;
@end
