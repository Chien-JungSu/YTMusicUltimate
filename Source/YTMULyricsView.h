#import <UIKit/UIKit.h>
#import "YTMUOfflineLibrary.h"

@class YTMULyrics;

// The lyrics of a saved song, which follow the player if they are synced
@interface YTMULyricsView : UIView
@property (nonatomic, strong) YTMUOfflineSong *song; // Looks for lyrics if none are saved
- (void)refreshTime;

// For the app's own player, which has one of these instead of a song
@property (nonatomic) BOOL isForApp;
- (void)showLyrics:(YTMULyrics *)lyrics;
- (void)showStatus:(NSString *)status;
- (void)replaceLyrics:(YTMULyrics *)lyrics; // By the same ones with other readings or times, without scrolling to the top

@property (nonatomic, readonly) UIScrollView *scrollView;
@property (nonatomic, readonly) BOOL isAtTop; // Also if there are no lyrics to scroll

// For a page with Liquid Glass, whose panel covers the bottom of this view
- (void)useGlass;
@property (nonatomic) CGFloat bottomInset;
@end
