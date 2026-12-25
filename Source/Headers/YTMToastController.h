#import "GOOHUDMessageAction.h"

@interface YTMToastController : NSObject
- (void)showMessage:(NSString *)message;
- (void)showMessage:(NSString *)message action:(id)action infoType:(NSInteger)infoType duration:(CGFloat)duration; // present in YT Music 9.51
- (void)showMessage:(NSString *)message HUDMessageAction:(GOOHUDMessageAction *)action infoType:(int)infoType duration:(CGFloat)duration; // absent in YT Music 9.51
@end
