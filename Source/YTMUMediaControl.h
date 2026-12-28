#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>

// Lets the tweak play audio of its own next to the app's player. While something is taken, what the
// app does to it is only remembered, and applied once it is returned. Call on the main thread.
@interface YTMUMediaControl : NSObject
// Can be called again to reactivate the session, for example after a phone call
+ (void)takeSessionWithOptions:(AVAudioSessionCategoryOptions)options;
+ (void)takeSessionForRecordingWithOptions:(AVAudioSessionCategoryOptions)options; // Also with what is played
+ (void)returnSession;
@property (class, nonatomic, readonly) BOOL isSessionTaken;

// Lock screen, Control Center and headphone buttons. The handlers have the names of the
// MPRemoteCommandCenter properties as keys, all other commands are turned off.
+ (void)takeRemoteCommands:(NSDictionary<NSString *, void (^)(MPRemoteCommandEvent *event)> *)handlers;
+ (void)setNowPlayingInfo:(NSDictionary<NSString *, id> *)info;
+ (void)returnRemoteCommands;
@end
