#import <Foundation/Foundation.h>

extern NSNotificationName const YTMUAudioRouteDidChange; // Another device, on any thread

// Where the sound of the phone goes. Can be used on any thread, and doesn't wait for iOS.
@interface YTMUAudioRoute : NSObject
@property (class, nonatomic, readonly) BOOL isAirPlay;
@property (class, nonatomic, readonly) double lead; // Seconds of audio that iOS needs earlier than for the speaker of the phone
// Of a wireless speaker or a TV, nil if the sound comes out of the phone itself or of something with a wire
@property (class, nonatomic, readonly) NSString *deviceID;
@property (class, nonatomic, readonly) NSString *deviceName;
@end
