#import <UIKit/UIKit.h>

// The current line of the lyrics above the title in the app's own player, with the option for the offline one
@interface YTMUOnlineLyrics : NSObject
@property (class, nonatomic, readonly) CGFloat height; // With the space below, 0 if it isn't shown
@end
