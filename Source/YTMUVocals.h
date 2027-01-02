#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>

// Lowers the vocals of the songs, see OnlineVocals.x for those that aren't downloaded. Off after each launch,
// and nothing is calculated while it is off. All methods must be called on the main thread.
@interface YTMUVocals : NSObject
@property (class, nonatomic, readonly) BOOL isAvailable; // Since iOS 16.2
@property (class, nonatomic) float level; // 1 is the original, 0 has no vocals
@property (class, nonatomic, readonly) BOOL isOn;
@property (class, nonatomic, readonly) NSString *failure; // Why it doesn't work, or nil

// Of the offline player, before it is played. Afterwards, the level can be changed without a gap.
+ (void)setItem:(AVPlayerItem *)item;
@end

// A slider for the level
@interface YTMUVocalsView : UIView
@property (nonatomic) BOOL isCasting; // The song is played by a TV, which only knows the original
@property (nonatomic, copy) void (^didChange)(void);
@property (nonatomic, copy) void (^didTapOutside)(void); // Not on buttons
- (void)refresh;
@end
