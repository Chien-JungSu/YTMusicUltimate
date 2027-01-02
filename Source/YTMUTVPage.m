#import "YTMUTVPage.h"
#import "YTMUAutoDownloader.h"
#import "YTMUGlass.h"
#import "YTMUKTVControls.h"
#import "YTMULyrics.h"
#import "YTMULyricsLineView.h"
#import "YTMUNowLyrics.h"
#import "YTMUOfflinePlayer.h"
#import "YTMUPlayerIcons.h"
#import "YTMUVocals.h"
#import "Headers/Localization.h"

// All sizes are for a screen of 1920 x 1080
static const CGFloat kWidth = 1920;
static const CGFloat kHeight = 1080;
static const CGFloat kCoverSize = 600;
static const CGFloat kLeft = 110;
static const CGFloat kListLeft = 830;
static const CGFloat kListWidth = 980;
static const CGFloat kLineSize = 62; // Of the current line
static const CGFloat kOtherScale = 0.8;
static const CGFloat kLineSpacing = 46;
static const NSUInteger kQueueLength = 8;
static const NSTimeInterval kLyricsTime = 3; // Those of the next song may still be loading
// The phone sends each new picture to the TV over the Wi-Fi, together with the sound
static const UIViewAnimationOptions kFrameRate = UIViewAnimationOptionPreferredFramesPerSecond30;

static UILabel *newLabel(CGFloat size, UIFontWeight weight, CGFloat alpha) {
    UILabel *label = [[UILabel alloc] init];
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = [UIColor colorWithWhite:1 alpha:alpha];
    return label;
}

static UIView *newCard(CGFloat radius, UIColor *color) {
    UIView *view = [[UIView alloc] init];
    view.backgroundColor = color;
    view.layer.cornerRadius = radius;
    view.layer.cornerCurve = kCACornerCurveContinuous;
    return view;
}

static void setTextScale(UIView *view, CGFloat scale) {
    if ([view isKindOfClass:[UILabel class]]) view.contentScaleFactor = scale;
    for (UIView *subview in view.subviews) setTextScale(subview, scale);
}

#pragma mark - Lyrics

@interface YTMUTVLyricsView : UIView
@property (nonatomic, strong) YTMULyrics *lyrics;
@property (nonatomic) NSInteger line; // -1 before the first one
@property (nonatomic) CGFloat textScale; // Pixels of each point
@end

@implementation YTMUTVLyricsView {
    UIView *_content; // Moves with the song
    CAGradientLayer *_fade;
    NSMutableDictionary<NSNumber *, YTMULyricsLineView *> *_views; // Only those around the current line
    NSMutableDictionary<NSNumber *, NSNumber *> *_heights;
    NSArray<NSNumber *> *_lines; // Without repeated pauses
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _line = -1;
    _textScale = 1;
    _views = [NSMutableDictionary dictionary];
    _heights = [NSMutableDictionary dictionary];
    _content = [[UIView alloc] init];
    [self addSubview:_content];
    _fade = [CAGradientLayer layer];
    _fade.colors = @[(id)[UIColor clearColor].CGColor, (id)[UIColor blackColor].CGColor, (id)[UIColor blackColor].CGColor, (id)[UIColor clearColor].CGColor];
    _fade.locations = @[@0, @0.16, @0.84, @1];
    self.layer.mask = _fade;
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _fade.frame = self.bounds;
}

- (void)setTextScale:(CGFloat)textScale {
    _textScale = textScale;
    for (YTMULyricsLineView *view in _views.allValues) view.contentScaleFactor = textScale;
}

- (void)setLyrics:(YTMULyrics *)lyrics {
    _lyrics = lyrics;
    _line = -1;
    [_views.allValues makeObjectsPerformSelector:@selector(removeFromSuperview)];
    [_views removeAllObjects];
    [_heights removeAllObjects];
    NSMutableArray<NSNumber *> *lines = [NSMutableArray array];
    BOOL wasPause = NO;
    for (NSUInteger i = 0; i < lyrics.lines.count; i++) {
        BOOL isPause = [YTMUNowLyrics isPauseAtLine:i];
        if (!isPause || !wasPause) [lines addObject:@(i)];
        wasPause = isPause;
    }
    _lines = lines;
    [self moveAnimated:NO];
}

- (void)setLine:(NSInteger)line {
    if (line == _line) return;
    BOOL isNear = labs(line - _line) < 4;
    _line = line;
    [self moveAnimated:isNear];
}

// Of the current line in _lines, or of the pause before it
- (NSInteger)currentRow {
    NSInteger row = -1;
    for (NSUInteger i = 0; i < _lines.count && _lines[i].integerValue <= _line; i++) row = i;
    return row;
}

- (YTMULyricsLineView *)viewOfRow:(NSInteger)row {
    YTMULyricsLineView *view = _views[@(row)];
    if (view) return view;
    view = [[YTMULyricsLineView alloc] init];
    view.fontSize = kLineSize;
    view.contentScaleFactor = self.textScale;
    [YTMUNowLyrics setUpLineView:view line:_lines[row].integerValue];
    CGFloat width = CGRectGetWidth(self.bounds), height = ceil([view heightForWidth:width]);
    view.layer.anchorPoint = CGPointMake(0, 0.5);
    view.bounds = CGRectMake(0, 0, width, height);
    view.alpha = 0;
    view.transform = CGAffineTransformMakeScale(kOtherScale, kOtherScale);
    [_content addSubview:view];
    _views[@(row)] = view;
    _heights[@(row)] = @(height);
    return view;
}

- (CGFloat)spaceOfRow:(NSInteger)row {
    [self viewOfRow:row];
    return _heights[@(row)].doubleValue * kOtherScale + kLineSpacing;
}

// The current line is always at the same height, the others are placed from there
- (void)moveAnimated:(BOOL)isAnimated {
    CGFloat height = CGRectGetHeight(self.bounds);
    if (_lines.count == 0 || height <= 0) return;
    NSInteger current = [self currentRow], middle = MAX(0, current);
    CGFloat center = height * 0.45;

    NSMutableDictionary<NSNumber *, NSNumber *> *centers = [NSMutableDictionary dictionary];
    CGFloat y = center;
    centers[@(middle)] = @(y);
    CGFloat space = [self spaceOfRow:middle];
    for (NSInteger row = middle + 1; row < (NSInteger)_lines.count && y < height; row++) {
        CGFloat next = [self spaceOfRow:row];
        y += (space + next) / 2;
        space = next;
        centers[@(row)] = @(y);
    }
    y = center;
    space = [self spaceOfRow:middle];
    for (NSInteger row = middle - 1; row >= 0 && y > 0; row--) {
        CGFloat next = [self spaceOfRow:row];
        y -= (space + next) / 2;
        space = next;
        centers[@(row)] = @(y);
    }

    // Lines that just came in start where they would have been before
    NSNumber *anchor;
    CGFloat shift = 0;
    for (NSNumber *row in centers) {
        if (_views[row].alpha > 0 && (!anchor || labs(row.integerValue - middle) < labs(anchor.integerValue - middle))) anchor = row;
    }
    if (anchor) shift = _views[anchor].center.y - centers[anchor].doubleValue;
    for (NSNumber *row in centers) {
        if (_views[row].alpha == 0) _views[row].center = CGPointMake(0, centers[row].doubleValue + shift);
    }

    void (^change)(void) = ^{
        for (NSNumber *row in self->_views) {
            YTMULyricsLineView *view = self->_views[row];
            NSNumber *newCenter = centers[row];
            NSInteger distance = row.integerValue - current;
            view.alpha = !newCenter ? 0 : distance == 0 ? 1 : distance < 0 ? 0.55 : 0.35;
            view.transform = distance == 0 ? CGAffineTransformIdentity : CGAffineTransformMakeScale(kOtherScale, kOtherScale);
            if (newCenter) view.center = CGPointMake(0, newCenter.doubleValue);
        }
    };
    if (isAnimated) [UIView animateWithDuration:0.55 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | kFrameRate animations:change completion:nil];
    else [UIView performWithoutAnimation:change];

    for (NSNumber *row in _views.allKeys) {
        if (labs(row.integerValue - middle) < 12) continue;
        [_views[row] removeFromSuperview];
        [_views removeObjectForKey:row];
    }
}

@end

#pragma mark - Queue

@interface YTMUTVQueueRow : UIView
@property (nonatomic, strong, readonly) UIImageView *coverView;
- (void)setSong:(YTMUOfflineSong *)song isCurrent:(BOOL)isCurrent;
@end

@implementation YTMUTVQueueRow {
    UILabel *_title, *_artist;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.layer.cornerRadius = 20;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    _coverView = [[UIImageView alloc] initWithFrame:CGRectMake(20, 12, 80, 80)];
    _coverView.contentMode = UIViewContentModeScaleAspectFill;
    _coverView.clipsToBounds = YES;
    _coverView.layer.cornerRadius = 12;
    _coverView.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
    _title = newLabel(32, UIFontWeightSemibold, 1);
    _title.frame = CGRectMake(124, 12, kListWidth - 154, 42);
    _artist = newLabel(24, UIFontWeightRegular, 0.63);
    _artist.frame = CGRectMake(124, 56, kListWidth - 154, 34);
    for (UIView *view in @[_coverView, _title, _artist]) [self addSubview:view];
    return self;
}

- (void)setSong:(YTMUOfflineSong *)song isCurrent:(BOOL)isCurrent {
    _title.text = song.title;
    _artist.text = song.artist;
    self.backgroundColor = [UIColor colorWithWhite:1 alpha:isCurrent ? 0.14 : 0];
}

@end

#pragma mark - Page

@implementation YTMUTVPage {
    UIView *_content;
    UIImageView *_backgroundView;
    UIView *_coverShadow;
    UIImageView *_coverView;
    UILabel *_titleLabel, *_artistLabel, *_timeLabel, *_durationLabel;
    UIView *_track, *_bar;
    UIImageView *_shuffleView, *_previousView, *_playView, *_nextView, *_repeatView;
    UIView *_playCircle;
    YTMUTVLyricsView *_lyricsView;
    UIView *_queueView;
    NSMutableArray<YTMUTVQueueRow *> *_queueRows;
    NSCache<NSString *, UIImage *> *_queueCovers;
    UIView *_pill, *_pillTrack, *_pillBar;
    UILabel *_pillLabel;

    NSString *_title, *_artist, *_cover; // The address of the cover
    NSTimeInterval _time, _duration;
    NSString *_state; // Of the icons
    NSString *_queueState;
    BOOL _isCentered;
    CFTimeInterval _lyricsDate; // When there were some
    float _vocalsLevel;
    CFTimeInterval _pillEnd;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAll;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    _vocalsLevel = YTMUVocals.level;
    _queueCovers = [[NSCache alloc] init];

    _backgroundView = [[UIImageView alloc] init];
    _backgroundView.contentMode = UIViewContentModeScaleAspectFill;
    _backgroundView.clipsToBounds = YES;
    UIView *shade = [[UIView alloc] init];
    shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    for (UIView *view in @[_backgroundView, shade]) {
        view.frame = self.view.bounds;
        view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self.view addSubview:view];
    }
    _content = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kWidth, kHeight)];
    [self.view addSubview:_content];

    _coverShadow = newCard(28, [UIColor colorWithWhite:0.15 alpha:1]);
    _coverShadow.layer.shadowOpacity = 0.45;
    _coverShadow.layer.shadowRadius = 35;
    _coverShadow.layer.shadowOffset = CGSizeMake(0, 20);
    _coverView = [[UIImageView alloc] init];
    _coverView.contentMode = UIViewContentModeScaleAspectFill;
    _coverView.clipsToBounds = YES;
    _coverView.layer.cornerRadius = 28;
    _coverView.layer.cornerCurve = kCACornerCurveContinuous;
    _titleLabel = newLabel(44, UIFontWeightBold, 1);
    _titleLabel.adjustsFontSizeToFitWidth = YES;
    _titleLabel.minimumScaleFactor = 0.7;
    _artistLabel = newLabel(30, UIFontWeightRegular, 0.72);
    _timeLabel = newLabel(22, UIFontWeightMedium, 0.66);
    _durationLabel = newLabel(22, UIFontWeightMedium, 0.66);
    for (UILabel *label in @[_timeLabel, _durationLabel]) label.font = [UIFont monospacedDigitSystemFontOfSize:22 weight:UIFontWeightMedium];
    _durationLabel.textAlignment = NSTextAlignmentRight;
    _track = newCard(4, [UIColor colorWithWhite:1 alpha:0.22]);
    _track.clipsToBounds = YES;
    _bar = newCard(0, [UIColor whiteColor]);
    [_track addSubview:_bar];

    _playCircle = newCard(42, [UIColor whiteColor]);
    _shuffleView = [self iconView];
    _previousView = [self iconView];
    _playView = [self iconView];
    _playView.tintColor = [UIColor blackColor];
    _nextView = [self iconView];
    _repeatView = [self iconView];
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:40 weight:UIImageSymbolWeightSemibold];
    _previousView.image = [UIImage systemImageNamed:@"backward.end.fill" withConfiguration:configuration];
    _nextView.image = [UIImage systemImageNamed:@"forward.end.fill" withConfiguration:configuration];

    _lyricsView = [[YTMUTVLyricsView alloc] initWithFrame:CGRectMake(kListLeft, 0, kListWidth, kHeight)];
    [self setUpQueue];
    [self setUpPill];
    for (UIView *view in @[_coverShadow, _coverView, _titleLabel, _artistLabel, _track, _timeLabel, _durationLabel, _playCircle, _shuffleView, _previousView, _playView, _nextView, _repeatView, _lyricsView, _queueView, _pill]) [_content addSubview:view];

    _isCentered = YES;
    [self layOutPlayer];
    [self refresh];
}

- (UIImageView *)iconView {
    UIImageView *view = [[UIImageView alloc] init];
    view.contentMode = UIViewContentModeCenter;
    view.tintColor = [UIColor whiteColor];
    return view;
}

- (void)setUpQueue {
    _queueView = [[UIView alloc] initWithFrame:CGRectMake(kListLeft, 90, kListWidth, kHeight - 180)];
    _queueView.alpha = 0;
    UILabel *title = newLabel(38, UIFontWeightBold, 1);
    title.text = LOC(@"UP_NEXT");
    title.frame = CGRectMake(20, 0, kListWidth - 40, 50);
    [_queueView addSubview:title];
    _queueRows = [NSMutableArray array];
    for (NSUInteger i = 0; i < kQueueLength; i++) {
        YTMUTVQueueRow *row = [[YTMUTVQueueRow alloc] initWithFrame:CGRectMake(0, 70 + i * 104, kListWidth, 104)];
        [_queueView addSubview:row];
        [_queueRows addObject:row];
    }
}

- (void)setUpPill {
    _pill = [YTMUGlass viewWithRadius:0] ?: newCard(36, [UIColor colorWithWhite:0.25 alpha:0.9]);
    _pill.frame = CGRectMake(kListLeft + kListWidth - 470, 34, 470, 72);
    _pill.alpha = 0;
    UIView *content = [_pill isKindOfClass:[UIVisualEffectView class]] ? ((UIVisualEffectView *)_pill).contentView : _pill;
    UIImageView *icon = [self iconView];
    icon.image = [UIImage systemImageNamed:@"music.mic" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:30 weight:UIImageSymbolWeightSemibold]];
    icon.frame = CGRectMake(28, 16, 40, 40);
    _pillTrack = newCard(4, [UIColor colorWithWhite:1 alpha:0.25]);
    _pillTrack.frame = CGRectMake(90, 32, 250, 8);
    _pillTrack.clipsToBounds = YES;
    _pillBar = newCard(0, [UIColor whiteColor]);
    [_pillTrack addSubview:_pillBar];
    _pillLabel = newLabel(28, UIFontWeightSemibold, 1);
    _pillLabel.textAlignment = NSTextAlignmentRight;
    _pillLabel.frame = CGRectMake(340, 16, 100, 40);
    for (UIView *view in @[icon, _pillTrack, _pillLabel]) [content addSubview:view];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize size = self.view.bounds.size;
    CGFloat scale = MIN(size.width / kWidth, size.height / kHeight);
    if (scale <= 0) return;
    _content.transform = CGAffineTransformMakeScale(scale, scale);
    _content.center = CGPointMake(size.width / 2, size.height / 2);

    // Texts are drawn with the pixels that they get, otherwise they are blurred on a TV with more than 1080 lines
    CGFloat textScale = MAX(1, scale) * MAX(1, self.view.window.screen.scale);
    if (textScale == _lyricsView.textScale) return;
    _lyricsView.textScale = textScale;
    setTextScale(_content, textScale);
}

// On the left, or in the middle if there is nothing next to it
- (void)layOutPlayer {
    CGFloat size = _isCentered ? 620 : kCoverSize, width = _isCentered ? 900 : kCoverSize;
    CGFloat left = _isCentered ? (kWidth - width) / 2 : kLeft, top = _isCentered ? 60 : 78;
    CGRect cover = CGRectMake(left + (width - size) / 2, top, size, size);
    _coverShadow.frame = cover;
    _coverShadow.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_coverShadow.bounds cornerRadius:28].CGPath;
    _coverView.frame = cover;
    CGFloat y = CGRectGetMaxY(cover) + 36;
    _titleLabel.frame = CGRectMake(left, y, width, 56);
    _artistLabel.frame = CGRectMake(left, y + 60, width, 40);
    _track.frame = CGRectMake(left, y + 126, width, 8);
    _timeLabel.frame = CGRectMake(left, y + 144, 200, 30);
    _durationLabel.frame = CGRectMake(left + width - 200, y + 144, 200, 30);

    CGFloat center = y + 232, middle = left + width / 2, step = (width - 60) / 4;
    NSArray<UIView *> *icons = @[_shuffleView, _previousView, _playView, _nextView, _repeatView];
    for (NSInteger i = 0; i < 5; i++) {
        icons[i].bounds = CGRectMake(0, 0, 84, 84);
        icons[i].center = CGPointMake(middle + (i - 2) * step, center);
    }
    // They are drawn for the phone
    _shuffleView.contentMode = _repeatView.contentMode = UIViewContentModeScaleAspectFit;
    _shuffleView.bounds = _repeatView.bounds = CGRectMake(0, 0, 50, 72);
    _playCircle.bounds = CGRectMake(0, 0, 84, 84);
    _playCircle.center = _playView.center;
    [self updateBar];
}

- (void)updateBar {
    CGFloat part = _duration > 0 ? MIN(1, MAX(0, _time / _duration)) : 0;
    CGRect frame = CGRectMake(0, 0, round(CGRectGetWidth(_track.bounds) * part), CGRectGetHeight(_track.bounds));
    if (!CGRectEqualToRect(frame, _bar.frame)) _bar.frame = frame; // Otherwise there is a new picture each time
}

- (void)setShowsQueue:(BOOL)showsQueue {
    _showsQueue = showsQueue;
    if (self.isViewLoaded) [self refresh];
}

#pragma mark Refreshing

- (void)refresh {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    YTMUAutoDownloader *app = [YTMUAutoDownloader sharedInstance];
    [YTMUNowLyrics updateForApp]; // Does nothing for the offline player
    if (player.isActive) {
        YTMUOfflineSong *song = player.currentSong;
        [self setTitle:song.title artist:song.artist cover:song.path load:^UIImage *{
            return [song loadCover];
        }];
        [self setTime:player.currentTime duration:player.duration];
        [self setIsPlaying:player.isPlaying isShuffled:player.isShuffled repeat:player.repeatMode];
    } else {
        // Not called during an ad
        [app getOpenSong:^(NSString *title, NSString *artist, NSString *coverURL, NSTimeInterval time, NSTimeInterval duration) {
            [self setTitle:title artist:artist cover:coverURL load:^UIImage *{
                NSURL *url = coverURL ? [NSURL URLWithString:coverURL] : nil;
                NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
                return data ? [UIImage imageWithData:data] : nil;
            }];
            [self setTime:time duration:duration];
        }];
        YTMWatchViewController *watch = app.watchController;
        BOOL knowsModes = [watch respondsToSelector:@selector(shuffleMode)] && [watch respondsToSelector:@selector(loopMode)];
        NSUInteger loopMode = knowsModes ? watch.loopMode : 0; // In the same order as of the offline player
        [self setIsPlaying:app.isAppPlaying isShuffled:knowsModes && watch.shuffleMode == 1 repeat:loopMode <= YTMUOfflineRepeatOne ? loopMode : YTMUOfflineRepeatOff];
    }

    YTMULyrics *lyrics = YTMUNowLyrics.syncedLyrics;
    if (lyrics != _lyricsView.lyrics) _lyricsView.lyrics = lyrics;
    _lyricsView.line = YTMUNowLyrics.lineOnTV;
    [self updateQueue];
    BOOL hasQueue = self.showsQueue && player.isActive;
    if (lyrics) _lyricsDate = CACurrentMediaTime();
    BOOL isCentered = !hasQueue && CACurrentMediaTime() - _lyricsDate > kLyricsTime;
    if (isCentered != _isCentered || (_queueView.alpha > 0) != hasQueue) {
        _isCentered = isCentered;
        [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.95 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | kFrameRate animations:^{
            self->_queueView.alpha = hasQueue ? 1 : 0;
            self->_lyricsView.alpha = hasQueue || !lyrics ? 0 : 1;
            [self layOutPlayer];
        } completion:nil];
    }
    [self updatePill];
}

- (void)setTitle:(NSString *)title artist:(NSString *)artist cover:(NSString *)cover load:(UIImage *(^)(void))load {
    if (![title isEqualToString:_title] || ![artist ?: @"" isEqualToString:_artist]) {
        _title = [title copy];
        _artist = [artist ?: @"" copy];
        _titleLabel.text = _title;
        _artistLabel.text = _artist;
    }
    if ([cover ?: @"" isEqualToString:_cover]) return;
    _cover = [cover ?: @"" copy];
    NSString *expectedCover = _cover;
    __weak YTMUTVPage *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *image = load();
        UIImage *background = [YTMUGlass blurredCover:image];
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf showCover:image background:background of:expectedCover];
        });
    });
}

- (void)showCover:(UIImage *)image background:(UIImage *)background of:(NSString *)cover {
    if (![cover isEqualToString:_cover]) return;
    for (UIImageView *view in @[_coverView, _backgroundView]) {
        [UIView transitionWithView:view duration:0.5 options:UIViewAnimationOptionTransitionCrossDissolve | kFrameRate animations:^{
            view.image = view == self->_coverView ? image : background;
        } completion:nil];
    }
}

- (void)setTime:(NSTimeInterval)time duration:(NSTimeInterval)duration {
    _time = time;
    _duration = duration;
    [self updateBar];
    NSString *timeText = [YTMUKTVControls textOfTime:floor(time) hasTenths:NO], *durationText = duration > 0 ? [YTMUKTVControls textOfTime:floor(duration) hasTenths:NO] : @"";
    if (![timeText isEqualToString:_timeLabel.text]) _timeLabel.text = timeText;
    if (![durationText isEqualToString:_durationLabel.text]) _durationLabel.text = durationText;
}

- (void)setIsPlaying:(BOOL)isPlaying isShuffled:(BOOL)isShuffled repeat:(YTMUOfflineRepeat)repeat {
    NSString *state = [NSString stringWithFormat:@"%d %d %ld", isPlaying, isShuffled, (long)repeat];
    if ([state isEqualToString:_state]) return;
    _state = state;
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:36 weight:UIImageSymbolWeightBold];
    _playView.image = [UIImage systemImageNamed:isPlaying ? @"pause.fill" : @"play.fill" withConfiguration:configuration];
    UIColor *inactiveColor = [UIColor colorWithWhite:1 alpha:0.55];
    _shuffleView.image = [YTMUPlayerIcons shuffleIconActive:isShuffled];
    _shuffleView.tintColor = isShuffled ? YTMUPlayerIcons.activeColor : inactiveColor;
    _repeatView.image = [YTMUPlayerIcons repeatIconActive:repeat != YTMUOfflineRepeatOff isOne:repeat == YTMUOfflineRepeatOne];
    _repeatView.tintColor = repeat != YTMUOfflineRepeatOff ? YTMUPlayerIcons.activeColor : inactiveColor;
}

// The current song and the next ones, or the last ones of the queue
- (void)updateQueue {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    if (!self.showsQueue || !player.isActive) return;
    NSArray<YTMUOfflineSong *> *queue = player.queue;
    YTMUOfflineSong *current = player.currentSong;
    NSUInteger index = current ? [queue indexOfObjectIdenticalTo:current] : NSNotFound;
    NSUInteger start = index == NSNotFound || queue.count <= kQueueLength ? 0 : MIN(index, queue.count - kQueueLength);
    NSArray<YTMUOfflineSong *> *songs = [queue subarrayWithRange:NSMakeRange(start, MIN(kQueueLength, queue.count - start))];
    NSString *state = [NSString stringWithFormat:@"%lu %@", (unsigned long)(index - start), [[songs valueForKey:@"path"] componentsJoinedByString:@"/"]];
    if ([state isEqualToString:_queueState]) return;
    _queueState = state;
    for (NSUInteger i = 0; i < kQueueLength; i++) {
        YTMUTVQueueRow *row = _queueRows[i];
        YTMUOfflineSong *song = i < songs.count ? songs[i] : nil;
        row.hidden = !song;
        if (!song) continue;
        [row setSong:song isCurrent:song == current];
        row.coverView.image = [_queueCovers objectForKey:song.path];
        if (!row.coverView.image) [self loadCoverOfSong:song row:i state:state];
    }
}

- (void)loadCoverOfSong:(YTMUOfflineSong *)song row:(NSUInteger)row state:(NSString *)state {
    __weak YTMUTVPage *weakSelf = self;
    NSString *path = song.path;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        UIImage *cover = [song loadCover];
        if (!cover) return;
        UIImage *small = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(80, 80)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
            CGFloat scale = MAX(80 / cover.size.width, 80 / cover.size.height);
            CGSize size = CGSizeMake(cover.size.width * scale, cover.size.height * scale);
            [cover drawInRect:CGRectMake((80 - size.width) / 2, (80 - size.height) / 2, size.width, size.height)];
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            YTMUTVPage *page = weakSelf;
            if (!page) return;
            [page->_queueCovers setObject:small forKey:path];
            if ([state isEqualToString:page->_queueState]) page->_queueRows[row].coverView.image = small;
        });
    });
}

// For a moment after the vocals were changed
- (void)updatePill {
    float level = YTMUVocals.level;
    if (level != _vocalsLevel) {
        _vocalsLevel = level;
        _pillEnd = CACurrentMediaTime() + 2.5;
        _pillLabel.text = [NSString stringWithFormat:@"%.0f%%", level * 100];
        _pillBar.frame = CGRectMake(0, 0, CGRectGetWidth(_pillTrack.bounds) * level, CGRectGetHeight(_pillTrack.bounds));
    }
    CGFloat alpha = CACurrentMediaTime() < _pillEnd ? 1 : 0;
    if (alpha == _pill.alpha) return;
    [UIView animateWithDuration:0.25 delay:0 options:kFrameRate animations:^{
        self->_pill.alpha = alpha;
    } completion:nil];
}

@end
