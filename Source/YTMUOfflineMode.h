#import <Foundation/Foundation.h>

// Sent on the main thread when isOn or isConnected changed
extern NSNotificationName const YTMUOfflineModeDidChange;

// Turned on by the user in the downloads. Nothing uses the network then, neither the app nor this tweak.
@interface YTMUOfflineMode : NSObject
@property (class, nonatomic) BOOL isOn;
@property (class, nonatomic, readonly) BOOL isConnected; // Whether iOS has a connection
@property (class, nonatomic, readonly) BOOL isAvailable; // Not without the downloads tab
@property (class, nonatomic, readonly) BOOL isOffline; // Without a connection, or while it is turned on
// Without a connection, or while it is turned on, only the downloads can be opened
+ (BOOL)isTabDisabled:(NSString *)pivotIdentifier;

+ (void)start;
// The app's own idea of the network and its sessions, see OfflineMode.x
+ (void)addReachabilityController:(id)controller;
+ (void)addSession:(NSURLSession *)session;
@end
