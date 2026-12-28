#import <UIKit/UIKit.h>
#import "YTMUKTVEngine.h"
#import "YTMUKTVSong.h"

// The pages of KTV mode follow each other. They have their own buttons instead of a navigation bar.
@interface YTMUKTVPage : UIViewController
- (instancetype)initWithSong:(YTMUKTVSong *)song engine:(YTMUKTVEngine *)engine;
@property (nonatomic, strong, readonly) YTMUKTVSong *song;
@property (nonatomic, strong, readonly) YTMUKTVEngine *engine;
@property (nonatomic, strong, readonly) UILabel *titleLabel;
@property (nonatomic, strong, readonly) UILayoutGuide *content; // Below the title
- (void)addTitle:(NSString *)title icon:(NSString *)icon; // First, the button calls goBack
- (void)goBack;
- (void)tick; // While it is visible
- (void)showAlert:(NSString *)title text:(NSString *)text hasSettings:(BOOL)hasSettings;
@end

// Choosing the part, the time of the lyrics, the tempo of the metronome, and how the video looks
@interface YTMUKTVPreparePage : YTMUKTVPage
@end

@interface YTMUKTVSingPage : YTMUKTVPage
@end

@interface YTMUKTVMixPage : YTMUKTVPage
@end

// Of the video, remembered
@interface YTMUKTVLook : NSObject
@property (class, nonatomic) NSInteger style; // YTMUKTVStyle
@property (class, nonatomic) BOOL isWide;
@end
