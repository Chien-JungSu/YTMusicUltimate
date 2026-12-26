#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, YTMULyricsOption) {
    YTMULyricsInPlayer, // Below the cover
    YTMULyricsInPictureInPicture,
    YTMULyricsInLiveActivity
};

extern NSNotificationName const YTMUNowLyricsDidChange; // Another line, song or option

// The line of the saved song that is sung right now, for everything except the page with all lyrics. The
// options are off by default, nothing is loaded without them. All methods must be called on the main thread.
@interface YTMUNowLyrics : NSObject
+ (void)start;
+ (BOOL)isOn:(YTMULyricsOption)option;
+ (void)setOption:(YTMULyricsOption)option isOn:(BOOL)isOn;

@property (class, nonatomic, readonly) BOOL isAvailable; // The song has lyrics with times
@property (class, nonatomic, readonly) NSString *line; // ♪ where nothing is sung
@property (class, nonatomic, readonly) NSString *nextLine; // Empty for the last one
@property (class, nonatomic, readonly) NSTimeInterval timeUntilNextLine; // 0 if unknown
@end
