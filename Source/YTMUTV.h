#import <UIKit/UIKit.h>

// The player in landscape with its lyrics, shown on a TV while the screen of the phone is mirrored to it. Needs
// iOS 27. Without a song or while singing karaoke, the TV shows the same as the phone.
@interface YTMUTV : NSObject
@property (class, nonatomic, readonly) BOOL isAvailable;
@property (class, nonatomic) BOOL isOn; // The option, on by default
@property (class, nonatomic, readonly) BOOL isShown;
@property (class, nonatomic) BOOL showsQueue; // While the queue of the offline player is open
+ (void)start;
@end
