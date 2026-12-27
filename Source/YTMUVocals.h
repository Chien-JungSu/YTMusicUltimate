#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>

// Lowers the vocals of the song that the offline player plays. Off after each launch, and nothing is
// calculated while it is off. All methods must be called on the main thread.
@interface YTMUVocals : NSObject
@property (class, nonatomic, readonly) BOOL isAvailable; // Since iOS 16.2
@property (class, nonatomic) float level; // 1 is the original, 0 has no vocals
@property (class, nonatomic, readonly) BOOL isOn;
@property (class, nonatomic, readonly) NSString *failure; // Why it doesn't work, or nil

// Before it is played. Afterwards, the level can be changed without a gap.
+ (void)setItem:(AVPlayerItem *)item;
@end

// A slider for the level
@interface YTMUVocalsView : UIView
@property (nonatomic, copy) void (^didChange)(void);
- (void)refresh;
@end
