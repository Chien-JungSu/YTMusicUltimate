#import <Foundation/Foundation.h>
#import "YTMUKTVSong.h"

// What the user hears with decides how the voice is recorded
typedef NS_ENUM(NSInteger, YTMUKTVRoute) {
    YTMUKTVRouteSpeaker, // The song is recorded too, so it has to be taken out again. That makes the voice sound worse.
    YTMUKTVRouteWired, // Hardly any delay, the user can hear themselves
    YTMUKTVRouteWireless // With the microphone of the iPhone, that of the headphones would make all of it sound like a call
};

// Plays the song of KTV mode, records the voice, and puts both together. The times are always those of the
// song that can be heard at the moment. All methods must be called on the main thread.
@interface YTMUKTVEngine : NSObject
- (instancetype)initWithSong:(YTMUKTVSong *)song;
@property (class, nonatomic, readonly) YTMUKTVRoute route;
@property (nonatomic, copy) void (^didStop)(void); // Not by pause, such as by a phone call or other headphones

@property (nonatomic, readonly) BOOL isPlaying;
@property (nonatomic, readonly) NSTimeInterval time; // Stays where it is after pause
- (void)pause;

// Only the song, as it is. The clicks are those of the song, or nil.
- (BOOL)playSongFrom:(NSTimeInterval)time clicks:(NSData *)clicks;
// In the key of the song, which can be changed meanwhile. The time is a bit ahead of what is heard.
- (BOOL)playSongInKeyFrom:(NSTimeInterval)time;
- (void)keyDidChange;

// Plays from the time, and replaces everything that was recorded after recordingStart. The part without vocals must be there.
- (BOOL)recordFrom:(NSTimeInterval)time recordingStart:(NSTimeInterval)recordingStart clicks:(NSData *)clicks;
@property (class, nonatomic) BOOL isCloseToPhone; // With the speaker. Then iOS removes the song, else YTMUKTVEcho does.
@property (nonatomic) NSTimeInterval voiceEnd; // Only silence is recorded after it. INFINITY, or set before recordFrom.
@property (nonatomic, readonly) BOOL isRecording;
@property (nonatomic) float vocalsLevel; // Of the song, only heard while recording
@property (nonatomic) BOOL isMonitoring; // The user hears their voice, only with YTMUKTVRouteWired
@property (nonatomic, readonly) float inputLevel; // The loudest since the last time this was asked for, up to 1
@property (nonatomic, readonly) NSTimeInterval recordedEnd; // The start of the part if there is nothing
- (void)removeRecording;
@property (nonatomic, readonly) NSData *voice; // 16 bit, one channel, from the start of the part
- (NSData *)peaksOfVoice:(NSUInteger)count; // floats up to 1, for a picture of it

// The voice with the part without vocals. These can be changed meanwhile, 1 is how loud the original voice was.
- (void)prepareMix; // After recording
- (BOOL)playMixFrom:(NSTimeInterval)time;
@property (nonatomic) float voiceLevel;
@property (nonatomic) float musicLevel;
@property (nonatomic) float reverb; // Up to 1
@property (nonatomic) NSTimeInterval voiceDelay; // Negative if it should be earlier
- (NSTimeInterval)findVoiceDelay; // By comparing it with the original, NAN if that doesn't work

// The same as a file, calls the completion on the main thread
- (void)writeMixToURL:(NSURL *)url completion:(void (^)(BOOL success))completion;
@end
