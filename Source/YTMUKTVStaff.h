#import <UIKit/UIKit.h>
#import "YTMUKTVScore.h"

// The notes of the song as bars, what was right of them, and the voice as a line. Like in Japanese karaoke bars,
// a few measures at once stay where they are, and a line moves over them. How high a note is stays the same in the whole
// song, and all of it moves up or down when notes don't fit. It is only empty while nobody sings. Draws into the current context, on any
// thread if nothing changes the score meanwhile.
@interface YTMUKTVStaff : NSObject
- (instancetype)initWithScore:(YTMUKTVScore *)score;
- (void)drawInRect:(CGRect)rect atTime:(NSTimeInterval)time scale:(CGFloat)scale;
- (void)drawAccuracyInRect:(CGRect)rect atTime:(NSTimeInterval)time hasCounts:(BOOL)hasCounts; // 16 high
- (void)drawTotalInRect:(CGRect)rect alpha:(CGFloat)alpha;
+ (NSAttributedString *)textOfTotal:(float)total size:(CGFloat)size alpha:(CGFloat)alpha; // "89.427"
+ (UIColor *)colorOfGrade:(YTMUKTVGrade)grade;
+ (NSString *)nameOfGrade:(YTMUKTVGrade)grade;
@end

// All of it, for the page while singing
@interface YTMUKTVStaffView : UIView
- (instancetype)initWithScore:(YTMUKTVScore *)score;
- (void)showTime:(NSTimeInterval)time; // Of the song, it is drawn a bit later
@end
