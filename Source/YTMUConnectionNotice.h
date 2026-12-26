#import <Foundation/Foundation.h>

// Says at the top of the screen for a moment that the connection is lost or back, instead of the app's bar
// at the bottom
@interface YTMUConnectionNotice : NSObject
@property (class, nonatomic, readonly) BOOL isEnabled;
+ (void)start;
@end
