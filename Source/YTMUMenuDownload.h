#import <Foundation/Foundation.h>

// The "Download" row of the app's menus, whose description comes from the server
@interface YTMUMenuDownload : NSObject
// Without the advertisement for Premium. nil if it is another row or has none.
+ (NSData *)ownRow:(NSData *)description;

// What the row's command is about: a URL encoded Base64 string of a message. The song has a field of
// its own, playlists and albums are in another one. nil if it is for one of these.
+ (NSData *)messageOfParams:(NSString *)params;
+ (NSString *)videoIDOfParams:(NSString *)params;
@end
