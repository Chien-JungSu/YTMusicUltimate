#import <Foundation/Foundation.h>

// Sent on the main thread when the status changed
extern NSNotificationName const YTMUDiscordDidChange;

// Shows the song that is playing, online or downloaded, as the activity of a Discord account. Off by default,
// and only in builds with the Discord Social SDK. Discord is only connected while something plays, and
// never in offline mode. All methods must be called on the main thread.
@interface YTMUDiscord : NSObject
@property (class, nonatomic, readonly) BOOL isAvailable;
@property (class, nonatomic) BOOL isOn; // Logs in first if needed
@property (class, nonatomic, readonly) BOOL isLoggedIn;
@property (class, nonatomic, readonly) NSString *status; // For the settings, with the last error
+ (void)logIn; // Also turns it on
+ (void)logOut;
@end
