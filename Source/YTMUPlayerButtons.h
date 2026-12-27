#import <Foundation/Foundation.h>

// The row of buttons below the title in the app's player. The server describes them.
@interface YTMUPlayerButtons : NSObject
// The description without the buttons for comments and the mix of the song. The one for the lyrics always opens
// their page. nil if nothing has to be changed.
+ (NSData *)changedDescription:(NSData *)data;
@end
