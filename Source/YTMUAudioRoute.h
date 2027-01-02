#import <Foundation/Foundation.h>

// Where the sound of the phone goes. Can be used on any thread, and doesn't wait for iOS.
@interface YTMUAudioRoute : NSObject
@property (class, nonatomic, readonly) BOOL isAirPlay;
@property (class, nonatomic, readonly) double lead; // Seconds of audio that iOS needs earlier than for the speaker of the phone
@end
