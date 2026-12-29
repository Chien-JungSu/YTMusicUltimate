#import <UIKit/UIKit.h>

// What the picture and the video of shared lyrics have in common: the cover and title at the top, and the app's
// name at the bottom. Everything is drawn into the current context.
extern const CGFloat YTMULyricsDesignWidth;
extern const CGFloat YTMULyricsDesignPadding;
extern const CGFloat YTMULyricsDesignHeaderHeight; // With the line below it
extern const CGFloat YTMULyricsDesignFooterHeight;
// Around and between the lines of the lyrics
extern const CGFloat YTMULyricsDesignTopMargin;
extern const CGFloat YTMULyricsDesignBottomMargin;
extern const CGFloat YTMULyricsDesignLineSpacing;

@interface YTMULyricsDesign : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, strong) UIImage *cover;
@property (nonatomic, strong) UIColor *background;
@property (nonatomic) CGFloat trailingSpace; // Stays free next to the title
@property (nonatomic, readonly) UIColor *color; // Black or white, whatever can be read on the background
+ (UIColor *)colorOfCover:(UIImage *)cover; // Its average, dark enough for white text. May be nil.
- (void)drawHeader;
- (void)drawFooterAtY:(CGFloat)y;
- (void)drawFooterAtY:(CGFloat)y fontSize:(CGFloat)fontSize;
@end
