#import "YTMUPlaylistProgressPage.h"
#import "YTMUPlaylistDownloader.h"
#import "YTMUAutoDownloader.h"
#import "YTMUGlass.h"
#import "Headers/Localization.h"

static UIWindow *pageWindow;

@interface YTMUPlaylistProgressPage ()
@property (nonatomic, strong) UIImageView *coverView;
@property (nonatomic, strong) UIImageView *backgroundView; // The same, blurred. Only with Liquid Glass.
@property (nonatomic, copy) NSString *buttonTitle;
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) UILabel *songLabel;
@property (nonatomic, strong) UILabel *authorLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UIProgressView *progressView;
@property (nonatomic, strong) UIButton *button;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, copy) NSString *coverURL;
@property (nonatomic, copy) NSString *result;
@end

@implementation YTMUPlaylistProgressPage

+ (void)show {
    [self close];

    UIWindowScene *windowScene;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        if (!windowScene || scene.activationState == UISceneActivationStateForegroundActive) windowScene = (UIWindowScene *)scene;
    }

    pageWindow = windowScene ? [[UIWindow alloc] initWithWindowScene:windowScene] : [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    pageWindow.windowLevel = UIWindowLevelAlert - 1;
    pageWindow.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    pageWindow.rootViewController = [[self alloc] init];
    pageWindow.hidden = NO; // Not the key window, that has to stay the app's own
}

+ (void)showResult:(NSString *)result {
    YTMUPlaylistProgressPage *page = (YTMUPlaylistProgressPage *)pageWindow.rootViewController;
    page.result = result;
    [page refresh];
}

+ (void)close {
    YTMUPlaylistProgressPage *page = (YTMUPlaylistProgressPage *)pageWindow.rootViewController;
    [page.timer invalidate];
    pageWindow.hidden = YES;
    pageWindow = nil;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    BOOL isPad = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
    return isPad ? UIInterfaceOrientationMaskAll : UIInterfaceOrientationMaskPortrait;
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

- (UILabel *)labelWithStyle:(UIFontTextStyle)style color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init];
    label.font = [UIFont preferredFontForTextStyle:style];
    label.textColor = color;
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    return label;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    BOOL isGlass = YTMUGlass.isEnabled;
    if (isGlass) {
        self.backgroundView = [[UIImageView alloc] initWithFrame:self.view.bounds];
        self.backgroundView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.backgroundView.contentMode = UIViewContentModeScaleAspectFill;
        self.backgroundView.clipsToBounds = YES;
        self.backgroundView.alpha = 0.4; // Dark enough for white text on any cover
        [self.view addSubview:self.backgroundView];
    }

    UIColor *dimmed = [UIColor colorWithWhite:1.0 alpha:0.85]; // Readable on a bright cover too
    UILabel *titleLabel = [self labelWithStyle:UIFontTextStyleHeadline color:[UIColor whiteColor]];
    titleLabel.text = LOC(@"DOWNLOAD_PLAYLIST");

    self.coverView = [[UIImageView alloc] init];
    self.coverView.contentMode = UIViewContentModeScaleAspectFill;
    self.coverView.backgroundColor = [UIColor colorWithWhite:0.15 alpha:1.0];
    self.coverView.layer.cornerRadius = isGlass ? 24 : 12;
    self.coverView.clipsToBounds = YES;

    self.countLabel = [self labelWithStyle:UIFontTextStyleLargeTitle color:[UIColor whiteColor]];
    self.songLabel = [self labelWithStyle:UIFontTextStyleHeadline color:[UIColor whiteColor]];
    self.songLabel.numberOfLines = 2;
    self.authorLabel = [self labelWithStyle:UIFontTextStyleSubheadline color:dimmed];
    self.authorLabel.numberOfLines = 1;
    self.statusLabel = [self labelWithStyle:UIFontTextStyleSubheadline color:[UIColor whiteColor]];
    self.hintLabel = [self labelWithStyle:UIFontTextStyleFootnote color:dimmed];
    self.hintLabel.text = LOC(@"PLAYLIST_KEEP_OPEN");

    self.progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.progressView.progressTintColor = isGlass ? [UIColor whiteColor] : [UIColor redColor];
    self.progressView.trackTintColor = isGlass ? [UIColor colorWithWhite:1.0 alpha:0.25] : [UIColor colorWithWhite:0.25 alpha:1.0];

    self.button = [UIButton buttonWithType:UIButtonTypeSystem];
    self.button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    self.button.backgroundColor = [UIColor colorWithWhite:0.2 alpha:1.0];
    self.button.layer.cornerRadius = 24;
    [self.button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    if (isGlass) self.button = [YTMUGlass buttonWithTitle:LOC(@"PLAYLIST_STOP_BUTTON") icon:@"stop.fill" size:17 isProminent:NO];
    [self.button addTarget:self action:@selector(didTapButton) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.coverView, self.songLabel, self.authorLabel, self.countLabel, self.progressView, self.statusLabel, self.hintLabel]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 12;
    [stack setCustomSpacing:24 afterView:self.coverView];
    [stack setCustomSpacing:4 afterView:self.songLabel];

    for (UIView *view in @[titleLabel, stack, self.button]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:view];
    }

    UILayoutGuide *safeArea = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *coverWidth = [self.coverView.widthAnchor constraintEqualToConstant:260];
    coverWidth.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        [titleLabel.topAnchor constraintEqualToAnchor:safeArea.topAnchor constant:16],
        [titleLabel.leadingAnchor constraintEqualToAnchor:safeArea.leadingAnchor constant:32],
        [titleLabel.trailingAnchor constraintEqualToAnchor:safeArea.trailingAnchor constant:-32],

        [stack.centerYAnchor constraintEqualToAnchor:safeArea.centerYAnchor constant:-12],
        [stack.leadingAnchor constraintEqualToAnchor:safeArea.leadingAnchor constant:32],
        [stack.trailingAnchor constraintEqualToAnchor:safeArea.trailingAnchor constant:-32],

        coverWidth,
        [self.coverView.heightAnchor constraintEqualToAnchor:self.coverView.widthAnchor],
        [self.coverView.heightAnchor constraintLessThanOrEqualToAnchor:safeArea.heightAnchor multiplier:0.35],
        [self.progressView.widthAnchor constraintEqualToAnchor:stack.widthAnchor],

        [self.button.bottomAnchor constraintEqualToAnchor:safeArea.bottomAnchor constant:-24],
        [self.button.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [self.button.widthAnchor constraintEqualToConstant:200],
        [self.button.heightAnchor constraintEqualToConstant:48]
    ]];

    __weak YTMUPlaylistProgressPage *weakSelf = self;
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) {
        [weakSelf refresh];
    }];
    [self refresh];
}

- (void)setButtonTitle:(NSString *)title icon:(NSString *)icon {
    if ([title isEqualToString:self.buttonTitle]) return;
    self.buttonTitle = title;
    if (YTMUGlass.isEnabled) {
        [YTMUGlass setTitle:title icon:icon ofButton:self.button];
    } else {
        [self.button setTitle:title forState:UIControlStateNormal];
    }
}

- (void)refresh {
    if (self.result) {
        [self.timer invalidate];
        self.statusLabel.text = self.result;
        self.hintLabel.hidden = YES;
        [self.progressView setProgress:1.0 animated:YES];
        [self setButtonTitle:LOC(@"DONE") icon:nil];
        return;
    }

    YTMUPlaylistDownloader *playlist = [YTMUPlaylistDownloader sharedInstance];
    YTMUAutoDownloader *downloader = [YTMUAutoDownloader sharedInstance];
    if (!playlist.isRunning) return;

    // The app allows the screen to turn off again when playback is paused
    [UIApplication sharedApplication].idleTimerDisabled = YES;

    self.countLabel.text = [NSString stringWithFormat:@"%ld / %ld", (long)playlist.finishedCount, (long)playlist.totalCount];
    self.songLabel.text = downloader.requestedTitle ?: @" ";
    self.authorLabel.text = downloader.requestedAuthor ?: @" ";
    [self setButtonTitle:LOC(@"PLAYLIST_STOP_BUTTON") icon:@"stop.fill"];

    float songProgress = downloader.requestProgress;
    self.statusLabel.text = playlist.statusText;

    if (playlist.totalCount > 0) {
        float progress = (playlist.finishedCount + songProgress) / playlist.totalCount;
        [self.progressView setProgress:MIN(progress, 1.0) animated:YES];
    }

    [self showCover:downloader.requestedCoverURL];
}

- (void)showCover:(NSString *)coverURL {
    if (coverURL.length == 0 || [coverURL isEqualToString:self.coverURL]) return;
    self.coverURL = coverURL;

    NSURL *url = [NSURL URLWithString:coverURL];
    if (!url) return;

    [[[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        UIImage *image = data ? [UIImage imageWithData:data] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!image || ![self.coverURL isEqualToString:coverURL]) return;
            self.coverView.image = image;
            self.backgroundView.image = [YTMUGlass blurredCover:image];
        });
    }] resume];
}

- (void)didTapButton {
    [[YTMUPlaylistDownloader sharedInstance] stop];
    [YTMUPlaylistProgressPage close];
}

@end
