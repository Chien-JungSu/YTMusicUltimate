#import <UIKit/UIKit.h>

// Full screen page with the progress of YTMUPlaylistDownloader. It has its own window, because
// the app changes its own pages whenever a song is opened.
@interface YTMUPlaylistProgressPage : UIViewController
+ (void)show;
// Replaces the progress with a result and a button to close the page
+ (void)showResult:(NSString *)result;
+ (void)close;
@end
