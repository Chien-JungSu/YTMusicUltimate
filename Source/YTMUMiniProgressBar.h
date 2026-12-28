#import <UIKit/UIKit.h>

// How much of the song was played, at the bottom of both mini players
@interface YTMUMiniProgressBar : UIView
- (void)setTime:(NSTimeInterval)time ofDuration:(NSTimeInterval)duration;
- (void)placeInBounds:(CGRect)bounds; // Of the mini player
@end
