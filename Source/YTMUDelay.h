#import <Foundation/Foundation.h>

extern NSNotificationName const YTMUDelayDidChange; // Or another device

typedef NS_ENUM(NSInteger, YTMUDelayResult) {
    YTMUDelayMeasured,
    YTMUDelayNotHeard,
    YTMUDelayFailed, // The sound doesn't go to the device while the microphone is used, or something else plays
    YTMUDelayNoMicrophone
};

// TVs and wireless speakers may play the sound later than iOS knows. The lyrics on the phone wait for it, which is
// saved for each device. All methods must be called on the main thread.
@interface YTMUDelay : NSObject
@property (class, nonatomic, readonly) NSString *deviceName; // nil if the sound comes out of the phone itself, or of wired headphones
@property (class, nonatomic) NSTimeInterval delay; // Of that device, 0 without one

// Plays tones on the device and records them with the microphone of the phone. Pauses the song meanwhile.
+ (void)measureWithProgress:(void (^)(float progress))progress completion:(void (^)(YTMUDelayResult result, NSTimeInterval delay))completion;
+ (void)cancel; // The completion isn't called then
@end
