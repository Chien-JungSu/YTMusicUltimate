#import <Foundation/Foundation.h>

// The row of buttons below the title in the app's player. The server describes them.
@interface YTMUPlayerButtons : NSObject
// The description with the buttons always in the same order, all of the same size and without texts, so that they fit
// without scrolling and each one stays at its place. There are none for comments, the chat of a premiere
// and the mix of the song, but always one for the lyrics, which opens their page. nil if nothing has to be changed.
+ (NSData *)changedDescription:(NSData *)data;
@end
