#import <UIKit/UIKit.h>

static const CGFloat kMiniPlayerHeight = 64;
static const CGFloat kGlassMiniPlayerHeight = 58; // With Liquid Glass it floats above the bars
static const CGFloat kGlassContentCenterY = 27; // A bit higher than the middle, as the progress is below
static const CGFloat kGlassCoverSize = 40;
static const CGFloat kGlassCoverRadius = 12;
static const CGFloat kGlassCoverInset = 14; // From the rounded edge
static const CGFloat kGlassTitleSpacing = 16; // Same as in the app's mini player
static const CGFloat kGlassMargin = 14; // Without the floating tab bar
static const CGFloat kGlassSpacing = 8;

// The mini player of the saved songs, on all tabs. Only one is shown: this one while the offline player
// is active, the app's otherwise. All methods must be called on the main thread.
@interface YTMUOfflineBar : NSObject
@property (class, nonatomic, readonly) UIView *view;
@property (class, nonatomic, readonly) CGFloat margin;
@property (class, nonatomic) BOOL isCovered; // Something else is shown in its place
+ (void)update;

// When there is no network anymore, and when it is back
+ (void)takeOverFromApp;
+ (void)returnToApp;
@end
