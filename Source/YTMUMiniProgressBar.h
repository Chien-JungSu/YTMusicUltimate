#import <UIKit/UIKit.h>

// How much of the song was played, in both mini players: with Liquid Glass, the glass itself is brighter up to
// there and darker after it. Otherwise it is a line at the bottom. Belongs behind everything else.
@interface YTMUMiniProgressBar : UIView
- (void)setTime:(NSTimeInterval)time ofDuration:(NSTimeInterval)duration;
- (void)placeInBounds:(CGRect)bounds; // Of the mini player
@end
