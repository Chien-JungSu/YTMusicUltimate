#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>

// Lowers the vocals of the song that the offline player plays. Off after each launch, and nothing is
// calculated while it is off. All methods must be called on the main thread.
@interface YTMUVocals : NSObject
@property (class, nonatomic, readonly) BOOL isAvailable; // Since iOS 16
@property (class, nonatomic) float level; // 1 is the original, 0 has no vocals
@property (class, nonatomic, readonly) BOOL isOn;
@property (class, nonatomic, readonly) NSString *status; // What it uses, or why it doesn't work. nil before anything was played.

+ (void)setItem:(AVPlayerItem *)item; // The one that is played now
+ (void)didProgress; // Regularly while it plays
+ (void)update; // Once the level isn't being changed anymore
@end

// A slider for the level
@interface YTMUVocalsView : UIView
@property (nonatomic, copy) void (^didChange)(void);
- (void)refresh;
@end
