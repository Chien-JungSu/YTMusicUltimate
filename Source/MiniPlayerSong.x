#import <QuartzCore/QuartzCore.h>
#import "Headers/YTIFormattedString.h"
#import "Headers/YTMWatchViewController.h"

// The cover of the app's mini player comes from the player, but the title and the artist are in a list of all songs
// of the queue, which has to scroll to the right one. Sometimes it doesn't, or the queue of a new song is loaded
// later than the song, and the texts of the last song stay. As long as a song plays, this notices and corrects it.
static const NSTimeInterval kCheckInterval = 0.25;
static const NSTimeInterval kListDelay = 0.5; // The app needs less to update the list
static const NSTimeInterval kQueueDelay = 3; // And for the queue, if the connection is good
static const NSInteger kMaxRepairs = 3; // For each song
static const CGFloat kTolerance = 5;
static const NSInteger kPlaying = 3;

@interface YTIPlaylistPanelVideoRenderer : NSObject <NSCopying>
@property (nonatomic, copy) NSString *videoId;
@property (nonatomic, strong) YTIFormattedString *title;
@property (nonatomic, strong) YTIFormattedString *shortBylineText;
@property (nonatomic, strong) NSMutableArray *badgesArray;
@end

@interface YTQueueItem : NSObject
- (NSString *)localID;
- (YTIPlaylistPanelVideoRenderer *)videoRenderer;
- (YTIPlaylistPanelVideoRenderer *)audioModeRenderer;
- (YTIPlaylistPanelVideoRenderer *)videoModeRenderer;
@end

@interface YTQueueController : NSObject
- (YTQueueItem *)nowPlayingQueueItem;
- (BOOL)isMDXRemoteQueue;
@end

@interface YTMPlaylistPanelVideoCell : UICollectionViewCell
@property (nonatomic, strong) YTIPlaylistPanelVideoRenderer *entry;
@end

@interface YTMQueueCarouselViewController : UIViewController
- (UICollectionView *)queueCarouselView;
- (NSIndexPath *)nowPlayingIndexPath;
- (void)reloadWithCompletion:(void (^)(void))completion;
- (void)refreshNowPlayingItemWithCompletion:(void (^)(void))completion;
@end

@interface YTMMiniPlayerViewController : UIViewController
- (YTMQueueCarouselViewController *)queueCarouselViewController;
- (YTQueueController *)queueController;
@end

@interface YTMMiniPlayerView : UIView
@end

typedef NS_ENUM(NSInteger, YTMUProblem) {
    YTMUProblemNone,
    YTMUProblemPosition, // The list shows another song
    YTMUProblemTexts, // It is at the right one, but that still has the texts of another one
    YTMUProblemQueue, // The queue doesn't have the song yet
};

static NSTimeInterval lastCheck;
static NSTimeInterval problemStart;
static YTMUProblem lastProblem;
static NSString *lastSong;
static NSInteger repairs;

static UIResponder *responderOfClass(UIResponder *responder, Class class) {
    while (responder && ![responder isKindOfClass:class]) responder = responder.nextResponder;
    return responder;
}

// nil if the list has no songs
static NSIndexPath *pathOfSong(YTMQueueCarouselViewController *carousel) {
    UICollectionView *list = carousel.queueCarouselView;
    NSIndexPath *path = carousel.nowPlayingIndexPath;
    if (!path || path.section >= list.numberOfSections) return nil;
    return path.item < [list numberOfItemsInSection:path.section] ? path : nil;
}

static YTMPlaylistPanelVideoCell *cellOfSong(YTMQueueCarouselViewController *carousel) {
    NSIndexPath *path = pathOfSong(carousel);
    UICollectionViewCell *cell = path ? [carousel.queueCarouselView cellForItemAtIndexPath:path] : nil;
    return [cell isKindOfClass:%c(YTMPlaylistPanelVideoCell)] ? (YTMPlaylistPanelVideoCell *)cell : nil;
}

// A song and its music video may be the same item
static BOOL itemHasVideo(YTQueueItem *item, NSString *videoID) {
    return [item.videoRenderer.videoId isEqualToString:videoID] || [item.audioModeRenderer.videoId isEqualToString:videoID]
        || [item.videoModeRenderer.videoId isEqualToString:videoID];
}

// Of the song that plays if it isn't the one of the queue, nil otherwise
static YTIVideoDetails *detailsOfOtherSong(YTMMiniPlayerViewController *controller, YTQueueItem *item) {
    YTMWatchViewController *watchController = (YTMWatchViewController *)responderOfClass(controller, %c(YTMWatchViewController));
    if (!watchController || controller.queueController.isMDXRemoteQueue) return nil; // Another device plays it
    YTPlayerViewController *player = [watchController valueForKey:@"_playerViewController"];
    NSString *videoID = player.contentVideoID;
    if (player.playerState != kPlaying || videoID.length == 0 || itemHasVideo(item, videoID)) return nil;
    YTIVideoDetails *details = YTMUPlayerResponse(player).playerData.videoDetails;
    return [details.videoId isEqualToString:videoID] && details.title.length > 0 ? details : nil;
}

static YTMUProblem problemOf(YTMQueueCarouselViewController *carousel, YTQueueItem *item, YTIVideoDetails *details) {
    UICollectionView *list = carousel.queueCarouselView;
    if (list.isTracking || list.isDragging || list.isDecelerating) return YTMUProblemNone; // The user swipes to another song
    NSString *shownID = cellOfSong(carousel).entry.videoId;
    if (details) return [shownID isEqualToString:details.videoId] ? YTMUProblemNone : YTMUProblemQueue;

    NSIndexPath *path = pathOfSong(carousel);
    if (!path) return YTMUProblemTexts;
    CGRect frame = [list layoutAttributesForItemAtIndexPath:path].frame;
    CGFloat distance = fabs(CGRectGetMidX(frame) - CGRectGetMidX(list.bounds));
    if (distance > kTolerance) return YTMUProblemPosition;
    return shownID.length == 0 || itemHasVideo(item, shownID) ? YTMUProblemNone : YTMUProblemTexts;
}

static void scrollToSong(YTMQueueCarouselViewController *carousel) {
    UICollectionView *list = carousel.queueCarouselView;
    NSIndexPath *path = pathOfSong(carousel);
    if (!path || list.isTracking || list.isDragging || list.isDecelerating) return;
    BOOL isPagingEnabled = list.isPagingEnabled;
    list.pagingEnabled = NO; // Scrolling to an item may do nothing with it
    [list scrollToItemAtIndexPath:path atScrollPosition:UICollectionViewScrollPositionCenteredHorizontally animated:NO];
    list.pagingEnabled = isPagingEnabled;
}

static void reloadSongs(YTMQueueCarouselViewController *carousel) {
    [carousel reloadWithCompletion:^{
        // Items that stay the same don't get their texts again otherwise
        if (@available(iOS 15, *)) [carousel refreshNowPlayingItemWithCompletion:nil];
        scrollToSong(carousel);
    }];
}

// Until the queue is loaded, then the app replaces it
static void showDetails(YTIVideoDetails *details, YTMPlaylistPanelVideoCell *cell) {
    YTIPlaylistPanelVideoRenderer *entry = [cell.entry copy];
    if (!entry) return;
    NSString *artist = [details.author stringByReplacingOccurrencesOfString:@" - Topic" withString:@""];
    entry.videoId = details.videoId;
    entry.title = [%c(YTIFormattedString) formattedStringWithString:details.title];
    entry.shortBylineText = [%c(YTIFormattedString) formattedStringWithString:artist ?: @""];
    [entry.badgesArray removeAllObjects];
    cell.entry = entry;
    cell.userInteractionEnabled = NO; // That enables it, but the mini player has to get the touches
}

static void checkSong(YTMMiniPlayerViewController *controller) {
    NSTimeInterval now = CACurrentMediaTime();
    if (now - lastCheck < kCheckInterval) return;
    lastCheck = now;

    YTMQueueCarouselViewController *carousel = controller.queueCarouselViewController;
    UICollectionView *list = carousel.queueCarouselView;
    YTQueueItem *item = controller.queueController.nowPlayingQueueItem;
    if (!list.window || CGRectGetWidth(list.bounds) < 1 || !item.videoRenderer) return;

    YTIVideoDetails *details = detailsOfOtherSong(controller, item);
    NSString *song = details.videoId ?: item.localID;
    if (![song isEqualToString:lastSong]) {
        lastSong = song;
        lastProblem = YTMUProblemNone;
        repairs = 0;
    }
    YTMUProblem problem = problemOf(carousel, item, details);
    if (problem != lastProblem) {
        lastProblem = problem;
        problemStart = now;
    }
    if (problem == YTMUProblemNone || repairs >= kMaxRepairs) return;
    if (now - problemStart < (problem == YTMUProblemQueue ? kQueueDelay : kListDelay)) return;

    repairs++;
    problemStart = now;
    if (problem == YTMUProblemQueue) {
        scrollToSong(carousel);
        showDetails(details, cellOfSong(carousel));
    } else if (problem == YTMUProblemPosition && repairs == 1) {
        scrollToSong(carousel);
    } else {
        reloadSongs(carousel);
    }
}

%group MiniPlayerSong
%hook YTMMiniPlayerView
- (void)setPlaybackMediaTime:(double)time {
    %orig;
    checkSong((YTMMiniPlayerViewController *)responderOfClass(self, %c(YTMMiniPlayerViewController)));
}
%end
%end

%ctor {
    NSDictionary *settings = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    if ([settings[@"YTMUltimateIsEnabled"] boolValue]) %init(MiniPlayerSong);
}
