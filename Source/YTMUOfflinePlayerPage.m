#import "YTMUOfflinePlayerPage.h"
#import "YTMUOfflinePlayer.h"
#import "YTMULyricsLineView.h"
#import "YTMULyricsPicture.h"
#import "YTMULyricsView.h"
#import "YTMUNowLyrics.h"
#import "YTMUGlass.h"
#import "YTMUPlayerIcons.h"
#import "YTMUOfflineBar.h"
#import "YTMUVocals.h"
#import "Headers/Localization.h"

static UIButton *iconButton(NSString *icon, CGFloat size, NSString *label, id target, SEL action) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightMedium];
    [button setPreferredSymbolConfiguration:configuration forImageInState:UIControlStateNormal];
    [button setImage:[UIImage systemImageNamed:icon] forState:UIControlStateNormal];
    button.tintColor = [UIColor whiteColor];
    button.accessibilityLabel = label;
    if (action) [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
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
@property (nonatomic) BOOL hasAppeared;
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *covers;
@end

static const CGFloat kQueueCoverSize = 48;

@implementation YTMUOfflineQueuePage

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = LOC(@"UP_NEXT");
    // Sheets that are not full height are glass
    self.view.backgroundColor = YTMUGlass.isEnabled ? [UIColor clearColor] : [UIColor colorWithWhite:0.1 alpha:1.0];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.editing = YES; // Shows the handles to reorder
    self.tableView.allowsSelectionDuringEditing = YES;
    self.tableView.rowHeight = 62;
    self.covers = [[NSCache alloc] init];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem.tintColor = [UIColor whiteColor];

    [self reload];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload) name:YTMUOfflinePlayerDidChange object:nil];
}

// Starts at the current song. The sheet only gets its height while it appears.
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    NSUInteger index = [self currentIndex];
    if (self.hasAppeared || index == NSNotFound) return;
    [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:index inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:NO];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    self.hasAppeared = YES;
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

- (UIButton *)playButton {
    BOOL isPlaying = [YTMUOfflinePlayer sharedInstance].isPlaying;
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = CGRectMake(0, 0, 34, 34);
    button.backgroundColor = [UIColor whiteColor];
    button.layer.cornerRadius = 17;
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightBold];
    UIImage *icon = [UIImage systemImageNamed:isPlaying ? @"pause.fill" : @"play.fill" withConfiguration:configuration];
    // The cell changes the tint color of the button
    [button setImage:[icon imageWithTintColor:[UIColor blackColor] renderingMode:UIImageRenderingModeAlwaysOriginal] forState:UIControlStateNormal];
    button.accessibilityLabel = isPlaying ? LOC(@"PAUSE") : LOC(@"PLAY");
    [button addTarget:[YTMUOfflinePlayer sharedInstance] action:@selector(togglePlaying) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

// Always a square, so that all titles start at the same place. A note if the song has no cover.
- (UIImage *)coverOfSong:(YTMUOfflineSong *)song {
    UIImage *cover = [self.covers objectForKey:song.path];
    if (cover) return cover;

    UIImage *image = [song loadCover];
    CGRect rect = CGRectMake(0, 0, kQueueCoverSize, kQueueCoverSize);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:rect.size];
    cover = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:5] addClip];
        CGSize size = image.size;
        if (size.width > 0 && size.height > 0) {
            CGFloat scale = kQueueCoverSize / MIN(size.width, size.height);
            size = CGSizeMake(size.width * scale, size.height * scale);
            [image drawInRect:CGRectMake((kQueueCoverSize - size.width) / 2, (kQueueCoverSize - size.height) / 2, size.width, size.height)];
        } else {
            [[UIColor colorWithWhite:1.0 alpha:0.12] setFill];
            UIRectFill(rect);
            UIImage *note = [[UIImage systemImageNamed:@"music.note"] imageWithTintColor:[UIColor lightGrayColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
            [note drawAtPoint:CGPointMake((kQueueCoverSize - note.size.width) / 2, (kQueueCoverSize - note.size.height) / 2)];
        }
    }];
    cover = [cover imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    [self.covers setObject:cover forKey:song.path];
    return cover;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"song"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"song"];
    YTMUOfflineSong *song = self.songs[indexPath.row];
    BOOL isCurrent = indexPath.row == [self currentIndex];

    cell.imageView.image = [self coverOfSong:song];
    cell.textLabel.text = song.title;
    cell.textLabel.textColor = isCurrent ? YTMUPlayerIcons.activeColor : [UIColor whiteColor];
    cell.editingAccessoryView = isCurrent ? [self playButton] : nil;
    cell.textLabel.font = [UIFont systemFontOfSize:16 weight:isCurrent ? UIFontWeightBold : UIFontWeightRegular];
    cell.detailTextLabel.text = song.artist;
    cell.detailTextLabel.textColor = [UIColor lightGrayColor];
    cell.backgroundColor = isCurrent ? [UIColor colorWithWhite:1.0 alpha:0.17] : [UIColor clearColor];
    return cell;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    return UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)tableView shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)indexPath {
    return NO;
}

// The current song has the play button instead of the handle
- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.row != [self currentIndex];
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

#pragma mark - Swiping to another song

// Moves the view of the song with the finger, and the one of the next or previous song beside it
@interface YTMUSongSwiper : NSObject
- (instancetype)initWithView:(UIView *)view otherView:(UIView *)otherView;
@property (nonatomic, copy) CGFloat (^width)(void); // Between both views
@property (nonatomic, copy) void (^showOtherSong)(YTMUOfflineSong *song); // In the other view
@property (nonatomic, copy) void (^didChangeSong)(void); // The first view has to show the song now
@property (nonatomic, readonly) BOOL isChangingSong; // The next swipe has to wait
- (void)didPan:(UIPanGestureRecognizer *)pan;
@end

@implementation YTMUSongSwiper {
    __weak UIView *_view;
    __weak UIView *_otherView;
}

- (instancetype)initWithView:(UIView *)view otherView:(UIView *)otherView {
    self = [super init];
    if (self) {
        _view = view;
        _otherView = otherView;
        otherView.hidden = YES;
    }
    return self;
}

- (void)didPan:(UIPanGestureRecognizer *)pan {
    CGFloat distance = [pan translationInView:pan.view.superview].x;
    CGFloat velocity = [pan velocityInView:pan.view.superview].x;
    if (pan.state == UIGestureRecognizerStateChanged) {
        [self showOtherSongForDistance:distance];
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        // A swipe back in the other direction cancels it
        BOOL isFarEnough = fabs(distance) > 70 || fabs(velocity) > 500;
        BOOL changesSong = pan.state == UIGestureRecognizerStateEnded && isFarEnough && distance * velocity >= 0;
        [self showOtherSongForDistance:distance];
        if (changesSong && !_otherView.hidden) {
            [self changeSongToNext:distance < 0 velocity:velocity];
        } else {
            [self returnWithDistance:distance];
        }
    }
}

// One comes in as far as the other goes out
- (void)moveSongsBy:(CGFloat)distance otherIsNext:(BOOL)isNext {
    CGFloat width = self.width();
    _view.transform = CGAffineTransformMakeTranslation(distance, 0);
    _otherView.transform = CGAffineTransformMakeTranslation(distance + (isNext ? width : -width), 0);
}

- (void)showOtherSongForDistance:(CGFloat)distance {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    YTMUOfflineSong *song = distance == 0 ? nil : distance < 0 ? [player nextSong] : [player previousSong];
    if (song) self.showOtherSong(song);
    _otherView.hidden = !song;

    CGFloat width = self.width();
    if (!song) distance *= 0.25; // There is nothing before the first song
    [self moveSongsBy:MIN(MAX(distance, -width), width) otherIsNext:distance < 0];
}

- (void)returnWithDistance:(CGFloat)distance {
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:1 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        [self moveSongsBy:0 otherIsNext:distance < 0];
    } completion:^(BOOL finished) {
        if (finished) self->_otherView.hidden = YES;
    }];
}

- (void)changeSongToNext:(BOOL)isNext velocity:(CGFloat)velocity {
    _isChangingSong = YES;
    CGFloat target = self.width() * (isNext ? -1 : 1);
    CGFloat remaining = target - _view.transform.tx;
    CGFloat springVelocity = fabs(remaining) > 1 ? MIN(MAX(velocity / remaining, 0), 10) : 0;
    [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:1 initialSpringVelocity:springVelocity options:UIViewAnimationOptionAllowUserInteraction animations:^{
        [self moveSongsBy:target otherIsNext:isNext];
    } completion:^(BOOL finished) {
        self->_isChangingSong = NO;
        // The first view takes the place of the other one, and shows the same song
        self->_view.transform = CGAffineTransformIdentity;
        self->_otherView.hidden = YES;
        YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
        if (isNext) {
            [player playNext];
        } else {
            [player playPreviousSong];
        }
        self.didChangeSong();
    }];
}

@end

#pragma mark - Cover

// Either a square, or behind the top of the page. Then it fades out at its bottom.
@interface YTMUCoverView : UIImageView
@property (nonatomic) BOOL isWide;
@property (nonatomic, readonly) UIImage *cover;
- (void)setCover:(UIImage *)cover; // A note without one
@end

@interface YTMUGradientView : UIView
@property (nonatomic, readonly) CAGradientLayer *layer;
@end

@implementation YTMUGradientView
@dynamic layer;

+ (Class)layerClass {
    return [CAGradientLayer class];
}
@end

@implementation YTMUCoverView {
    YTMUGradientView *_shade; // For the texts at the top
    UIView *_fade;
    YTMUGradientView *_fadeGradient;
    UIView *_fadeFill; // Hides the gradient, whose colors wouldn't be animated
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _shade = [[YTMUGradientView alloc] init];
    _shade.layer.colors = @[(id)[UIColor colorWithWhite:0 alpha:0.55].CGColor, (id)[UIColor colorWithWhite:0 alpha:0].CGColor];
    _shade.alpha = 0;
    [self addSubview:_shade];

    _fade = [[UIView alloc] init];
    _fadeGradient = [[YTMUGradientView alloc] init];
    _fadeGradient.layer.colors = @[(id)[UIColor blackColor].CGColor, (id)[UIColor colorWithWhite:0 alpha:0].CGColor];
    _fadeGradient.layer.locations = @[@0.7, @1];
    _fadeFill = [[UIView alloc] init];
    _fadeFill.backgroundColor = [UIColor blackColor];
    [_fade addSubview:_fadeGradient];
    [_fade addSubview:_fadeFill];
    self.maskView = _fade;
    return self;
}

- (void)setCover:(UIImage *)cover {
    _cover = cover;
    self.image = cover ?: [UIImage systemImageNamed:@"music.note"];
    self.contentMode = cover ? UIViewContentModeScaleAspectFill : UIViewContentModeCenter;
}

- (void)setIsWide:(BOOL)isWide {
    _isWide = isWide;
    _shade.alpha = isWide ? 1 : 0;
    _fadeFill.alpha = isWide ? 0 : 1;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    _shade.frame = CGRectMake(0, 0, CGRectGetWidth(bounds), MIN(160, CGRectGetHeight(bounds)));
    _fade.frame = _fadeGradient.frame = _fadeFill.frame = bounds;
}

@end

// The wide cover is larger than its area
@interface YTMUCoverArea : UIView
@end

@implementation YTMUCoverArea

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    for (UIView *view in self.subviews) {
        if (!view.hidden && [view pointInside:[self convertPoint:point toView:view] withEvent:event]) return YES;
    }
    return NO;
}

@end

#pragma mark - Page

@interface YTMUOfflinePlayerPage () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) CAGradientLayer *gradient;
@property (nonatomic, strong) YTMUCoverView *coverView;
@property (nonatomic, strong) YTMUCoverView *otherCoverView; // Next to it, the one that a swipe leads to
@property (nonatomic, strong) YTMUOfflineSong *otherSong;
@property (nonatomic, strong) YTMUSongSwiper *songSwiper;
@property (nonatomic, strong) UIPanGestureRecognizer *songPan;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *squareCover;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *wideCover;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *artistLabel;
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UILabel *elapsedLabel;
@property (nonatomic, strong) YTMULyricsView *lyricsView;
@property (nonatomic, strong) UIButton *lyricsButton;
@property (nonatomic, strong) UIButton *vocalsButton;
@property (nonatomic, strong) YTMUVocalsView *vocalsView; // Above the panel, once it was opened
@property (nonatomic, strong) UIButton *queueButton; // A line at the bottom to pull up
@property (nonatomic) BOOL isPullingUp;
@property (nonatomic, copy) NSString *shownCaption;
@property (nonatomic, strong) UIButton *menuButton;
@property (nonatomic, strong) YTMULyricsLineView *captionView; // The current line of the lyrics
@property (nonatomic, strong) NSLayoutConstraint *captionHeight;
@property (nonatomic, strong) UILabel *durationLabel;
@property (nonatomic, strong) UIButton *shuffleButton;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UIButton *repeatButton;
@property (nonatomic, strong) YTMUOfflineSong *shownSong;
@property (nonatomic) BOOL hasCover;
@property (nonatomic, strong) UIStackView *info; // The names and the buttons next to them
@property (nonatomic, weak) UIView *miniPlayer; // Shrinks into it

// Only with Liquid Glass
@property (nonatomic, strong) UIImageView *backgroundView; // The cover, blurred
@property (nonatomic, strong) UIVisualEffectView *panel; // Only visible as glass above the lyrics
@property (nonatomic, strong) UIImageView *smallCoverView;
@property (nonatomic, strong) NSLayoutConstraint *playButtonSize;
@property (nonatomic, strong) NSNumber *panelShowsLyrics;
@end

static const CGFloat kPullDistance = 24;

static BOOL showsLyrics; // Stays for the next time the page is opened
static NSString *const kWideCoverKey = @"YTMUltimateOfflineWideCover";

@implementation YTMUOfflinePlayerPage

+ (void)presentFrom:(UIViewController *)viewController {
    if (viewController.presentedViewController || ![YTMUOfflinePlayer sharedInstance].currentSong) return;
    YTMUOfflinePlayerPage *page = [[self alloc] init];
    page.modalPresentationStyle = UIModalPresentationOverFullScreen; // Keeps the list visible while swiping down
    page.modalPresentationCapturesStatusBarAppearance = YES;
    page.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    page.miniPlayer = YTMUOfflineBar.view;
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

- (UIButton *)handleButton {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(44, 5)];
    UIImage *line = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor colorWithWhite:1.0 alpha:0.6] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 44, 5) cornerRadius:2.5] fill];
    }];
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    [button setImage:[line imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] forState:UIControlStateNormal];
    button.accessibilityLabel = LOC(@"UP_NEXT");
    [button addTarget:self action:@selector(showQueue) forControlEvents:UIControlEventTouchUpInside];
    [button.heightAnchor constraintEqualToConstant:32].active = YES;
    return button;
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

    BOOL isGlass = YTMUGlass.isEnabled;
    if (isGlass) {
        self.backgroundView = [[UIImageView alloc] initWithFrame:self.view.bounds];
        self.backgroundView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.backgroundView.contentMode = UIViewContentModeScaleAspectFill;
        self.backgroundView.clipsToBounds = YES;
        [self.view addSubview:self.backgroundView];
    }

    self.gradient = [CAGradientLayer layer];
    [self.view.layer addSublayer:self.gradient];

    UIColor *dimmed = [UIColor colorWithWhite:1.0 alpha:0.7];
    UIButton *closeButton = iconButton(@"chevron.down", 20, LOC(@"CLOSE"), self, @selector(close));
    self.menuButton = iconButton(@"ellipsis", 20, LOC(@"MORE"), nil, NULL);
    if (isGlass) {
        closeButton = [self glassButtonWithIcon:@"chevron.down" label:LOC(@"CLOSE") action:@selector(close)];
        self.menuButton = [self glassButtonWithIcon:@"ellipsis" label:LOC(@"MORE") action:NULL];
    }
    if (@available(iOS 14.0, *)) self.menuButton.showsMenuAsPrimaryAction = YES;
    UILabel *headerLabel = [self labelWithFont:[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold] color:[UIColor whiteColor]];
    headerLabel.text = LOC(@"DOWNLOADS");
    headerLabel.textAlignment = NSTextAlignmentCenter;

    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[closeButton, headerLabel, self.menuButton]];

    self.coverView = [[YTMUCoverView alloc] init];
    self.otherCoverView = [[YTMUCoverView alloc] init];
    UIView *coverArea = [[YTMUCoverArea alloc] init];
    for (YTMUCoverView *view in @[self.coverView, self.otherCoverView]) {
        view.tintColor = dimmed;
        view.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.1];
        view.layer.cornerRadius = isGlass ? 24 : 8;
        view.clipsToBounds = YES;
        view.translatesAutoresizingMaskIntoConstraints = NO;
        // Large covers must not make the page wider than the screen
        for (NSNumber *axis in @[@(UILayoutConstraintAxisHorizontal), @(UILayoutConstraintAxisVertical)]) {
            [view setContentCompressionResistancePriority:1 forAxis:axis.integerValue];
            [view setContentHuggingPriority:1 forAxis:axis.integerValue];
        }
        [coverArea addSubview:view];
    }
    self.coverView.userInteractionEnabled = YES;
    self.lyricsView = [[YTMULyricsView alloc] init];
    self.lyricsView.translatesAutoresizingMaskIntoConstraints = NO;
    [coverArea addSubview:self.lyricsView];

    self.titleLabel = [self labelWithFont:[UIFont systemFontOfSize:24 weight:UIFontWeightBold] color:[UIColor whiteColor]];
    self.titleLabel.numberOfLines = 2;
    self.artistLabel = [self labelWithFont:[UIFont systemFontOfSize:17] color:dimmed];

    self.lyricsButton = iconButton(@"quote.bubble", 20, LOC(@"LYRICS"), self, @selector(toggleLyrics));
    self.queueButton = [self handleButton];
    self.captionView = [[YTMULyricsLineView alloc] init];
    self.captionView.fontSize = 17;
    self.captionView.minimumFontSize = 9;
    self.captionView.color = [UIColor colorWithWhite:1.0 alpha:0.9];
    self.captionView.isAccessibilityElement = YES;
    self.captionHeight = [self.captionView.heightAnchor constraintEqualToConstant:22];
    self.captionHeight.active = YES;
    UIStackView *names = [[UIStackView alloc] initWithArrangedSubviews:@[self.titleLabel, self.artistLabel]];
    names.axis = UILayoutConstraintAxisVertical;
    names.spacing = 6;
    self.vocalsButton = iconButton(@"music.mic", 20, LOC(@"VOCALS"), self, @selector(toggleVocals));
    self.vocalsButton.hidden = !YTMUVocals.isAvailable;
    UIStackView *info = [[UIStackView alloc] initWithArrangedSubviews:@[names, self.vocalsButton, self.lyricsButton]];
    info.alignment = UIStackViewAlignmentCenter;
    info.spacing = 12;
    [info setCustomSpacing:0 afterView:self.vocalsButton];
    self.info = info;

    self.slider = [[UISlider alloc] init];
    self.slider.minimumTrackTintColor = [UIColor whiteColor];
    self.slider.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.25];
    if (!isGlass) [self.slider setThumbImage:[self thumbImage] forState:UIControlStateNormal]; // The system's one is glass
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

    // In line with the texts and the slider
    self.shuffleButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    self.repeatButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentTrailing;
    self.vocalsButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentTrailing;
    self.lyricsButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentTrailing;

    UIStackView *controls = [[UIStackView alloc] initWithArrangedSubviews:@[self.shuffleButton, previousButton, self.playButton, nextButton, self.repeatButton]];
    controls.distribution = UIStackViewDistributionEqualSpacing;
    controls.alignment = UIStackViewAlignmentCenter;

    for (UIButton *button in @[closeButton, self.menuButton, self.vocalsButton, self.lyricsButton, self.shuffleButton, previousButton, nextButton, self.repeatButton]) {
        [button.widthAnchor constraintEqualToConstant:44].active = YES;
        [button.heightAnchor constraintEqualToConstant:44].active = YES;
    }
    // Long titles must not make the page wider than the screen
    [self.titleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [self.artistLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    if (isGlass) {
        [self setUpGlassWithHeader:header coverArea:coverArea times:times controls:controls];
        [self setUpCoverInArea:coverArea];
        [self setUpGesturesAndRefresh];
        return;
    }

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[header, coverArea, self.captionView, info, self.slider, times, controls, self.queueButton]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 6;
    [stack setCustomSpacing:16 afterView:header];
    [stack setCustomSpacing:24 afterView:coverArea];
    [stack setCustomSpacing:10 afterView:self.captionView];
    [stack setCustomSpacing:20 afterView:info];
    [stack setCustomSpacing:0 afterView:self.slider];
    [stack setCustomSpacing:20 afterView:times];
    [self.view addSubview:stack];
    [stack sendSubviewToBack:coverArea]; // The wide cover is behind the header

    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [coverArea setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisVertical];

    UILayoutGuide *safeArea = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *stackWidth = [stack.widthAnchor constraintEqualToAnchor:safeArea.widthAnchor constant:-48];
    stackWidth.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:safeArea.topAnchor constant:8],
        [stack.bottomAnchor constraintEqualToAnchor:safeArea.bottomAnchor constant:-4],
        [stack.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:500],
        [stack.widthAnchor constraintLessThanOrEqualToAnchor:safeArea.widthAnchor constant:-48],
        stackWidth,

        [self.lyricsView.topAnchor constraintEqualToAnchor:coverArea.topAnchor],
        [self.lyricsView.bottomAnchor constraintEqualToAnchor:coverArea.bottomAnchor],
        [self.lyricsView.leadingAnchor constraintEqualToAnchor:coverArea.leadingAnchor],
        [self.lyricsView.trailingAnchor constraintEqualToAnchor:coverArea.trailingAnchor],

        [self.playButton.widthAnchor constraintEqualToConstant:72],
        [self.playButton.heightAnchor constraintEqualToConstant:72]
    ]];
    [self setUpCoverInArea:coverArea];
    [self setUpGesturesAndRefresh];
}

- (void)setUpCoverInArea:(UIView *)coverArea {
    UIView *cover = self.coverView;
    NSLayoutConstraint *width = [cover.widthAnchor constraintEqualToAnchor:coverArea.widthAnchor];
    width.priority = UILayoutPriorityDefaultHigh;
    self.squareCover = @[
        width,
        [cover.widthAnchor constraintLessThanOrEqualToAnchor:coverArea.widthAnchor],
        [cover.heightAnchor constraintEqualToAnchor:cover.widthAnchor],
        [cover.heightAnchor constraintLessThanOrEqualToAnchor:coverArea.heightAnchor],
        [cover.centerXAnchor constraintEqualToAnchor:coverArea.centerXAnchor],
        [cover.centerYAnchor constraintEqualToAnchor:coverArea.centerYAnchor]
    ];
    self.wideCover = @[
        [cover.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [cover.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [cover.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [cover.bottomAnchor constraintEqualToAnchor:self.info.topAnchor]
    ];
    [NSLayoutConstraint activateConstraints:self.squareCover];
    [NSLayoutConstraint activateConstraints:@[
        [self.otherCoverView.topAnchor constraintEqualToAnchor:cover.topAnchor],
        [self.otherCoverView.bottomAnchor constraintEqualToAnchor:cover.bottomAnchor],
        [self.otherCoverView.leadingAnchor constraintEqualToAnchor:cover.leadingAnchor],
        [self.otherCoverView.trailingAnchor constraintEqualToAnchor:cover.trailingAnchor]
    ]];
}

- (void)updateCoverAnimated:(BOOL)isAnimated {
    BOOL isWide = self.hasCover && [[NSUserDefaults standardUserDefaults] boolForKey:kWideCoverKey];
    if (self.coverView.isWide == isWide) return;

    void (^changes)(void) = ^{
        [NSLayoutConstraint deactivateConstraints:isWide ? self.squareCover : self.wideCover];
        [NSLayoutConstraint activateConstraints:isWide ? self.wideCover : self.squareCover];
        for (YTMUCoverView *view in @[self.coverView, self.otherCoverView]) {
            view.isWide = isWide;
            view.layer.cornerRadius = isWide ? 0 : YTMUGlass.isEnabled ? 24 : 8;
        }
        [self.view layoutIfNeeded];
    };
    if (isAnimated) {
        [self.view layoutIfNeeded];
        [UIView animateWithDuration:0.4 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:changes completion:nil];
    } else {
        changes();
    }
}

- (void)toggleCover {
    if (!self.hasCover || self.songSwiper.isChangingSong) return;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:![defaults boolForKey:kWideCoverKey] forKey:kWideCoverKey];
    [self updateCoverAnimated:YES];
}

- (void)setUpGesturesAndRefresh {
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(didPan:)];
    pan.delegate = self;
    [self.view addGestureRecognizer:pan];
    // Which only begins if the lyrics can't be scrolled any further
    [self.lyricsView.scrollView.panGestureRecognizer requireGestureRecognizerToFail:pan];

    self.songSwiper = [[YTMUSongSwiper alloc] initWithView:self.coverView otherView:self.otherCoverView];
    __weak YTMUOfflinePlayerPage *weakSelf = self;
    self.songSwiper.width = ^CGFloat {
        return CGRectGetWidth(weakSelf.view.bounds);
    };
    self.songSwiper.showOtherSong = ^(YTMUOfflineSong *song) {
        if (weakSelf.otherSong == song) return;
        weakSelf.otherSong = song;
        [weakSelf.otherCoverView setCover:[song loadCover]];
    };
    self.songSwiper.didChangeSong = ^{
        [weakSelf refresh];
    };
    self.songPan = [[UIPanGestureRecognizer alloc] initWithTarget:self.songSwiper action:@selector(didPan:)];
    self.songPan.delegate = self;
    [self.coverView addGestureRecognizer:self.songPan];
    [self.coverView addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleCover)]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:YTMUOfflinePlayerDidChange object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshTime) name:YTMUOfflinePlayerDidProgress object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshCaption) name:YTMUNowLyricsDidChange object:nil];
    [self updateMenu];
    [self refresh];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.gradient.frame = self.view.bounds;
    // The lyrics continue below the panel
    if (self.panel) self.lyricsView.bottomInset = CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(self.panel.frame);
}

#pragma mark - Liquid Glass

- (UIButton *)glassButtonWithIcon:(NSString *)icon label:(NSString *)label action:(SEL)action {
    UIButton *button = [YTMUGlass buttonWithTitle:nil icon:icon size:17 isProminent:NO];
    button.accessibilityLabel = label;
    if (action) [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)setUpGlassWithHeader:(UIStackView *)header coverArea:(UIView *)coverArea times:(UIStackView *)times controls:(UIStackView *)controls {
    self.smallCoverView = [[UIImageView alloc] init];
    self.smallCoverView.contentMode = UIViewContentModeScaleAspectFill;
    self.smallCoverView.tintColor = [UIColor lightGrayColor];
    self.smallCoverView.layer.cornerRadius = 10;
    self.smallCoverView.clipsToBounds = YES;
    [self.info insertArrangedSubview:self.smallCoverView atIndex:0];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.captionView, self.info, self.slider, times, controls, self.queueButton]];
    stack.axis = UILayoutConstraintAxisVertical;
    [stack setCustomSpacing:10 afterView:self.captionView];
    [stack setCustomSpacing:14 afterView:self.info];
    [stack setCustomSpacing:8 afterView:times];
    [stack setCustomSpacing:14 afterView:controls];

    self.panel = [YTMUGlass viewWithRadius:34];
    self.panel.effect = nil;
    [self.panel.contentView addSubview:stack];

    [self.lyricsView useGlass];
    [self.lyricsView removeFromSuperview];
    for (UIView *view in @[coverArea, self.lyricsView, self.panel, header]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:view];
    }
    stack.translatesAutoresizingMaskIntoConstraints = NO;

    UILayoutGuide *safeArea = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *panelWidth = [self.panel.widthAnchor constraintEqualToAnchor:safeArea.widthAnchor constant:-24];
    panelWidth.priority = UILayoutPriorityDefaultHigh;
    self.playButtonSize = [self.playButton.heightAnchor constraintEqualToConstant:72];
    UIView *content = self.panel.contentView;

    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:safeArea.topAnchor constant:8],
        [header.leadingAnchor constraintEqualToAnchor:safeArea.leadingAnchor constant:20],
        [header.trailingAnchor constraintEqualToAnchor:safeArea.trailingAnchor constant:-20],

        [coverArea.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:16],
        [coverArea.bottomAnchor constraintEqualToAnchor:self.panel.topAnchor constant:-8],
        [coverArea.leadingAnchor constraintEqualToAnchor:self.panel.leadingAnchor constant:14],
        [coverArea.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-14],

        [self.lyricsView.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:4],
        [self.lyricsView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.lyricsView.leadingAnchor constraintEqualToAnchor:self.panel.leadingAnchor],
        [self.lyricsView.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor],

        panelWidth,
        [self.panel.widthAnchor constraintLessThanOrEqualToConstant:528],
        [self.panel.widthAnchor constraintLessThanOrEqualToAnchor:safeArea.widthAnchor constant:-24],
        [self.panel.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [self.panel.bottomAnchor constraintEqualToAnchor:safeArea.bottomAnchor],

        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:14],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-2],
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:18],
        [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-18],

        [self.smallCoverView.widthAnchor constraintEqualToConstant:44],
        [self.smallCoverView.heightAnchor constraintEqualToConstant:44],
        [self.playButton.widthAnchor constraintEqualToAnchor:self.playButton.heightAnchor],
        self.playButtonSize
    ]];
}

// Smaller above the lyrics
- (void)updatePanel {
    if (!self.panel || (self.panelShowsLyrics && self.panelShowsLyrics.boolValue == showsLyrics)) return;
    BOOL isAnimated = self.panelShowsLyrics != nil && self.view.window;
    self.panelShowsLyrics = @(showsLyrics);

    self.smallCoverView.hidden = !showsLyrics;
    self.playButtonSize.constant = showsLyrics ? 52 : 72;
    self.playButton.layer.cornerRadius = self.playButtonSize.constant / 2;
    self.titleLabel.font = [UIFont systemFontOfSize:showsLyrics ? 17 : 24 weight:showsLyrics ? UIFontWeightSemibold : UIFontWeightBold];
    self.titleLabel.numberOfLines = showsLyrics ? 1 : 2;
    self.artistLabel.font = [UIFont systemFontOfSize:showsLyrics ? 14 : 17];

    void (^changes)(void) = ^{
        self.panel.effect = showsLyrics ? [YTMUGlass effect] : nil;
        [self.view layoutIfNeeded];
    };
    if (isAnimated) {
        [UIView animateWithDuration:0.3 animations:changes];
    } else {
        changes();
    }
}

#pragma mark -

- (void)refresh {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    YTMUOfflineSong *song = player.currentSong;
    if (!song) {
        [self close];
        return;
    }

    if (song != self.shownSong || !self.hasCover) {
        // Already loaded after a swipe
        UIImage *cover = song == self.otherSong && self.otherCoverView.cover ? self.otherCoverView.cover : [song loadCover];
        self.hasCover = cover != nil;
        [self.coverView setCover:cover];
        if (self.shownSong && self.view.window) {
            for (UIView *view in @[self.titleLabel, self.artistLabel, self.backgroundView ?: self.titleLabel]) {
                CATransition *transition = [CATransition animation]; // A fade
                transition.duration = 0.25;
                [view.layer addAnimation:transition forKey:@"YTMUSong"];
            }
        }
        self.smallCoverView.image = self.coverView.image;
        self.smallCoverView.contentMode = self.coverView.contentMode;
        self.backgroundView.image = [YTMUGlass blurredCover:cover];
        if (self.backgroundView.image) {
            // Dark enough for white text on any cover
            self.gradient.colors = @[(id)[UIColor colorWithWhite:0 alpha:0.4].CGColor, (id)[UIColor colorWithWhite:0 alpha:0.4].CGColor, (id)[UIColor colorWithWhite:0 alpha:0.7].CGColor];
        } else {
            self.gradient.colors = @[(id)backgroundColor(cover).CGColor, (id)[UIColor blackColor].CGColor];
        }
        self.shownSong = song;
    }

    self.titleLabel.text = song.title;
    self.artistLabel.text = song.artist;

    [self.playButton setImage:[UIImage systemImageNamed:player.isPlaying ? @"pause.fill" : @"play.fill"] forState:UIControlStateNormal];
    self.playButton.accessibilityLabel = player.isPlaying ? LOC(@"PAUSE") : LOC(@"PLAY");

    [self updatePanel];
    [self updateCoverAnimated:self.view.window != nil];

    // Only looks for lyrics once they are shown
    self.coverView.hidden = showsLyrics;
    self.lyricsView.hidden = !showsLyrics;
    if (showsLyrics) self.lyricsView.song = song;
    self.lyricsButton.alpha = showsLyrics ? 1.0 : 0.4;
    self.lyricsButton.accessibilityTraits = UIAccessibilityTraitButton | (showsLyrics ? UIAccessibilityTraitSelected : 0);

    [self refreshVocals];

    [self.shuffleButton setImage:[YTMUPlayerIcons shuffleIconActive:player.isShuffled] forState:UIControlStateNormal];
    self.shuffleButton.tintColor = player.isShuffled ? YTMUPlayerIcons.activeColor : [UIColor whiteColor];
    self.shuffleButton.accessibilityTraits = UIAccessibilityTraitButton | (player.isShuffled ? UIAccessibilityTraitSelected : 0);
    BOOL repeats = player.repeatMode != YTMUOfflineRepeatOff;
    [self.repeatButton setImage:[YTMUPlayerIcons repeatIconActive:repeats isOne:player.repeatMode == YTMUOfflineRepeatOne] forState:UIControlStateNormal];
    self.repeatButton.tintColor = repeats ? YTMUPlayerIcons.activeColor : [UIColor whiteColor];
    self.repeatButton.accessibilityTraits = UIAccessibilityTraitButton | (repeats ? UIAccessibilityTraitSelected : 0);

    [self refreshCaption];
    [self refreshTime];
}

- (void)refreshCaption {
    self.captionView.hidden = showsLyrics || ![YTMUNowLyrics isOn:YTMULyricsInPlayer] || !YTMUNowLyrics.isAvailable;
    if (self.captionView.hidden) return;

    // The same for all lines, so that nothing else moves
    self.captionHeight.constant = [self.captionView rowHeightWithFurigana:YTMUNowLyrics.showsFurigana romaji:YTMUNowLyrics.showsRomaji] + 1;
    NSString *state = [NSString stringWithFormat:@"%@\n%@\n%d", YTMUNowLyrics.line, YTMUNowLyrics.romaji, YTMUNowLyrics.showsFurigana];
    if ([state isEqualToString:self.shownCaption]) return;
    self.shownCaption = state;
    self.captionView.accessibilityLabel = YTMUNowLyrics.line;
    [UIView transitionWithView:self.captionView duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
        [YTMUNowLyrics setUpLineView:self.captionView];
    } completion:nil];
}

- (void)updateMenu {
    if (@available(iOS 14.0, *)) {
        NSArray *titles = @[LOC(@"LYRICS_IN_PLAYER"), LOC(@"LYRICS_IN_PIP")]; // Same order as YTMULyricsOption
        NSArray *subtitles = @[LOC(@"LYRICS_IN_PLAYER_DESC"), LOC(@"LYRICS_IN_PIP_DESC")];
        NSArray *icons = @[@"text.bubble", @"pip.enter"];

        __weak YTMUOfflinePlayerPage *weakSelf = self;
        NSMutableArray<UIAction *> *actions = [NSMutableArray array];
        for (NSUInteger i = 0; i < titles.count; i++) {
            BOOL isOn = [YTMUNowLyrics isOn:i];
            UIAction *action = [UIAction actionWithTitle:titles[i] image:[UIImage systemImageNamed:icons[i]] identifier:nil handler:^(UIAction *sender) {
                [YTMUNowLyrics setOption:i isOn:!isOn];
                if (i == YTMULyricsInPictureInPicture && !isOn) [YTMULyricsPicture open];
                [weakSelf updateMenu];
            }];
            action.state = isOn ? UIMenuElementStateOn : UIMenuElementStateOff;
            if (@available(iOS 15.0, *)) action.subtitle = subtitles[i];
            [actions addObject:action];
        }
        self.menuButton.menu = [UIMenu menuWithTitle:LOC(@"LYRICS") children:actions];
    }
}

- (void)refreshVocals {
    BOOL isOn = YTMUVocals.isOn;
    self.vocalsButton.tintColor = isOn ? YTMUPlayerIcons.activeColor : [UIColor whiteColor];
    self.vocalsButton.alpha = isOn || (self.vocalsView && !self.vocalsView.hidden) ? 1.0 : 0.4;
    self.vocalsButton.accessibilityTraits = UIAccessibilityTraitButton | (isOn ? UIAccessibilityTraitSelected : 0);
}

- (void)refreshTime {
    [self.lyricsView refreshTime];
    if (!self.vocalsView.hidden) [self.vocalsView refresh];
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

- (void)toggleVocals {
    if (!self.vocalsView) {
        self.vocalsView = [[YTMUVocalsView alloc] init];
        self.vocalsView.hidden = YES;
        __weak YTMUOfflinePlayerPage *weakSelf = self;
        self.vocalsView.didChange = ^{
            [weakSelf refreshVocals];
        };
        self.vocalsView.didTapOutside = ^{
            [weakSelf toggleVocals];
        };
        self.vocalsView.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:self.vocalsView];
        UIView *below = self.panel ?: self.info;
        [NSLayoutConstraint activateConstraints:@[
            [self.vocalsView.leadingAnchor constraintEqualToAnchor:below.leadingAnchor],
            [self.vocalsView.trailingAnchor constraintEqualToAnchor:below.trailingAnchor],
            [self.vocalsView.bottomAnchor constraintEqualToAnchor:below.topAnchor constant:-8]
        ]];
        [self.view layoutIfNeeded];
    }

    BOOL isShown = self.vocalsView.hidden;
    if (isShown) [self.vocalsView refresh];
    [UIView transitionWithView:self.vocalsView duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
        self.vocalsView.hidden = !isShown;
    } completion:nil];
    [self refreshVocals];
}

- (void)showQueue {
    if (self.presentedViewController) return;
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:[[YTMUOfflineQueuePage alloc] initWithStyle:UITableViewStylePlain]];
    navigation.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    // Half of the screen, dragging it or its list up makes it large
    if (@available(iOS 15.0, *)) {
        UISheetPresentationController *sheet = navigation.sheetPresentationController;
        sheet.detents = @[[UISheetPresentationControllerDetent mediumDetent], [UISheetPresentationControllerDetent largeDetent]];
        sheet.prefersGrabberVisible = YES;
    }
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)close {
    UIView *superview = self.view.superview;
    UIView *miniPlayer = self.miniPlayer;
    if (!superview || !miniPlayer.window || miniPlayer.hidden) {
        [self.presentingViewController dismissViewControllerAnimated:YES completion:nil];
        return;
    }

    // Its top goes to where the mini player is, which appears as the page disappears
    CGRect target = [miniPlayer convertRect:miniPlayer.bounds toView:superview];
    CGFloat scale = CGRectGetWidth(target) / CGRectGetWidth(self.view.bounds);
    CGFloat x = CGRectGetMidX(target) - self.view.center.x;
    CGFloat y = CGRectGetMinY(target) + CGRectGetHeight(self.view.bounds) * scale / 2 - self.view.center.y;
    self.view.userInteractionEnabled = NO;
    self.view.clipsToBounds = YES;
    [UIView animateWithDuration:0.32 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.view.transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(x, y), scale, scale);
        self.view.layer.cornerRadius = 30;
    } completion:^(BOOL finished) {
        [self.presentingViewController dismissViewControllerAnimated:NO completion:nil];
    }];
    [UIView animateWithDuration:0.17 delay:0.15 options:UIViewAnimationOptionCurveLinear animations:^{
        self.view.alpha = 0;
    } completion:nil];
}

#pragma mark - Swiping down, or up for the queue

- (BOOL)gestureRecognizerShouldBegin:(UIPanGestureRecognizer *)pan {
    CGPoint velocity = [pan velocityInView:self.view];
    if (pan == self.songPan) return !self.songSwiper.isChangingSong && fabs(velocity.x) > fabs(velocity.y);
    BOOL isOnSlider = CGRectContainsPoint(CGRectInset(self.slider.bounds, 0, -10), [pan locationInView:self.slider]);
    BOOL isOnLyrics = !self.lyricsView.hidden && !self.lyricsView.isAtTop && CGRectContainsPoint(self.lyricsView.bounds, [pan locationInView:self.lyricsView]);
    if (self.panel && CGRectContainsPoint(self.panel.bounds, [pan locationInView:self.panel])) isOnLyrics = NO;
    if (velocity.y < 0 && !self.lyricsView.hidden && CGRectContainsPoint(self.lyricsView.bounds, [pan locationInView:self.lyricsView])) {
        isOnLyrics = !self.panel || !CGRectContainsPoint(self.panel.bounds, [pan locationInView:self.panel]);
    }
    BOOL isOnVocals = self.vocalsView && !self.vocalsView.hidden && CGRectContainsPoint(self.vocalsView.bounds, [pan locationInView:self.vocalsView]);
    return !isOnSlider && !isOnVocals && !isOnLyrics && fabs(velocity.y) > fabs(velocity.x);
}

- (void)didPan:(UIPanGestureRecognizer *)pan {
    CGFloat distance = MAX(0, [pan translationInView:self.view].y);

    if (pan.state == UIGestureRecognizerStateBegan) self.isPullingUp = [pan velocityInView:self.view].y < 0;
    if (self.isPullingUp) {
        if (pan.state == UIGestureRecognizerStateChanged && [pan translationInView:self.view].y < -kPullDistance) {
            self.isPullingUp = NO;
            pan.enabled = NO; // The rest of the movement is not for the page
            pan.enabled = YES;
            [self showQueue];
        }
        return;
    }

    if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat scale = 1 - 0.08 * MIN(distance / 400, 1);
        self.view.transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(0, distance), scale, scale);
        self.view.layer.cornerRadius = MIN(distance / 3, 40);
        self.view.clipsToBounds = YES;
    } else if (pan.state == UIGestureRecognizerStateEnded && (distance > 150 || [pan velocityInView:self.view].y > 1000)) {
        [self close];
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        [UIView animateWithDuration:0.25 animations:^{
            self.view.transform = CGAffineTransformIdentity;
            self.view.layer.cornerRadius = 0;
        }];
    }
}

@end

#pragma mark - Mini player

// The cover and names of a song
@interface YTMUOfflineMiniSongView : UIStackView
@property (nonatomic, strong) YTMUOfflineSong *song;
@end

@implementation YTMUOfflineMiniSongView {
    UIImageView *_coverView;
    UILabel *_titleLabel;
    UILabel *_artistLabel;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    BOOL isGlass = YTMUGlass.isEnabled;

    _coverView = [[UIImageView alloc] init];
    _coverView.contentMode = UIViewContentModeScaleAspectFill;
    _coverView.tintColor = [UIColor lightGrayColor];
    _coverView.layer.cornerRadius = isGlass ? kGlassCoverRadius : 4;
    _coverView.clipsToBounds = YES;
    CGFloat coverSize = isGlass ? kGlassCoverSize : 44;
    [_coverView.widthAnchor constraintEqualToConstant:coverSize].active = YES;
    [_coverView.heightAnchor constraintEqualToConstant:coverSize].active = YES;

    _titleLabel = [[UILabel alloc] init];
    _titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    _titleLabel.textColor = [UIColor whiteColor];
    _artistLabel = [[UILabel alloc] init];
    _artistLabel.font = [UIFont systemFontOfSize:13];
    _artistLabel.textColor = [UIColor lightGrayColor];
    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[_titleLabel, _artistLabel]];
    labels.axis = UILayoutConstraintAxisVertical;
    labels.spacing = 2;

    [self addArrangedSubview:_coverView];
    [self addArrangedSubview:labels];
    self.alignment = UIStackViewAlignmentCenter;
    self.spacing = isGlass ? kGlassTitleSpacing : 12;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    return self;
}

- (void)setSong:(YTMUOfflineSong *)song {
    if (song != _song) _coverView.image = song ? [song loadCover] ?: [UIImage systemImageNamed:@"music.note"] : nil;
    _song = song;
    _titleLabel.text = song.title;
    _artistLabel.text = song.artist;
}

@end

@interface YTMUOfflineMiniPlayer () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIView *songArea;
@property (nonatomic, strong) YTMUOfflineMiniSongView *songView; // Moves with the finger
@property (nonatomic, strong) YTMUOfflineMiniSongView *otherSongView; // Next to it, the one that a swipe leads to
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UIProgressView *progressView;
@property (nonatomic, strong) YTMUSongSwiper *songSwiper;
@property (nonatomic) BOOL isSwipingUp;
@end

@implementation YTMUOfflineMiniPlayer

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;

    BOOL isGlass = YTMUGlass.isEnabled;
    UIView *contentView = self;
    if (isGlass) {
        UIVisualEffectView *glass = [YTMUGlass viewWithRadius:0];
        glass.translatesAutoresizingMaskIntoConstraints = YES;
        glass.frame = self.bounds;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:glass];
        contentView = glass.contentView;
    } else {
        self.backgroundColor = [UIColor colorWithWhite:0.13 alpha:1.0];
    }
    self.hidden = YES;

    self.playButton = iconButton(@"play.fill", 22, LOC(@"PLAY"), self, @selector(togglePlaying));
    UIButton *nextButton = iconButton(@"forward.end.fill", 20, LOC(@"NEXT"), self, @selector(playNext));

    // Up to the rounded edge, where the songs disappear
    UIView *songArea = [[UIView alloc] init];
    songArea.clipsToBounds = YES;
    [songArea setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    self.songArea = songArea;
    self.songView = [[YTMUOfflineMiniSongView alloc] init];
    self.otherSongView = [[YTMUOfflineMiniSongView alloc] init];
    self.songSwiper = [[YTMUSongSwiper alloc] initWithView:self.songView otherView:self.otherSongView];
    __weak YTMUOfflineMiniPlayer *weakSelf = self;
    self.songSwiper.width = ^CGFloat {
        return CGRectGetWidth(weakSelf.songArea.bounds);
    };
    self.songSwiper.showOtherSong = ^(YTMUOfflineSong *song) {
        weakSelf.otherSongView.song = song;
    };
    self.songSwiper.didChangeSong = ^{
        [weakSelf refresh];
    };
    for (UIView *view in @[self.songView, self.otherSongView]) {
        [songArea addSubview:view];
        [NSLayoutConstraint activateConstraints:@[
            [view.leadingAnchor constraintEqualToAnchor:songArea.leadingAnchor constant:isGlass ? kGlassCoverInset : 12],
            [view.trailingAnchor constraintEqualToAnchor:songArea.trailingAnchor],
            [view.centerYAnchor constraintEqualToAnchor:songArea.centerYAnchor]
        ]];
    }

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[songArea, self.playButton, nextButton]];
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [contentView addSubview:stack];

    self.progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleBar];
    self.progressView.progressTintColor = [UIColor whiteColor];
    self.progressView.trackTintColor = [UIColor colorWithWhite:1.0 alpha:0.2];
    self.progressView.translatesAutoresizingMaskIntoConstraints = NO;
    [contentView addSubview:self.progressView];

    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
        [stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [songArea.heightAnchor constraintEqualToAnchor:self.heightAnchor],
        [self.playButton.widthAnchor constraintEqualToConstant:44],
        [self.playButton.heightAnchor constraintEqualToConstant:44],
        [nextButton.widthAnchor constraintEqualToConstant:44],
        [nextButton.heightAnchor constraintEqualToConstant:44],
        isGlass ? [self.progressView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-3] : [self.progressView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [self.progressView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:isGlass ? 28 : 0],
        [self.progressView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:isGlass ? -28 : 0]
    ]];

    [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openPage)]];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(didPan:)];
    pan.delegate = self;
    [self addGestureRecognizer:pan];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:YTMUOfflinePlayerDidChange object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshTime) name:YTMUOfflinePlayerDidProgress object:nil];
    [self refresh];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!YTMUGlass.isEnabled) return;
    BOOL isRTL = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    self.songArea.layer.cornerRadius = CGRectGetHeight(self.bounds) / 2;
    self.songArea.layer.maskedCorners = isRTL ? kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner : kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner;
}

- (void)refresh {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    YTMUOfflineSong *song = player.currentSong;
    self.hidden = !player.isActive || !song;
    if (self.hidden) return;

    self.songView.song = song;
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

#pragma mark - Swiping

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (![recognizer isKindOfClass:[UIPanGestureRecognizer class]]) return [super gestureRecognizerShouldBegin:recognizer];
    if (self.songSwiper.isChangingSong) return NO;
    CGPoint velocity = [(UIPanGestureRecognizer *)recognizer velocityInView:self];
    return fabs(velocity.x) > fabs(velocity.y) || velocity.y < 0;
}

// Left and right for another song, up for the page
- (void)didPan:(UIPanGestureRecognizer *)pan {
    CGPoint distance = [pan translationInView:self];
    CGPoint velocity = [pan velocityInView:self];

    if (pan.state == UIGestureRecognizerStateBegan) {
        self.isSwipingUp = fabs(velocity.y) >= fabs(velocity.x);
    } else if (self.isSwipingUp) {
        if (pan.state == UIGestureRecognizerStateEnded && (distance.y < -30 || velocity.y < -500)) [self openPage];
    } else {
        [self.songSwiper didPan:pan];
    }
}

- (void)openPage {
    for (UIResponder *responder = self.nextResponder; responder; responder = responder.nextResponder) {
        if (![responder isKindOfClass:[UIViewController class]]) continue;
        [YTMUOfflinePlayerPage presentFrom:(UIViewController *)responder];
        return;
    }
}

@end
