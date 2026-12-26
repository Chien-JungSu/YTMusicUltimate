#import <Foundation/Foundation.h>

// In LiveActivity/Bridge.swift
@protocol YTMULiveActivityBridge
+ (void)startWithPlaylist:(NSString *)playlist staleStatus:(NSString *)staleStatus values:(NSDictionary *)values;
+ (void)updateWithValues:(NSDictionary *)values;
+ (void)finishWithValues:(NSDictionary *)values;
+ (void)endAll;
// See YTMULyricsActivity
+ (void)startLyricsWithStaleStatus:(NSString *)staleStatus values:(NSDictionary *)values;
+ (void)updateLyricsWithValues:(NSDictionary *)values;
+ (void)endLyrics;
@end

// From BackgroundTasks in iOS 26, the SDK is older
@protocol YTMUContinuedTask <NSProgressReporting>
@property (copy) void (^expirationHandler)(void);
- (void)updateTitle:(NSString *)title subtitle:(NSString *)subtitle;
- (void)setTaskCompletedWithSuccess:(BOOL)success;
@end

// Shows the progress of YTMUPlaylistDownloader on the lock screen and in the Dynamic Island. Does
// nothing if the app was built without LiveActivity/build.sh, or if they are turned off.
//
// iOS doesn't let an app update its own Live Activity in the background if it only runs there
// because it plays audio, which is how the download continues. Since iOS 26 the system can show the
// progress of a task itself, so that is used if possible. The own one remains for everything else.
@interface YTMULiveActivity : NSObject
+ (void)start; // Only possible in the foreground
+ (void)endWithResult:(NSString *)result; // nil removes it immediately

+ (Class<YTMULiveActivityBridge>)bridge; // nil without the library
// Asks iOS to show the progress of a task, only possible in the foreground. The handler is called on the main
// thread. Returns the identifier, or nil if it isn't possible.
+ (NSString *)submitTaskWithTitle:(NSString *)title subtitle:(NSString *)subtitle launchHandler:(void (^)(id<YTMUContinuedTask> task, NSString *identifier))launchHandler;
@end
