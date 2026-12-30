#import "YTMUKTVPages.h"
#import "YTMUBusyView.h"
#import "YTMUKTV.h"
#import "YTMUKTVControls.h"
#import "YTMUKTVLayout.h"
#import "YTMUKTVStaff.h"
#import "YTMUGlass.h"
#import "YTMUPlayerIcons.h"
#import "Headers/Localization.h"

static const CGFloat kLineSpacing = 26;
static const NSTimeInterval kPreroll = 3; // Before a line that is sung again
static const NSTimeInterval kTail = 0.35; // Until the microphone has given everything
static const NSTimeInterval kBreak = 6; // Of singing, the next line is counted down after it
static const NSTimeInterval kHold = 1; // The last note may be sung longer than the original one
static const NSTimeInterval kLeft = 2; // Of the song, less isn't worth to be skipped
static const NSTimeInterval kMinRecording = 2;
static const NSTimeInterval kMuchRecorded = 15; // Asks before it is removed

@interface YTMUKTVLineCell : UITableViewCell
@property (nonatomic, strong) YTMUKTVLineView *lineView;
@end

@implementation YTMUKTVLineCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = [UIColor clearColor];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.lineView = [[YTMUKTVLineView alloc] init];
    [self.contentView addSubview:self.lineView];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.lineView.frame = CGRectInset(self.contentView.bounds, 0, kLineSpacing / 2);
}

@end

@interface YTMUKTVSingPage () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, YTMUKTVPicture *> *pictures;
@property (nonatomic) NSRange lines;
@property (nonatomic) NSInteger currentLine; // -1 before the first one
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UIView *sungView; // That the user can stop now
@property (nonatomic) BOOL isSung;
@property (nonatomic, strong) YTMUKTVMeter *meter;
@property (nonatomic, strong) YTMUKTVScore *score; // nil if it is turned off or nobody sings in the song
@property (nonatomic, strong) YTMUKTVStaffView *staffView;
@property (nonatomic, strong) YTMUKTVSlider *vocalsSlider;
@property (nonatomic, strong) YTMUKTVChoice *monitorChoice;
@property (nonatomic, strong) UIView *monitorRow;
@property (nonatomic, strong) UILabel *keyLabel;
@property (nonatomic, strong) UIStackView *keyRow;
@property (nonatomic) BOOL isChangingKey;
@property (nonatomic, strong) YTMUBusyView *busyView; // Meanwhile
@property (nonatomic, strong) UIButton *restartButton, *doneButton, *pauseButton;
@property (nonatomic, strong) NSData *counts; // Before the first line
@property (nonatomic) NSTimeInterval recordingStart; // What is before it is only played
@property (nonatomic) BOOL didStart;
@property (nonatomic) BOOL isDone;
@end

@implementation YTMUKTVSingPage

- (void)viewDidLoad {
    [super viewDidLoad];
    UIImageView *background = [[UIImageView alloc] initWithImage:[YTMUGlass blurredCover:self.song.cover]];
    background.contentMode = UIViewContentModeScaleAspectFill;
    background.clipsToBounds = YES;
    [YTMUKTVControls pin:background to:self.view insets:UIEdgeInsetsZero];
    UIView *shade = [[UIView alloc] init];
    shade.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    [YTMUKTVControls pin:shade to:self.view insets:UIEdgeInsetsZero];
    [self addTitle:nil icon:@"xmark"];

    self.pictures = [NSMutableDictionary dictionary];
    self.lines = self.song.linesInPart;
    self.currentLine = -1;
    self.tableView = [[UITableView alloc] init];
    self.tableView.backgroundColor = [UIColor clearColor];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.showsVerticalScrollIndicator = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self.tableView registerClass:[YTMUKTVLineCell class] forCellReuseIdentifier:@"line"];

    self.countLabel = [YTMUKTVControls labelWithText:nil size:110 weight:UIFontWeightHeavy alpha:1];
    self.countLabel.textAlignment = NSTextAlignmentCenter;
    self.countLabel.layer.shadowOpacity = 0.5;
    self.countLabel.layer.shadowRadius = 12;
    self.countLabel.layer.shadowOffset = CGSizeZero;
    self.hintLabel = [YTMUKTVControls labelWithText:LOC(@"KTV_PAUSED_HINT") size:13 weight:UIFontWeightMedium alpha:0.85];
    self.hintLabel.textAlignment = NSTextAlignmentCenter;
    self.hintLabel.numberOfLines = 0;

    UIStackView *buttons = [YTMUKTVControls stackOf:@[
        self.restartButton = [YTMUKTVControls buttonWithTitle:LOC(@"KTV_RESTART") icon:@"arrow.counterclockwise" size:15 height:52 target:self action:@selector(restart)],
        self.doneButton = [YTMUKTVControls mainButtonWithTitle:LOC(@"DONE") icon:@"stop.fill" target:self action:@selector(finish)],
        self.pauseButton = [YTMUKTVControls buttonWithTitle:LOC(@"PAUSE") icon:@"pause.fill" size:15 height:52 target:self action:@selector(togglePause)]
    ] axis:UILayoutConstraintAxisHorizontal spacing:10];
    buttons.distribution = UIStackViewDistributionFillEqually;

    self.counts = [self.song counts];
    if (YTMUKTVScore.isOn) self.score = [[YTMUKTVScore alloc] initWithSong:self.song];
    self.engine.voiceEnd = self.score ? self.score.lastEnd + kHold : INFINITY;
    self.sungView = [self viewForSung];
    UIView *staffCard;
    if (self.score) {
        self.staffView = [[YTMUKTVStaffView alloc] initWithScore:self.score];
        [self.staffView showTime:[self playStart]];
        staffCard = [YTMUKTVControls cardAround:self.staffView];
    }
    UIStackView *top = [YTMUKTVControls stackOf:staffCard ? @[staffCard] : @[] axis:UILayoutConstraintAxisVertical spacing:0];
    UIStackView *bottom = [YTMUKTVControls stackOf:@[self.hintLabel, [self panel], buttons] axis:UILayoutConstraintAxisVertical spacing:14];

    for (UIView *view in @[self.tableView, self.countLabel, self.sungView, top, bottom]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:view];
    }
    self.countLabel.userInteractionEnabled = NO;
    [NSLayoutConstraint activateConstraints:@[
        [top.topAnchor constraintEqualToAnchor:self.content.topAnchor],
        [top.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor constant:-6],
        [top.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor constant:6],
        staffCard ? [self.tableView.topAnchor constraintEqualToAnchor:top.bottomAnchor] : [self.tableView.topAnchor constraintEqualToAnchor:self.content.topAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:bottom.topAnchor constant:-10],
        [self.countLabel.centerXAnchor constraintEqualToAnchor:self.tableView.centerXAnchor],
        // The line to sing is at the top below the staff, otherwise in the middle
        staffCard ? [self.countLabel.bottomAnchor constraintEqualToAnchor:self.tableView.bottomAnchor] : [self.countLabel.topAnchor constraintEqualToAnchor:self.tableView.topAnchor],
        [self.sungView.centerYAnchor constraintEqualToAnchor:self.tableView.centerYAnchor],
        [self.sungView.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor],
        [self.sungView.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor],
        [bottom.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor],
        [bottom.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor],
        [bottom.bottomAnchor constraintEqualToAnchor:self.content.bottomAnchor]
    ]];
    [self update];
}

- (UIView *)viewForSung {
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark.circle.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:46 weight:UIImageSymbolWeightBold]]];
    icon.tintColor = YTMUPlayerIcons.activeColor;
    icon.contentMode = UIViewContentModeCenter;
    UILabel *title = [YTMUKTVControls labelWithText:LOC(@"KTV_ALL_SUNG") size:26 weight:UIFontWeightHeavy alpha:1];
    UILabel *text = [YTMUKTVControls labelWithText:[NSString stringWithFormat:LOC(@"KTV_ALL_SUNG_DESC"), LOC(@"DONE")] size:15 weight:UIFontWeightMedium alpha:0.85];
    for (UILabel *label in @[title, text]) {
        label.textAlignment = NSTextAlignmentCenter;
        label.numberOfLines = 0;
    }
    UIView *card = [YTMUKTVControls cardAround:[YTMUKTVControls stackOf:@[icon, title, text] axis:UILayoutConstraintAxisVertical spacing:8]];
    card.backgroundColor = [UIColor colorWithWhite:0.12 alpha:0.92];
    card.layer.borderWidth = 2;
    card.layer.borderColor = YTMUPlayerIcons.activeColor.CGColor;
    card.userInteractionEnabled = NO;
    card.alpha = 0;
    return card;
}

- (UIView *)panel {
    self.meter = [[YTMUKTVMeter alloc] init];
    [self.meter.heightAnchor constraintEqualToConstant:30].active = YES;
    UILabel *meterLabel = [YTMUKTVControls labelWithText:LOC(@"KTV_YOUR_VOICE") size:14 weight:UIFontWeightMedium alpha:0.7];
    [meterLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [meterLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *meterRow = [YTMUKTVControls stackOf:@[meterLabel, self.meter] axis:UILayoutConstraintAxisHorizontal spacing:12];
    meterRow.hidden = self.score != nil; // The line shows that it is heard

    __weak YTMUKTVSingPage *weakSelf = self;
    self.vocalsSlider = [[YTMUKTVSlider alloc] initWithTitle:LOC(@"KTV_VOCALS") from:0 to:1 text:^NSString *(float value) {
        return [NSString stringWithFormat:@"%d%%", (int)lroundf(value * 100)];
    }];
    // Half of the slider should also sound like half
    self.vocalsSlider.value = sqrtf(self.engine.vocalsLevel);
    self.vocalsSlider.didChange = ^(float value) {
        weakSelf.engine.vocalsLevel = value * value;
    };

    self.monitorChoice = [[YTMUKTVChoice alloc] initWithTitles:@[LOC(@"KTV_NONE"), LOC(@"KTV_ON")]];
    self.monitorChoice.index = self.engine.isMonitoring;
    self.monitorChoice.didChoose = ^(NSInteger index) {
        weakSelf.engine.isMonitoring = index && !weakSelf.isSung;
    };
    UIView *space = [[UIView alloc] init];
    [space setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    self.monitorRow = [YTMUKTVControls stackOf:@[[YTMUKTVControls labelWithText:LOC(@"KTV_MONITOR") size:14 weight:UIFontWeightMedium alpha:0.7], space, self.monitorChoice] axis:UILayoutConstraintAxisHorizontal spacing:8];
    self.keyLabel = [YTMUKTVControls labelWithText:nil size:15 weight:UIFontWeightSemibold alpha:1];
    self.keyLabel.textAlignment = NSTextAlignmentCenter;
    [self.keyLabel.widthAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    UIView *keySpace = [[UIView alloc] init];
    [keySpace setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    self.keyRow = [YTMUKTVControls stackOf:@[
        [YTMUKTVControls labelWithText:LOC(@"KTV_KEY") size:14 weight:UIFontWeightMedium alpha:0.7], keySpace,
        [self keyButton:@"minus" label:@"−1" action:@selector(lowerKey)], self.keyLabel, [self keyButton:@"plus" label:@"+1" action:@selector(raiseKey)]
    ] axis:UILayoutConstraintAxisHorizontal spacing:8];
    return [YTMUKTVControls cardAround:[YTMUKTVControls stackOf:@[meterRow, self.vocalsSlider, self.keyRow, self.monitorRow] axis:UILayoutConstraintAxisVertical spacing:12]];
}

- (UIButton *)keyButton:(NSString *)icon label:(NSString *)label action:(SEL)action {
    UIButton *button = [YTMUKTVControls buttonWithTitle:nil icon:icon size:12 height:32 target:self action:action];
    [button.widthAnchor constraintEqualToConstant:44].active = YES;
    button.accessibilityLabel = label;
    return button;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    __weak YTMUKTVSingPage *weakSelf = self;
    self.engine.didStop = ^{
        [weakSelf didPause];
    };
    self.isDone = NO;
    self.song.recordedEnd = 0; // It may go on after the page with the mix
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    [self update];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.didStart) return;
    self.didStart = YES;
    [self start];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [UIApplication sharedApplication].idleTimerDisabled = NO;
}

// The first and last line can also be in the middle
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat height = CGRectGetHeight(self.tableView.bounds);
    UIEdgeInsets insets = UIEdgeInsetsMake(height * 0.4, 0, height * 0.4, 0);
    // So that the last line can be at the top too
    if (self.staffView && self.lines.length > 0) insets = UIEdgeInsetsMake(0, 0, MAX(0, height - [self heightOfLine:NSMaxRange(self.lines) - 1]), 0);
    if (fabs(self.tableView.contentInset.bottom - insets.bottom) < 1) return;
    self.tableView.contentInset = insets;
    [self scrollToLine:MAX(self.currentLine, (NSInteger)self.lines.location) animated:NO];
}

- (void)goBack {
    if (self.engine.recordedEnd - self.song.start < kMinRecording) return [self leave];
    if (self.engine.isPlaying) [self togglePause];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"KTV_DISCARD") message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"KTV_DISCARD_IT") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self leave];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)leave {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(prepareKey) object:nil];
    [self.song cancelKeyChange];
    [self.busyView close];
    [self.engine removeRecording];
    [super goBack];
}

#pragma mark - Recording

// The song itself may already start while it is counted
- (NSTimeInterval)playStart {
    if (self.counts.length == 0) return self.song.start;
    return MIN(self.song.start, ((const YTMUKTVCount *)self.counts.bytes)->time) - 0.4;
}

- (void)start {
    [self.engine removeRecording];
    [self.score removeVoice];
    self.counts = [self.song counts];
    [self recordFrom:[self playStart] recordingStart:self.song.start clicks:[YTMUKTVSong clicksOfCounts:self.counts]];
}

- (void)recordFrom:(NSTimeInterval)time recordingStart:(NSTimeInterval)recordingStart clicks:(NSData *)clicks {
    self.recordingStart = recordingStart;
    BOOL isStarted = [self.engine recordFrom:time recordingStart:recordingStart clicks:clicks];
    if (!isStarted) [self showAlert:LOC(@"KTV_RECORDING_FAILED") text:LOC(@"KTV_RECORDING_FAILED_DESC") hasSettings:NO];
    self.currentLine = -2; // Scrolls to it
    [self update];
}

// With a bit of the song first, so that the user finds back into it
- (void)continueAt:(NSTimeInterval)time {
    if (time < self.song.start + 0.5) return [self start];
    [self recordFrom:MAX(self.song.start, time - kPreroll) recordingStart:time clicks:nil];
}

- (void)restart {
    if (self.engine.recordedEnd - self.song.start < kMuchRecorded) return [self start];
    if (self.engine.isPlaying) [self togglePause];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"KTV_DISCARD") message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"KTV_RESTART") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self start];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Key

// The voice only fits the key that it was sung in, so all of it starts again
- (void)changeKeyBy:(NSInteger)change {
    if (self.isDone) return;
    if (!self.isChangingKey && self.engine.recordedEnd - self.song.start >= kMuchRecorded) {
        if (self.engine.isPlaying) [self togglePause];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"KTV_KEY_RESTARTS") message:nil preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:LOC(@"KTV_RESTART") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            [self setKey:self.song.key + change];
        }]];
        return [self presentViewController:alert animated:YES completion:nil];
    }
    [self setKey:self.song.key + change];
}

- (void)lowerKey {
    [self changeKeyBy:-1];
}

- (void)raiseKey {
    [self changeKeyBy:1];
}

- (void)setKey:(NSInteger)key {
    NSInteger former = self.song.key;
    self.song.key = key;
    if (self.song.key == former) return; // The highest or lowest one
    [self.engine removeRecording];
    self.isChangingKey = YES;
    self.countLabel.text = nil;
    self.hintLabel.text = LOC(@"KTV_CHANGING_KEY");
    [self update];
    // Not for each step
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(prepareKey) object:nil];
    [self performSelector:@selector(prepareKey) withObject:nil afterDelay:0.8];
}

- (void)prepareKey {
    __weak YTMUKTVSingPage *weakSelf = self;
    [self.busyView close];
    self.busyView = [YTMUBusyView showOn:self hint:LOC(@"BUSY_KEEP_OPEN") cancel:^{
        [weakSelf leave];
    }];
    [self.busyView showTitle:LOC(@"KTV_CHANGING_KEY") progress:0];
    [self.song changeKeyWithProgress:^(float progress) {
        [weakSelf.busyView showTitle:LOC(@"KTV_CHANGING_KEY") progress:progress];
    } completion:^(BOOL success) {
        YTMUKTVSingPage *page = weakSelf;
        if (!page) return;
        [page.busyView close];
        page.busyView = nil;
        page.isChangingKey = NO;
        page.hintLabel.text = LOC(@"KTV_PAUSED_HINT");
        if (success) return [page start];
        page.song.key = 0; // That always works
        [page update];
        [page showAlert:LOC(@"KTV_KEY_FAILED") text:nil hasSettings:NO];
    }];
}

#pragma mark - Pausing

- (void)togglePause {
    if (self.isChangingKey) return;
    if (!self.engine.isPlaying) return [self continueAt:self.engine.recordedEnd];
    [self.engine pause];
    [self didPause];
}

- (void)didPause {
    self.countLabel.text = nil;
    [self update];
}

- (void)finish {
    if (self.isDone || self.isChangingKey || self.engine.recordedEnd - self.song.start < kMinRecording) return;
    self.isDone = YES;
    [self.engine pause];
    self.countLabel.text = nil;
    // With the rest of the music if everything was sung
    NSTimeInterval lastEnd = self.score ? self.score.lastEnd : self.lines.length > 0 ? [self.song endOfLine:NSMaxRange(self.lines) - 1] : self.song.end;
    self.song.recordedEnd = self.engine.recordedEnd >= lastEnd - 1 ? self.song.end : self.engine.recordedEnd;
    [self.engine prepareMix];
    [self update];
    if (!self.score) return [self.navigationController pushViewController:[[YTMUKTVMixPage alloc] initWithSong:self.song engine:self.engine] animated:YES];
    [self.score finishVoice:self.engine.voice until:self.engine.recordedEnd];
    YTMUKTVScorePage *page = [[YTMUKTVScorePage alloc] initWithSong:self.song engine:self.engine];
    page.score = self.score;
    __weak YTMUKTVSingPage *weakSelf = self;
    page.didChooseAgain = ^{
        weakSelf.didStart = NO; // Starts when it appears
    };
    [self.navigationController pushViewController:page animated:YES];
}

- (void)update {
    BOOL isPlaying = self.engine.isPlaying;
    self.hintLabel.hidden = isPlaying || !self.didStart;
    self.keyLabel.text = [YTMUKTVControls textOfKey:self.song.key];
    self.restartButton.enabled = self.pauseButton.enabled = !self.isChangingKey;
    self.monitorRow.hidden = YTMUKTVEngine.route != YTMUKTVRouteWired;
    [YTMUKTVControls setTitle:LOC(isPlaying ? @"PAUSE" : @"KTV_CONTINUE") icon:isPlaying ? @"pause.fill" : @"mic.fill" ofButton:self.pauseButton];
    [self updateTitle];
    [self updateSung];
    for (NSIndexPath *indexPath in self.tableView.indexPathsForVisibleRows) [self updateCell:(YTMUKTVLineCell *)[self.tableView cellForRowAtIndexPath:indexPath] line:self.lines.location + indexPath.row];
}

// The microphone isn't needed anymore while the song goes on
- (void)updateSung {
    NSTimeInterval end = self.engine.voiceEnd;
    BOOL isSung = self.didStart && !self.isDone && !self.isChangingKey && self.engine.time >= end;
    if (isSung == self.isSung) return;
    self.isSung = isSung;
    self.engine.isMonitoring = !isSung && self.monitorChoice.index == 1;
    BOOL isShown = isSung && self.song.end - end >= kLeft;
    [self.doneButton.layer removeAnimationForKey:@"sung"];
    if (isShown) {
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, LOC(@"KTV_ALL_SUNG"));
        self.sungView.transform = CGAffineTransformMakeScale(0.8, 0.8);
        CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        pulse.toValue = @1.06;
        pulse.duration = 0.6;
        pulse.autoreverses = YES;
        pulse.repeatCount = HUGE_VALF;
        pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [self.doneButton.layer addAnimation:pulse forKey:@"sung"];
    }
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.7 initialSpringVelocity:0 options:0 animations:^{
        self.sungView.alpha = isShown;
        self.sungView.transform = CGAffineTransformIdentity;
        self.tableView.alpha = isShown ? 0.25 : 1;
    } completion:nil];
}

- (void)updateTitle {
    NSTimeInterval time = self.engine.time;
    BOOL isRecording = self.engine.isRecording && time >= self.recordingStart && time < self.engine.voiceEnd;
    NSString *text = [NSString stringWithFormat:@"● %@ / %@", [YTMUKTVControls textOfTime:floor(MAX(0, time - self.song.start)) hasTenths:NO], [YTMUKTVControls textOfTime:self.song.end - self.song.start hasTenths:NO]];
    NSMutableAttributedString *title = [[NSMutableAttributedString alloc] initWithString:text];
    [title addAttribute:NSForegroundColorAttributeName value:isRecording ? [UIColor colorWithRed:1.0 green:0.33 blue:0.35 alpha:1.0] : [UIColor colorWithWhite:1.0 alpha:0.4] range:NSMakeRange(0, 1)];
    self.titleLabel.attributedText = title;
    self.doneButton.enabled = self.engine.recordedEnd - self.song.start >= kMinRecording;
}

- (void)tick {
    if (!self.engine.isPlaying) return;
    NSTimeInterval time = self.engine.time;
    [self updateTitle];
    [self updateSung];
    float level = self.engine.inputLevel;
    if (level > 0) [self.meter addLevel:level];
    [self.score addVoice:self.engine.voice until:self.engine.recordedEnd];
    [self.staffView showTime:time];
    if (time >= self.song.end + kTail) return [self finish];

    NSInteger line = [self.song lineAtTime:time];
    line = line < (NSInteger)self.lines.location ? -1 : MIN(line, (NSInteger)NSMaxRange(self.lines) - 1);
    if (line != self.currentLine) {
        self.currentLine = line;
        [self scrollToLine:MAX(line, (NSInteger)self.lines.location) animated:YES];
    }
    for (NSIndexPath *indexPath in self.tableView.indexPathsForVisibleRows) [self updateCell:(YTMUKTVLineCell *)[self.tableView cellForRowAtIndexPath:indexPath] line:self.lines.location + indexPath.row];

    NSInteger count = [self countAtTime:time];
    NSString *text = count > 0 ? [NSString stringWithFormat:@"%ld", (long)count] : nil;
    if (text == self.countLabel.text || [text isEqualToString:self.countLabel.text]) return;
    self.countLabel.text = text;
    if (!text) return;
    self.countLabel.transform = CGAffineTransformMakeScale(1.25, 1.25);
    [UIView animateWithDuration:0.2 animations:^{
        self.countLabel.transform = CGAffineTransformIdentity;
    }];
}

// The beats before the first line, or the seconds before one after a break
- (NSInteger)countAtTime:(NSTimeInterval)time {
    NSInteger next = [self.song lineAtTime:time] + 1;
    if (next <= (NSInteger)self.lines.location) {
        const YTMUKTVCount *counts = self.counts.bytes;
        for (NSUInteger i = 0; i < self.counts.length / sizeof(YTMUKTVCount); i++) {
            if (time >= counts[i].time - 0.02 && time < counts[i].end - 0.02) return counts[i].left;
        }
        return 0;
    }
    if (next >= (NSInteger)NSMaxRange(self.lines)) return 0;
    NSTimeInterval start = [self.song startOfLine:next];
    BOOL isBreak = start - [self.song endOfLine:next - 1] >= kBreak;
    return isBreak && start - time <= 3 ? ceil(start - time) : 0;
}

#pragma mark - Lyrics

- (void)scrollToLine:(NSInteger)line animated:(BOOL)animated {
    if (line >= (NSInteger)NSMaxRange(self.lines) || line < (NSInteger)self.lines.location) return;
    [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:line - self.lines.location inSection:0] atScrollPosition:self.staffView ? UITableViewScrollPositionTop : UITableViewScrollPositionMiddle animated:animated];
}

- (YTMUKTVPicture *)pictureOfLine:(NSUInteger)line {
    CGFloat width = CGRectGetWidth(self.view.bounds) - 40;
    return self.pictures[@(line)] = self.pictures[@(line)] ?: [YTMUKTVPicture pictureOfLine:self.song.lines[line] fontSize:29 width:width maxHeight:190 scale:UIScreen.mainScreen.scale];
}

- (CGFloat)heightOfLine:(NSUInteger)line {
    return [self pictureOfLine:line].size.height + kLineSpacing;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.lines.length;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self heightOfLine:self.lines.location + indexPath.row];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    YTMUKTVLineCell *cell = [tableView dequeueReusableCellWithIdentifier:@"line" forIndexPath:indexPath];
    NSUInteger line = self.lines.location + indexPath.row;
    cell.lineView.picture = [self pictureOfLine:line];
    [self updateCell:cell line:line];
    return cell;
}

- (void)updateCell:(YTMUKTVLineCell *)cell line:(NSInteger)line {
    BOOL isPaused = !self.engine.isPlaying, isRecorded = [self.song startOfLine:line] < self.engine.recordedEnd;
    cell.lineView.progress = [self.song progressOfLine:line atTime:self.engine.time];
    // While it is paused, those that can be tapped
    cell.lineView.alpha = isPaused ? (isRecorded ? 0.9 : 0.35) : line == MAX(self.currentLine, (NSInteger)self.lines.location) ? 1 : line < self.currentLine ? 0.3 : 0.5;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.engine.isPlaying) return;
    NSTimeInterval start = [self.song startOfLine:self.lines.location + indexPath.row];
    if (start >= self.engine.recordedEnd) return; // Something would be missing before it
    [[[UISelectionFeedbackGenerator alloc] init] selectionChanged];
    // Just before the line, but not before the end of the last one
    NSTimeInterval end = indexPath.row > 0 ? [self.song endOfLine:self.lines.location + indexPath.row - 1] : self.song.start;
    [self continueAt:MAX(MIN(end, start), start - 0.25)];
}

@end
