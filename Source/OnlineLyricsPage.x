#import "YTMULyrics.h"
#import "YTMULyricsView.h"
#import "YTMUNowLyrics.h"
#import "YTMUOfflinePlayer.h"
#import <objc/runtime.h>

// The lyrics page of the app shows the same lyrics as the offline player instead of its own, for songs
// without lyrics as well. It is a panel, whose button is changed by YTMUPlayerButtons.

static const NSTimeInterval kInterval = 0.25;

@interface YTEngagementPanelIdentifier : NSObject
- (NSString *)tag;
- (NSString *)identifierString;
@end

@interface YTEngagementPanelView : UIView
- (YTEngagementPanelIdentifier *)panelIdentifier;
- (UIView *)currentHeaderView;
@end

@interface YTMUOnlineLyricsPage : UIView
@property (nonatomic, strong) YTMULyricsView *lyricsView;
@property (nonatomic, weak) YTEngagementPanelView *panel;
@property (nonatomic, strong) YTMULyrics *lyrics;
@property (nonatomic, copy) NSString *status; // Instead of lyrics
@property (nonatomic, strong) NSTimer *timer;
@end

@implementation YTMUOnlineLyricsPage

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.lyricsView = [[YTMULyricsView alloc] initWithFrame:self.bounds];
    self.lyricsView.isForApp = YES;
    self.lyricsView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.lyricsView useGlass];
    [self addSubview:self.lyricsView];
    return self;
}

// The app's lyrics are the other views of the panel's container. Its contentView is the container itself.
- (void)setAppLyricsHidden:(BOOL)isHidden {
    for (UIView *view in self.superview.subviews) {
        if (view != self) view.alpha = isHidden ? 0 : 1;
    }
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self.timer invalidate];
    self.timer = nil;
    if (!self.window) return;

    [YTMUNowLyrics start];
    [YTMUNowLyrics retryForApp];
    __weak YTMUOnlineLyricsPage *weakSelf = self;
    self.timer = [NSTimer timerWithTimeInterval:kInterval repeats:YES block:^(NSTimer *sender) {
        [weakSelf update];
    }];
    self.timer.tolerance = kInterval / 5;
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    [self update];
}

- (void)update {
    if ([UIApplication sharedApplication].applicationState == UIApplicationStateBackground || [YTMUOfflinePlayer sharedInstance].isActive) return;
    [YTMUNowLyrics updateForApp];
    [self showLyrics:YTMUNowLyrics.lyricsOfApp status:YTMUNowLyrics.statusOfApp];
    [self layout]; // The header may have changed
    [self.lyricsView refreshTime];
}

- (void)showLyrics:(YTMULyrics *)lyrics status:(NSString *)status {
    if (lyrics) status = nil;
    if (lyrics == self.lyrics && (status == self.status || [status isEqualToString:self.status])) return;

    // They are also loaded again for another reading or offset, which must not scroll to the top
    BOOL isSame = lyrics && self.lyrics && lyrics.isSynced == self.lyrics.isSynced;
    for (NSString *key in @[@"text", @"savedTime"]) {
        isSame = isSame && [[lyrics.lines valueForKey:key] isEqualToArray:[self.lyrics.lines valueForKey:key]];
    }
    self.lyrics = lyrics;
    self.status = status;
    if (isSame) return [self.lyricsView replaceLyrics:lyrics];
    [self.lyricsView showLyrics:lyrics];
    if (status) [self.lyricsView showStatus:status];
}

- (void)layout {
    YTEngagementPanelView *panel = self.panel;
    UIView *container = [panel valueForKey:@"_contentContainerView"];
    if (!container) return;

    if (container.subviews.lastObject != self) [container addSubview:self];
    [self setAppLyricsHidden:YES];

    // The app's lyrics may continue behind the header
    UIView *header = panel.currentHeaderView;
    CGFloat top = header ? MAX(CGRectGetMaxY([container convertRect:header.bounds fromView:header]), 0) : 0;
    CGRect bounds = container.bounds;
    CGRect frame = CGRectMake(0, top, CGRectGetWidth(bounds), MAX(CGRectGetHeight(bounds) - top, 0));
    if (!CGRectEqualToRect(self.frame, frame)) self.frame = frame;
    self.lyricsView.bottomInset = panel.window.safeAreaInsets.bottom;
}

- (void)remove {
    [self setAppLyricsHidden:NO];
    [self removeFromSuperview];
}

@end

%group OnlineLyricsPage
%hook YTEngagementPanelView
- (void)layoutSubviews {
    %orig;
    static const void *kPageKey = &kPageKey;
    YTMUOnlineLyricsPage *page = objc_getAssociatedObject(self, kPageKey);

    // PAmusic_watch_lyrics_panel or music_offline_lyrics_panel, but not the lyrics_sharing_panel_…
    YTEngagementPanelIdentifier *identifier = self.panelIdentifier;
    NSString *name = identifier.tag ?: identifier.identifierString;
    if (![name hasSuffix:@"_lyrics_panel"]) {
        if (!page) return;
        [page remove];
        objc_setAssociatedObject(self, kPageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    if (!page) {
        page = [[YTMUOnlineLyricsPage alloc] initWithFrame:self.bounds];
        objc_setAssociatedObject(self, kPageKey, page, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    page.panel = self;
    [page layout];
}

- (void)setPanelIdentifier:(id)identifier {
    %orig;
    [self setNeedsLayout];
}

- (void)setContentView:(UIView *)view {
    %orig;
    [self setNeedsLayout];
}
%end
%end

%ctor {
    NSDictionary *settings = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    if ([settings[@"YTMUltimateIsEnabled"] boolValue]) %init(OnlineLyricsPage);
}
