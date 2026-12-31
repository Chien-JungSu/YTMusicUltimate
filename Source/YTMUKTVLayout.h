#import <UIKit/UIKit.h>
#import "YTMUKTVScore.h"
#import "YTMUKTVSong.h"

// A line that changes its color from left to right while it is sung. It is drawn once on the main thread, and
// can then be used on any.
@interface YTMUKTVPicture : NSObject
// The largest size up to the given one that fits into the height
+ (instancetype)pictureOfLine:(YTMUKTVLine *)line fontSize:(CGFloat)fontSize width:(CGFloat)width maxHeight:(CGFloat)maxHeight scale:(CGFloat)scale;
@property (nonatomic, readonly) CGSize size; // As wide as its text
- (void)drawAtPoint:(CGPoint)point scale:(CGFloat)scale alpha:(CGFloat)alpha progress:(CGFloat)progress hasShadow:(BOOL)hasShadow; // Into the current context
@end

@interface YTMUKTVLineView : UIView
@property (nonatomic, strong) YTMUKTVPicture *picture;
@property (nonatomic) CGFloat progress;
@property (nonatomic) BOOL isCentered;
@end

typedef NS_ENUM(NSInteger, YTMUKTVStyle) {
    YTMUKTVStyleClassic, // Two lines below the cover, like in a karaoke bar
    YTMUKTVStyleLarge // Many lines that move up, and the voice
};

// Draws the video at any time of the song. Everything but drawAtTime: is for the main thread.
@interface YTMUKTVLayout : NSObject
// With the bars of the notes or the score at the end, if there is one
- (instancetype)initWithSong:(YTMUKTVSong *)song style:(YTMUKTVStyle)style isWide:(BOOL)isWide score:(YTMUKTVScore *)score hasStaff:(BOOL)hasStaff hasTotal:(BOOL)hasTotal;
@property (nonatomic, readonly) CGSize size; // In points
@property (nonatomic, readonly) CGFloat scale;
@property (nonatomic, readonly) NSUInteger peakCount; // Of the voice, 0 if it isn't shown
@property (nonatomic, strong) NSData *peaks;
@property (nonatomic, strong, readonly) UIImage *background; // Without what changes. With the cover and singer from when it is first used.
- (void)prepareLines; // Before another thread draws
- (void)drawAtTime:(NSTimeInterval)time; // Over the background, into the current context
@end
