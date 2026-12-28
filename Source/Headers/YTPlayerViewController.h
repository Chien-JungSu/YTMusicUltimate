#import <UIKit/UIKit.h>
#import "YTPlayerResponse.h"

@interface YTPlayerViewController : UIViewController
@property (nonatomic, assign, readonly) YTPlayerResponse *playerResponse; // absent in YT Music 9.23
@property (nonatomic, assign, readonly) YTPlayerResponse *contentPlayerResponse; // present in YT Music 9.23
@property (readonly, nonatomic) NSString *contentVideoID;
@property (nonatomic, assign, readonly) CGFloat currentVideoTotalMediaTime;
@property (nonatomic, strong) NSMutableDictionary *sponsorBlockValues;

- (void)seekToTime:(CGFloat)time;
- (void)play;
- (void)pause;
- (NSInteger)playerState;
- (NSString *)currentVideoID;
- (CGFloat)currentVideoMediaTime;
- (void)skipSegment;
@end

// -[YTPlayerViewController playerResponse] is gone in YT Music 9.23; -contentPlayerResponse replaces it.
// Calling the old selector raises "unrecognized selector" and aborts the app, so probe first.
static inline YTPlayerResponse *YTMUPlayerResponse(YTPlayerViewController *playerVC) {
    if ([playerVC respondsToSelector:@selector(contentPlayerResponse)]) return playerVC.contentPlayerResponse;
    if ([playerVC respondsToSelector:@selector(playerResponse)]) return playerVC.playerResponse;
    return nil;
}
