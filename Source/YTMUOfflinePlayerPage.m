#import "YTMUOfflinePlayerPage.h"
#import "YTMUOfflinePlayer.h"
#import "YTMULyricsView.h"
#import "Headers/Localization.h"

static UIButton *iconButton(NSString *icon, CGFloat size, NSString *label, id target, SEL action) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightMedium];
    [button setPreferredSymbolConfiguration:configuration forImageInState:UIControlStateNormal];
    [button setImage:[UIImage systemImageNamed:icon] forState:UIControlStateNormal];
    button.tintColor = [UIColor whiteColor];
    button.accessibilityLabel = label;
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

static NSString *timeText(NSTimeInterval time) {
    NSInteger seconds = (NSInteger)time;
    if (seconds >= 3600) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)(seconds / 3600), (long)(seconds / 60 % 60), (long)(seconds % 60)];
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(seconds / 60), (long)(seconds % 60)];
}

// The average color of the cover, dark enough for white text
static UIColor *backgroundColor(UIImage *image) {
    if (!image.CGImage) return [UIColor colorWithWhite:0.12 alpha:1.0];

    uint8_t pixel[4] = {0};
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixel, 1, 1, 8, 4, colorSpace, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(colorSpace);
    if (!context) return [UIColor colorWithWhite:0.12 alpha:1.0];
    CGContextSetInterpolationQuality(context, kCGInterpolationMedium);
    CGContextDrawImage(context, CGRectMake(0, 0, 1, 1), image.CGImage);
    CGContextRelease(context);

    CGFloat hue, saturation, brightness, alpha;
    UIColor *color = [UIColor colorWithRed:pixel[0] / 255.0 green:pixel[1] / 255.0 blue:pixel[2] / 255.0 alpha:1.0];
    [color getHue:&hue saturation:&saturation brightness:&brightness alpha:&alpha];
    return [UIColor colorWithHue:hue saturation:MIN(saturation * 1.2, 0.8) brightness:MIN(MAX(brightness, 0.2), 0.4) alpha:1.0];
}

#pragma mark - Queue

@interface YTMUOfflineQueuePage : UITableViewController
@property (nonatomic, copy) NSArray<YTMUOfflineSong *> *songs;
@end

@implementation YTMUOfflineQueuePage

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = LOC(@"UP_NEXT");
    self.view.backgroundColor = [UIColor colorWithWhite:0.1 alpha:1.0];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.editing = YES; // Shows the handles to reorder
    self.tableView.allowsSelectionDuringEditing = YES;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem.tintColor = [UIColor whiteColor];

    [self reload];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload) name:YTMUOfflinePlayerDidChange object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    NSUInteger index = [self currentIndex];
    if (index == NSNotFound) return;
    [self.tableView layoutIfNeeded];
    [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:index inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSUInteger)currentIndex {
    YTMUOfflineSong *song = [YTMUOfflinePlayer sharedInstance].currentSong;
    return song ? [self.songs indexOfObjectIdenticalTo:song] : NSNotFound;
}

- (void)reload {
    self.songs = [YTMUOfflinePlayer sharedInstance].queue;
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.songs.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"song"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"song"];
    YTMUOfflineSong *song = self.songs[indexPath.row];
    BOOL isCurrent = indexPath.row == [self currentIndex];

    cell.textLabel.text = song.title;
    cell.textLabel.textColor = [UIColor whiteColor];
    cell.textLabel.font = [UIFont systemFontOfSize:16 weight:isCurrent ? UIFontWeightBold : UIFontWeightRegular];
    cell.detailTextLabel.text = song.artist;
    cell.detailTextLabel.textColor = [UIColor lightGrayColor];
    cell.backgroundColor = isCurrent ? [UIColor colorWithWhite:0.25 alpha:1.0] : [UIColor clearColor];
    return cell;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    return UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)tableView shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)indexPath {
    return NO;
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    // Reloading the table has to wait until it is done with the move
    dispatch_async(dispatch_get_main_queue(), ^{
        [[YTMUOfflinePlayer sharedInstance] moveSongFromIndex:from.row toIndex:to.row];
    });
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [[YTMUOfflinePlayer sharedInstance] playQueueIndex:indexPath.row];
}

@end

#pragma mark - Page

@interface YTMUOfflinePlayerPage () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) CAGradientLayer *gradient;
@property (nonatomic, strong) UIImageView *coverView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *artistLabel;
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UILabel *elapsedLabel;
@property (nonatomic, strong) YTMULyricsView *lyricsView;
@property (nonatomic, strong) UIButton *lyricsButton;
@property (nonatomic, strong) UILabel *durationLabel;
@property (nonatomic, strong) UIButton *shuffleButton;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UIButton *repeatButton;
@property (nonatomic, strong) YTMUOfflineSong *shownSong;
@property (nonatomic) BOOL hasCover;
@end

static BOOL showsLyrics; // Stays for the next time the page is opened

@implementation YTMUOfflinePlayerPage

+ (void)presentFrom:(UIViewController *)viewController {
    if (viewController.presentedViewController || ![YTMUOfflinePlayer sharedInstance].currentSong) return;
    YTMUOfflinePlayerPage *page = [[self alloc] init];
    page.modalPresentationStyle = UIModalPresentationOverFullScreen; // Keeps the list visible while swiping down
    page.modalPresentationCapturesStatusBarAppearance = YES;
    page.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [viewController presentViewController:page animated:YES completion:nil];
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    BOOL isPad = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
    return isPad ? UIInterfaceOrientationMaskAll : UIInterfaceOrientationMaskPortrait;
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

- (UIImage *)thumbImage {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(14, 14)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor whiteColor] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 14, 14)] fill];
    }];
}

- (UILabel *)labelWithFont:(UIFont *)font color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init];
    label.font = font;
    label.textColor = color;
    return label;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    self.view.clipsToBounds = YES;

    self.gradient = [CAGradientLayer layer];
    [self.view.layer addSublayer:self.gradient];

    UIColor *dimmed = [UIColor colorWithWhite:1.0 alpha:0.7];
    UIButton *closeButton = iconButton(@"chevron.down", 20, LOC(@"CLOSE"), self, @selector(close));
    UIButton *queueButton = iconButton(@"list.bullet", 20, LOC(@"UP_NEXT"), self, @selector(showQueue));
    UILabel *headerLabel = [self labelWithFont:[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold] color:[UIColor whiteColor]];
    headerLabel.text = LOC(@"DOWNLOADS");
    headerLabel.textAlignment = NSTextAlignmentCenter;

    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[closeButton, headerLabel, queueButton]];

    self.coverView = [[UIImageView alloc] init];
    self.coverView.contentMode = UIViewContentModeScaleAspectFill;
    self.coverView.tintColor = dimmed;
    self.coverView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.1];
    self.coverView.layer.cornerRadius = 8;
    self.coverView.clipsToBounds = YES;
    self.coverView.userInteractionEnabled = YES;

    UIView *coverArea = [[UIView alloc] init];
    [coverArea addSubview:self.coverView];
    self.lyricsView = [[YTMULyricsView alloc] init];
    self.lyricsView.translatesAutoresizingMaskIntoConstraints = NO;
    [coverArea addSubview:self.lyricsView];

    self.titleLabel = [self labelWithFont:[UIFont systemFontOfSize:24 weight:UIFontWeightBold] color:[UIColor whiteColor]];
    self.titleLabel.numberOfLines = 2;
    self.artistLabel = [self labelWithFont:[UIFont systemFontOfSize:17] color:dimmed];

    self.lyricsButton = iconButton(@"quote.bubble", 20, LOC(@"LYRICS"), self, @selector(toggleLyrics));
    UIStackView *names = [[UIStackView alloc] initWithArrangedSubviews:@[self.titleLabel, self.artistLabel]];
    names.axis = UILayoutConstraintAxisVertical;
    names.spacing = 6;
    UIStackView *info = [[UIStackView alloc] initWithArrangedSubviews:@[names, self.lyricsButton]];
    info.alignment = UIStackViewAlignmentCenter;
    info.spacing = 12;

    self.slider = [[UISlider alloc] init];
    self.slider.minimumTrackTintColor = [UIColor whiteColor];
    self.slider.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.25];
    [self.slider setThumbImage:[self thumbImage] forState:UIControlStateNormal];
    [self.slider addTarget:self action:@selector(didSlide) forControlEvents:UIControlEventValueChanged];
    [self.slider addTarget:self action:@selector(didEndSliding) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];

    UIFont *timeFont = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightRegular];
    self.elapsedLabel = [self labelWithFont:timeFont color:dimmed];
    self.durationLabel = [self labelWithFont:timeFont color:dimmed];
    UIStackView *times = [[UIStackView alloc] initWithArrangedSubviews:@[self.elapsedLabel, self.durationLabel]];
    times.distribution = UIStackViewDistributionEqualSpacing;

    self.shuffleButton = iconButton(@"shuffle", 20, LOC(@"SHUFFLE"), self, @selector(toggleShuffle));
    UIButton *previousButton = iconButton(@"backward.end.fill", 28, LOC(@"PREVIOUS"), self, @selector(playPrevious));
    self.playButton = iconButton(@"play.fill", 30, LOC(@"PLAY"), self, @selector(togglePlaying));
    self.playButton.tintColor = [UIColor blackColor];
    self.playButton.backgroundColor = [UIColor whiteColor];
    self.playButton.layer.cornerRadius = 36;
    UIButton *nextButton = iconButton(@"forward.end.fill", 28, LOC(@"NEXT"), self, @selector(playNext));
    self.repeatButton = iconButton(@"repeat", 20, LOC(@"REPEAT"), self, @selector(changeRepeatMode));

    UIStackView *controls = [[UIStackView alloc] initWithArrangedSubviews:@[self.shuffleButton, previousButton, self.playButton, nextButton, self.repeatButton]];
    controls.distribution = UIStackViewDistributionEqualSpacing;
    controls.alignment = UIStackViewAlignmentCenter;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[header, coverArea, info, self.slider, times, controls]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 6;
    [stack setCustomSpacing:16 afterView:header];
    [stack setCustomSpacing:24 afterView:coverArea];
    [stack setCustomSpacing:20 afterView:info];
    [stack setCustomSpacing:0 afterView:self.slider];
    [stack setCustomSpacing:20 afterView:times];
    [self.view addSubview:stack];

    stack.translatesAutoresizingMaskIntoConstraints = NO;
    self.coverView.translatesAutoresizingMaskIntoConstraints = NO;
    [coverArea setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisVertical];

    UILayoutGuide *safeArea = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *stackWidth = [stack.widthAnchor constraintEqualToAnchor:safeArea.widthAnchor constant:-48];
    NSLayoutConstraint *coverWidth = [self.coverView.widthAnchor constraintEqualToAnchor:coverArea.widthAnchor];
    stackWidth.priority = coverWidth.priority = UILayoutPriorityDefaultHigh;

    // Large covers and long titles must not make the page wider than the screen
    for (NSNumber *axis in @[@(UILayoutConstraintAxisHorizontal), @(UILayoutConstraintAxisVertical)]) {
        [self.coverView setContentCompressionResistancePriority:1 forAxis:axis.integerValue];
        [self.coverView setContentHuggingPriority:1 forAxis:axis.integerValue];
    }
    [self.titleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [self.artistLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    NSMutableArray *constraints = [NSMutableArray arrayWithArray:@[
        [stack.topAnchor constraintEqualToAnchor:safeArea.topAnchor constant:8],
        [stack.bottomAnchor constraintEqualToAnchor:safeArea.bottomAnchor constant:-32],
        [stack.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:500],
        [stack.widthAnchor constraintLessThanOrEqualToAnchor:safeArea.widthAnchor constant:-48],
        stackWidth,

        coverWidth,
        [self.coverView.widthAnchor constraintLessThanOrEqualToAnchor:coverArea.widthAnchor],
        [self.coverView.heightAnchor constraintEqualToAnchor:self.coverView.widthAnchor],
        [self.coverView.heightAnchor constraintLessThanOrEqualToAnchor:coverArea.heightAnchor],
        [self.coverView.centerXAnchor constraintEqualToAnchor:coverArea.centerXAnchor],
        [self.coverView.centerYAnchor constraintEqualToAnchor:coverArea.centerYAnchor],

        [self.lyricsView.topAnchor constraintEqualToAnchor:coverArea.topAnchor],
        [self.lyricsView.bottomAnchor constraintEqualToAnchor:coverArea.bottomAnchor],
        [self.lyricsView.leadingAnchor constraintEqualToAnchor:coverArea.leadingAnchor],
        [self.lyricsView.trailingAnchor constraintEqualToAnchor:coverArea.trailingAnchor],

        [self.playButton.widthAnchor constraintEqualToConstant:72],
        [self.playButton.heightAnchor constraintEqualToConstant:72]
    ]];
    for (UIButton *button in @[closeButton, queueButton, self.lyricsButton, self.shuffleButton, previousButton, nextButton, self.repeatButton]) {
        [constraints addObject:[button.widthAnchor constraintEqualToConstant:44]];
        [constraints addObject:[button.heightAnchor constraintEqualToConstant:44]];
    }
    [NSLayoutConstraint activateConstraints:constraints];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(didPan:)];
    pan.delegate = self;
    [self.view addGestureRecognizer:pan];

    UISwipeGestureRecognizer *swipeLeft = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(playNext)];
    swipeLeft.direction = UISwipeGestureRecognizerDirectionLeft;
    UISwipeGestureRecognizer *swipeRight = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(playPrevious)];
    swipeRight.direction = UISwipeGestureRecognizerDirectionRight;
    [self.coverView addGestureRecognizer:swipeLeft];
    [self.coverView addGestureRecognizer:swipeRight];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:YTMUOfflinePlayerDidChange object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshTime) name:YTMUOfflinePlayerDidProgress object:nil];
    [self refresh];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.gradient.frame = self.view.bounds;
}

- (void)refresh {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    YTMUOfflineSong *song = player.currentSong;
    if (!song) {
        [self close];
        return;
    }

    if (song != self.shownSong || !self.hasCover) {
        UIImage *cover = [song loadCover];
        self.hasCover = cover != nil;
        self.coverView.image = cover ?: [UIImage systemImageNamed:@"music.note"];
        self.coverView.contentMode = cover ? UIViewContentModeScaleAspectFill : UIViewContentModeCenter;
        self.gradient.colors = @[(id)backgroundColor(cover).CGColor, (id)[UIColor blackColor].CGColor];
        self.shownSong = song;
    }

    self.titleLabel.text = song.title;
    self.artistLabel.text = song.artist;

    [self.playButton setImage:[UIImage systemImageNamed:player.isPlaying ? @"pause.fill" : @"play.fill"] forState:UIControlStateNormal];
    self.playButton.accessibilityLabel = player.isPlaying ? LOC(@"PAUSE") : LOC(@"PLAY");

    // Only looks for lyrics once they are shown
    self.coverView.hidden = showsLyrics;
    self.lyricsView.hidden = !showsLyrics;
    if (showsLyrics) self.lyricsView.song = song;
    self.lyricsButton.alpha = showsLyrics ? 1.0 : 0.4;
    self.lyricsButton.accessibilityTraits = UIAccessibilityTraitButton | (showsLyrics ? UIAccessibilityTraitSelected : 0);

    self.shuffleButton.alpha = player.isShuffled ? 1.0 : 0.4;
    self.shuffleButton.selected = NO;
    self.shuffleButton.accessibilityTraits = UIAccessibilityTraitButton | (player.isShuffled ? UIAccessibilityTraitSelected : 0);
    self.repeatButton.alpha = player.repeatMode == YTMUOfflineRepeatOff ? 0.4 : 1.0;
    self.repeatButton.accessibilityTraits = UIAccessibilityTraitButton | (player.repeatMode == YTMUOfflineRepeatOff ? 0 : UIAccessibilityTraitSelected);
    [self.repeatButton setImage:[UIImage systemImageNamed:player.repeatMode == YTMUOfflineRepeatOne ? @"repeat.1" : @"repeat"] forState:UIControlStateNormal];

    [self refreshTime];
}

- (void)refreshTime {
    [self.lyricsView refreshTime];
    if (self.slider.isTracking) return;
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    NSTimeInterval duration = player.duration;
    self.slider.maximumValue = duration > 0 ? duration : 1;
    self.slider.enabled = duration > 0;
    self.slider.value = duration > 0 ? player.currentTime : 0;
    self.elapsedLabel.text = timeText(player.currentTime);
    self.durationLabel.text = timeText(duration);
}

- (void)didSlide {
    self.elapsedLabel.text = timeText(self.slider.value);
}

- (void)didEndSliding {
    [[YTMUOfflinePlayer sharedInstance] seekToTime:self.slider.value];
}

- (void)togglePlaying {
    [[YTMUOfflinePlayer sharedInstance] togglePlaying];
}

- (void)playNext {
    [[YTMUOfflinePlayer sharedInstance] playNext];
}

- (void)playPrevious {
    [[YTMUOfflinePlayer sharedInstance] playPrevious];
}

- (void)toggleShuffle {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    player.isShuffled = !player.isShuffled;
}

- (void)changeRepeatMode {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    player.repeatMode = (player.repeatMode + 1) % 3;
}

- (void)toggleLyrics {
    showsLyrics = !showsLyrics;
    [self refresh];
}

- (void)showQueue {
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:[[YTMUOfflineQueuePage alloc] initWithStyle:UITableViewStylePlain]];
    navigation.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)close {
    [self.presentingViewController dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Swiping down

- (BOOL)gestureRecognizerShouldBegin:(UIPanGestureRecognizer *)pan {
    CGPoint velocity = [pan velocityInView:self.view];
    BOOL isOnSlider = CGRectContainsPoint(CGRectInset(self.slider.bounds, 0, -10), [pan locationInView:self.slider]);
    BOOL isOnLyrics = !self.lyricsView.hidden && CGRectContainsPoint(self.lyricsView.bounds, [pan locationInView:self.lyricsView]);
    return !isOnSlider && !isOnLyrics && velocity.y > fabs(velocity.x);
}

- (void)didPan:(UIPanGestureRecognizer *)pan {
    CGFloat distance = MAX(0, [pan translationInView:self.view].y);

    if (pan.state == UIGestureRecognizerStateChanged) {
        self.view.transform = CGAffineTransformMakeTranslation(0, distance);
    } else if (pan.state == UIGestureRecognizerStateEnded && (distance > 150 || [pan velocityInView:self.view].y > 1000)) {
        [self close];
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        [UIView animateWithDuration:0.25 animations:^{
            self.view.transform = CGAffineTransformIdentity;
        }];
    }
}

@end

#pragma mark - Mini player

@interface YTMUOfflineMiniPlayer ()
@property (nonatomic, strong) UIImageView *coverView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *artistLabel;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UIProgressView *progressView;
@property (nonatomic, strong) YTMUOfflineSong *shownSong;
@end

@implementation YTMUOfflineMiniPlayer

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;

    self.backgroundColor = [UIColor colorWithWhite:0.13 alpha:1.0];
    self.hidden = YES;

    self.coverView = [[UIImageView alloc] init];
    self.coverView.contentMode = UIViewContentModeScaleAspectFill;
    self.coverView.tintColor = [UIColor lightGrayColor];
    self.coverView.layer.cornerRadius = 4;
    self.coverView.clipsToBounds = YES;

    self.titleLabel = [[UILabel alloc] init];
    self.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    self.titleLabel.textColor = [UIColor whiteColor];
    self.artistLabel = [[UILabel alloc] init];
    self.artistLabel.font = [UIFont systemFontOfSize:13];
    self.artistLabel.textColor = [UIColor lightGrayColor];
    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[self.titleLabel, self.artistLabel]];
    labels.axis = UILayoutConstraintAxisVertical;
    labels.spacing = 2;

    self.playButton = iconButton(@"play.fill", 22, LOC(@"PLAY"), self, @selector(togglePlaying));
    UIButton *nextButton = iconButton(@"forward.end.fill", 20, LOC(@"NEXT"), self, @selector(playNext));

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.coverView, labels, self.playButton, nextButton]];
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:stack];

    self.progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleBar];
    self.progressView.progressTintColor = [UIColor whiteColor];
    self.progressView.trackTintColor = [UIColor colorWithWhite:1.0 alpha:0.2];
    self.progressView.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:self.progressView];

    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12],
        [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
        [stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [self.coverView.widthAnchor constraintEqualToConstant:44],
        [self.coverView.heightAnchor constraintEqualToConstant:44],
        [self.playButton.widthAnchor constraintEqualToConstant:44],
        [self.playButton.heightAnchor constraintEqualToConstant:44],
        [nextButton.widthAnchor constraintEqualToConstant:44],
        [nextButton.heightAnchor constraintEqualToConstant:44],
        [self.progressView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [self.progressView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [self.progressView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor]
    ]];

    [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openPage)]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:YTMUOfflinePlayerDidChange object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshTime) name:YTMUOfflinePlayerDidProgress object:nil];
    [self refresh];
    return self;
}

- (void)refresh {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    YTMUOfflineSong *song = player.currentSong;
    self.hidden = !player.isActive || !song;
    if (self.hidden) return;

    if (song != self.shownSong) {
        self.coverView.image = [song loadCover] ?: [UIImage systemImageNamed:@"music.note"];
        self.shownSong = song;
    }
    self.titleLabel.text = song.title;
    self.artistLabel.text = song.artist;
    [self.playButton setImage:[UIImage systemImageNamed:player.isPlaying ? @"pause.fill" : @"play.fill"] forState:UIControlStateNormal];
    self.playButton.accessibilityLabel = player.isPlaying ? LOC(@"PAUSE") : LOC(@"PLAY");
    [self refreshTime];
}

- (void)refreshTime {
    if (self.hidden || !self.window) return;
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    self.progressView.progress = player.duration > 0 ? player.currentTime / player.duration : 0;
}

- (void)togglePlaying {
    [[YTMUOfflinePlayer sharedInstance] togglePlaying];
}

- (void)playNext {
    [[YTMUOfflinePlayer sharedInstance] playNext];
}

- (void)openPage {
    if (self.viewController) [YTMUOfflinePlayerPage presentFrom:self.viewController];
}

@end
