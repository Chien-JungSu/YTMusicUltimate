#import <UIKit/UIKit.h>

// The three moving bars that the app shows on the cover of the song that is playing
@interface YTMUPlayingIndicator : UIView
// Shows it on a cover, or removes it
+ (void)showOnView:(UIView *)view isVisible:(BOOL)isVisible isPlaying:(BOOL)isPlaying;
@end
