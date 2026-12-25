#import <UIKit/UIKit.h>
#import "YTMUOfflineLibrary.h"

// The lyrics of a saved song, which follow the player if they are synced
@interface YTMULyricsView : UIView
@property (nonatomic, strong) YTMUOfflineSong *song; // Looks for lyrics if none are saved
- (void)refreshTime;
@end
