#import "YTMULyricsEditor.h"
#import "YTMULyricsDraft.h"
#import "YTMUAutoDownloader.h"
#import "YTMUKTVControls.h"
#import "YTMUKTVPages.h"
#import "YTMUMediaControl.h"
#import "YTMUOfflinePlayer.h"
#import "YTMUPlayerIcons.h"
#import "Headers/Localization.h"
#import <AVFoundation/AVFoundation.h>

static const NSTimeInterval kMaxDuration = 60 * 60;
static const NSTimeInterval kHintTime = 2.5;
static const NSTimeInterval kSaveDelay = 1.2; // After the last line, for a tap too much
static const CGFloat kMarkHeight = 84;

@interface YTMULyricsEditor ()
@property (nonatomic, strong) YTMULyricsSource *source;
@property (nonatomic, strong) YTMULyricsDraft *draft;
@property (nonatomic, strong) YTMUSongClip *clip; // Keeps the file
@property (nonatomic, strong) AVPlayer *player; // nil until the song is loaded
@property (nonatomic) NSTimeInterval offset; // Of the file in the song
@property (nonatomic) NSTimeInterval duration;
@property (nonatomic) NSTimeInterval seekTime; // While it isn't there yet, otherwise NAN
@property (nonatomic) NSUInteger seekCount;
@property (nonatomic) BOOL isLoading, hasFailed;
@property (nonatomic, readonly) BOOL isPlaying;
@property (nonatomic, readonly) NSTimeInterval time;
@property (nonatomic) BOOL didTakeSession, wasOfflinePlaying, wasAppPlaying;
@property (nonatomic, strong) NSTimer *timer;
- (void)loadSong; // Again if it failed
- (void)play;
- (void)pause;
- (void)seekToTime:(NSTimeInterval)time;
- (void)saveOnPage:(YTMUKTVPage *)page mark:(void (^)(void))mark;
- (void)close;
@end

@interface YTMULyricsTextPage : YTMUKTVPage <UITextViewDelegate>
@property (nonatomic, weak) YTMULyricsEditor *editor;
@end

@interface YTMULyricsTimesPage : YTMUKTVPage <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, weak) YTMULyricsEditor *editor;
@end

#pragma mark - Text

@interface YTMULyricsTextPage ()
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UILabel *placeholder, *countLabel;
@property (nonatomic, strong) UIButton *saveButton, *nextButton;
@property (nonatomic, strong) NSLayoutConstraint *bottom;
@property (nonatomic, copy) NSString *originalText;
@property (nonatomic) BOOL didAppear;
@end

@implementation YTMULyricsTextPage

- (void)viewDidLoad {
    [super viewDidLoad];
    [self addTitle:LOC(@"EDIT_LYRICS") icon:@"xmark"];
    UILabel *hintLabel = [YTMUKTVControls labelWithText:LOC(@"EDIT_LYRICS_HINT") size:13 weight:UIFontWeightRegular alpha:0.65];
    hintLabel.numberOfLines = 0;
    hintLabel.textAlignment = NSTextAlignmentCenter;

    self.textView = [[UITextView alloc] init];
    self.textView.backgroundColor = [UIColor clearColor];
    self.textView.textColor = [UIColor whiteColor];
    self.textView.tintColor = YTMUPlayerIcons.activeColor;
    self.textView.font = [UIFont systemFontOfSize:17];
    self.textView.autocorrectionType = UITextAutocorrectionTypeNo;
    self.textView.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.textView.spellCheckingType = UITextSpellCheckingTypeNo;
    self.textView.smartQuotesType = UITextSmartQuotesTypeNo;
    self.textView.smartDashesType = UITextSmartDashesTypeNo;
    self.textView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.textView.textContainerInset = UIEdgeInsetsZero;
    self.textView.textContainer.lineFragmentPadding = 0;
    self.textView.text = self.originalText = self.editor.draft.text;
    self.textView.delegate = self;
    self.placeholder = [YTMUKTVControls labelWithText:LOC(@"EDIT_LYRICS_PLACEHOLDER") size:17 weight:UIFontWeightRegular alpha:0.4];
    self.placeholder.numberOfLines = 0;
    UIView *card = [YTMUKTVControls cardAround:self.textView];
    self.placeholder.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:self.placeholder];

    self.countLabel = [YTMUKTVControls labelWithText:nil size:13 weight:UIFontWeightMedium alpha:0.65];
    self.countLabel.textAlignment = NSTextAlignmentCenter;
    self.saveButton = [YTMUKTVControls buttonWithTitle:LOC(@"SAVE") icon:@"checkmark" size:16 height:52 target:self action:@selector(save)];
    self.nextButton = [YTMUKTVControls mainButtonWithTitle:LOC(@"MARK_TIMES") icon:@"timer" target:self action:@selector(markTimes)];
    UIStackView *buttons = [YTMUKTVControls stackOf:@[self.saveButton, self.nextButton] axis:UILayoutConstraintAxisHorizontal spacing:12];
    [self.nextButton.widthAnchor constraintEqualToAnchor:self.saveButton.widthAnchor multiplier:1.65].active = YES;
    UIStackView *bottom = [YTMUKTVControls stackOf:@[self.countLabel, buttons] axis:UILayoutConstraintAxisVertical spacing:10];

    for (UIView *view in @[hintLabel, card, bottom]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:view];
    }
    self.bottom = [bottom.bottomAnchor constraintEqualToAnchor:self.content.bottomAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [self.placeholder.topAnchor constraintEqualToAnchor:self.textView.topAnchor],
        [self.placeholder.leadingAnchor constraintEqualToAnchor:self.textView.leadingAnchor],
        [self.placeholder.trailingAnchor constraintEqualToAnchor:self.textView.trailingAnchor],
        [hintLabel.topAnchor constraintEqualToAnchor:self.content.topAnchor],
        [hintLabel.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor],
        [hintLabel.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor],
        [card.topAnchor constraintEqualToAnchor:hintLabel.bottomAnchor constant:12],
        [card.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor],
        [card.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor],
        [card.bottomAnchor constraintEqualToAnchor:bottom.topAnchor constant:-10],
        [bottom.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor],
        [bottom.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor],
        self.bottom
    ]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillMove:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [self textViewDidChange:self.textView];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.didAppear && self.textView.text.length == 0) [self.textView becomeFirstResponder];
    self.didAppear = YES;
}

- (void)keyboardWillMove:(NSNotification *)notification {
    CGRect frame = [self.view convertRect:[notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    self.bottom.constant = -MAX(0, CGRectGetMaxY(self.content.layoutFrame) + 10 - CGRectGetMinY(frame));
    [UIView animateWithDuration:[notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] animations:^{
        [self.view layoutIfNeeded];
    }];
}

- (void)textViewDidChange:(UITextView *)textView {
    NSUInteger count = 0;
    for (NSString *line in [textView.text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        if ([line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].length > 0) count++;
    }
    self.placeholder.hidden = textView.text.length > 0;
    self.countLabel.text = [NSString stringWithFormat:LOC(@"EDIT_LYRICS_COUNT"), (long)count];
    self.saveButton.enabled = self.nextButton.enabled = count > 0;
}

- (void)save {
    [self.view endEditing:YES];
    self.editor.draft.text = self.textView.text;
    __weak YTMULyricsTextPage *weakSelf = self;
    [self.editor saveOnPage:self mark:^{
        [weakSelf markTimes];
    }];
}

- (void)markTimes {
    [self.view endEditing:YES];
    self.editor.draft.text = self.textView.text;
    if (self.editor.draft.lines.count == 0) return;
    YTMULyricsTimesPage *page = [[YTMULyricsTimesPage alloc] initWithSong:nil engine:nil];
    page.editor = self.editor;
    [self.editor pushViewController:page animated:YES];
}

- (void)goBack {
    [self.view endEditing:YES];
    if ([self.textView.text isEqualToString:self.originalText] && !self.editor.draft.canUndo) return [self.editor close];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"DISCARD_LYRICS") message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"DISCARD") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self.editor close];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

#pragma mark - Times

@interface YTMULyricsDraftCell : UITableViewCell
@property (nonatomic, strong) UIView *box;
@property (nonatomic, strong) UILabel *timeLabel, *lineLabel;
@end

@implementation YTMULyricsDraftCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = [UIColor clearColor];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.box = [[UIView alloc] init];
    self.box.layer.cornerRadius = 14;
    self.box.layer.cornerCurve = kCACornerCurveContinuous;
    self.timeLabel = [YTMUKTVControls labelWithText:nil size:13 weight:UIFontWeightMedium alpha:1];
    [self.timeLabel.widthAnchor constraintEqualToConstant:52].active = YES;
    self.lineLabel = [YTMUKTVControls labelWithText:nil size:17 weight:UIFontWeightSemibold alpha:1];
    self.lineLabel.numberOfLines = 0;
    [YTMUKTVControls pin:[YTMUKTVControls stackOf:@[self.timeLabel, self.lineLabel] axis:UILayoutConstraintAxisHorizontal spacing:10] to:self.box insets:UIEdgeInsetsMake(10, 12, 10, 12)];
    [YTMUKTVControls pin:self.box to:self.contentView insets:UIEdgeInsetsMake(1, 0, 1, 0)];
    return self;
}

@end

@interface YTMULyricsTimesPage ()
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UILabel *hintLabel, *timeLabel, *durationLabel, *actionLabel, *nextLabel;
@property (nonatomic, strong) UIButton *markButton, *doneButton, *undoButton, *playButton, *pauseButton, *saveButton;
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic) BOOL didStart; // Then the button is for the lines
@property (nonatomic) BOOL wasPlaying, wasLoaded, hadFailed;
@property (nonatomic) NSInteger currentLine;
@property (nonatomic) CFTimeInterval hintEnd, markDate;
@end

@implementation YTMULyricsTimesPage

- (void)viewDidLoad {
    [super viewDidLoad];
    [self addTitle:LOC(@"MARK_TIMES") icon:@"chevron.left"];
    self.currentLine = -1;
    self.saveButton = [YTMUKTVControls buttonWithTitle:LOC(@"SAVE") icon:nil size:15 height:44 target:self action:@selector(save)];
    self.hintLabel = [YTMUKTVControls labelWithText:nil size:13 weight:UIFontWeightRegular alpha:0.7];
    self.hintLabel.numberOfLines = 0;
    self.hintLabel.textAlignment = NSTextAlignmentCenter;

    self.tableView = [[UITableView alloc] init];
    self.tableView.backgroundColor = [UIColor clearColor];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.showsVerticalScrollIndicator = NO;
    self.tableView.estimatedRowHeight = 44;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self.tableView registerClass:[YTMULyricsDraftCell class] forCellReuseIdentifier:@"line"];

    self.timeLabel = [YTMUKTVControls labelWithText:nil size:13 weight:UIFontWeightMedium alpha:0.7];
    self.durationLabel = [YTMUKTVControls labelWithText:nil size:13 weight:UIFontWeightMedium alpha:0.7];
    self.durationLabel.textAlignment = NSTextAlignmentRight;
    for (UILabel *label in @[self.timeLabel, self.durationLabel]) [label.widthAnchor constraintEqualToConstant:52].active = YES;
    self.slider = [[UISlider alloc] init];
    self.slider.minimumTrackTintColor = [UIColor whiteColor];
    [self.slider addTarget:self action:@selector(didSlide) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    UIStackView *timeRow = [YTMUKTVControls stackOf:@[self.timeLabel, self.slider, self.durationLabel] axis:UILayoutConstraintAxisHorizontal spacing:8];

    self.undoButton = [YTMUKTVControls buttonWithTitle:LOC(@"MARK_UNDO") icon:@"arrow.uturn.backward" size:14 height:44 target:self action:@selector(undo)];
    self.playButton = [YTMUKTVControls buttonWithTitle:nil icon:@"play.fill" size:17 height:44 target:self action:@selector(togglePlaying)];
    self.pauseButton = [YTMUKTVControls buttonWithTitle:LOC(@"MARK_PAUSE") icon:@"music.note" size:14 height:44 target:self action:@selector(addPause)];
    UIStackView *buttons = [YTMUKTVControls stackOf:@[self.undoButton, self.playButton, self.pauseButton] axis:UILayoutConstraintAxisHorizontal spacing:10];
    [self.pauseButton.widthAnchor constraintEqualToAnchor:self.undoButton.widthAnchor multiplier:1.4].active = YES;
    [self.playButton.widthAnchor constraintEqualToConstant:64].active = YES;

    self.doneButton = [YTMUKTVControls mainButtonWithTitle:LOC(@"SAVE") icon:@"checkmark" target:self action:@selector(finish)];
    UIStackView *bottom = [YTMUKTVControls stackOf:@[timeRow, buttons, [self setUpMarkButton], self.doneButton] axis:UILayoutConstraintAxisVertical spacing:12];
    for (UIView *view in @[self.saveButton, self.hintLabel, self.tableView, bottom]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [self.saveButton.centerYAnchor constraintEqualToAnchor:self.titleLabel.centerYAnchor],
        [self.saveButton.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-16],
        [self.hintLabel.topAnchor constraintEqualToAnchor:self.content.topAnchor],
        [self.hintLabel.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor],
        [self.hintLabel.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor],
        [self.hintLabel.heightAnchor constraintGreaterThanOrEqualToConstant:34], // Nothing moves with a shorter one
        [self.tableView.topAnchor constraintEqualToAnchor:self.hintLabel.bottomAnchor constant:8],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:bottom.topAnchor constant:-10],
        [bottom.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor],
        [bottom.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor],
        [bottom.bottomAnchor constraintEqualToAnchor:self.content.bottomAnchor]
    ]];
    [self update];
}

// Large, because it is tapped without looking at it
- (UIButton *)setUpMarkButton {
    self.markButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.markButton.backgroundColor = YTMUPlayerIcons.activeColor;
    self.markButton.layer.cornerRadius = 26;
    self.markButton.layer.cornerCurve = kCACornerCurveContinuous;
    [self.markButton.heightAnchor constraintEqualToConstant:kMarkHeight].active = YES;
    // When the finger comes down, so that the time is right
    [self.markButton addTarget:self action:@selector(mark) forControlEvents:UIControlEventTouchDown];

    self.actionLabel = [YTMUKTVControls labelWithText:nil size:13 weight:UIFontWeightSemibold alpha:1];
    self.nextLabel = [YTMUKTVControls labelWithText:nil size:20 weight:UIFontWeightBold alpha:1];
    self.nextLabel.adjustsFontSizeToFitWidth = YES;
    self.nextLabel.minimumScaleFactor = 0.6;
    for (UILabel *label in @[self.actionLabel, self.nextLabel]) {
        label.textColor = [UIColor blackColor];
        label.textAlignment = NSTextAlignmentCenter;
    }
    self.actionLabel.alpha = 0.7;
    UIStackView *labels = [YTMUKTVControls stackOf:@[self.actionLabel, self.nextLabel] axis:UILayoutConstraintAxisVertical spacing:3];
    labels.userInteractionEnabled = NO;
    labels.translatesAutoresizingMaskIntoConstraints = NO;
    [self.markButton addSubview:labels];
    [NSLayoutConstraint activateConstraints:@[
        [labels.centerYAnchor constraintEqualToAnchor:self.markButton.centerYAnchor],
        [labels.leadingAnchor constraintEqualToAnchor:self.markButton.leadingAnchor constant:18],
        [labels.trailingAnchor constraintEqualToAnchor:self.markButton.trailingAnchor constant:-18]
    ]];
    return self.markButton;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.editor.hasFailed) [self.editor loadSong];
    [self scrollToNext];
}

- (void)goBack {
    [self.editor pause];
    [self.navigationController popViewControllerAnimated:YES];
}

#pragma mark Actions

- (void)mark {
    YTMULyricsDraft *draft = self.editor.draft;
    if (!self.editor.player || draft.next >= draft.lines.count) return;
    if (!self.didStart) {
        [self playFromLine:draft.next];
        return;
    }
    if (!self.editor.isPlaying) {
        if (self.editor.time >= self.editor.duration - 0.2) [self playFromLine:draft.next];
        else [self.editor play];
        return;
    }
    NSUInteger marked = draft.next;
    if (![draft markAtTime:self.editor.time]) return [self refuse];
    [self didMark];
    if (draft.next < marked) [self playFromLine:draft.next];
}

// In place of the button for the lines
- (void)finish {
    if (CACurrentMediaTime() - self.markDate > kSaveDelay) [self save];
}

- (void)addPause {
    if (!self.editor.isPlaying || ![self.editor.draft addPauseAtTime:self.editor.time]) return [self refuse];
    [self didMark];
}

- (void)didMark {
    self.markDate = CACurrentMediaTime();
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    self.markButton.alpha = 0.55;
    [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        self.markButton.alpha = 1;
    } completion:nil];
    [self linesDidChange];
}

- (void)refuse {
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeError];
    self.hintEnd = CACurrentMediaTime() + kHintTime;
    [self update];
}

- (void)playFromLine:(NSUInteger)line {
    self.didStart = YES;
    self.editor.draft.next = line;
    [self.editor seekToTime:[self.editor.draft timeBeforeLine:line]];
    [self.editor play];
    [self linesDidChange];
}

- (void)undo {
    NSTimeInterval time = [self.editor.draft undo];
    if (isnan(time)) return;
    [self.editor seekToTime:MAX(0, time - 3)];
    [self.editor play];
    [self linesDidChange];
}

- (void)togglePlaying {
    if (self.editor.hasFailed) {
        [self.editor loadSong];
        return [self update];
    }
    self.editor.isPlaying ? [self.editor pause] : [self.editor play];
}

- (void)didSlide {
    [self.editor seekToTime:self.slider.value];
}

- (void)save {
    [self.editor pause];
    [self.editor saveOnPage:self mark:nil];
}

#pragma mark State

- (void)linesDidChange {
    self.currentLine = [self.editor.draft lineAtTime:self.editor.time];
    [self.tableView reloadData];
    [self scrollToNext];
    [self update];
}

- (void)scrollToNext {
    NSUInteger count = self.editor.draft.lines.count;
    if (count == 0) return;
    [self.tableView layoutIfNeeded]; // After reloading
    [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:MIN(self.editor.draft.next, count - 1) inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
}

- (void)update {
    YTMULyricsDraft *draft = self.editor.draft;
    BOOL isLoaded = self.editor.player != nil, isDone = draft.next >= draft.lines.count;
    NSString *hint = LOC(@"MARK_TIMES_HINT");
    if (self.editor.hasFailed) hint = LOC(@"MARK_SONG_FAILED");
    else if (!isLoaded) hint = LOC(@"KTV_LOADING");
    else if (CACurrentMediaTime() < self.hintEnd) hint = LOC(@"MARK_TOO_EARLY");
    else if (isDone) hint = draft.missingCount == 0 ? LOC(@"MARK_DONE_HINT") : [NSString stringWithFormat:LOC(@"MARK_MISSING"), (long)draft.missingCount];
    self.hintLabel.text = hint;

    self.markButton.hidden = self.saveButton.hidden = isDone;
    self.doneButton.hidden = !isDone;
    if (!self.didStart || !self.editor.isPlaying) {
        self.actionLabel.text = LOC(self.didStart ? @"PAUSE" : @"MARK_START_HINT");
        self.nextLabel.text = LOC(self.didStart ? @"KTV_CONTINUE" : @"MARK_START");
    } else {
        self.actionLabel.text = LOC(@"MARK_NEXT");
        self.nextLabel.text = isDone ? nil : [self textOfLine:draft.lines[draft.next]];
    }
    self.markButton.accessibilityLabel = self.nextLabel.text;
    self.markButton.accessibilityHint = self.actionLabel.text;
    self.markButton.enabled = isLoaded;
    self.markButton.backgroundColor = [YTMUPlayerIcons.activeColor colorWithAlphaComponent:self.markButton.enabled ? 1 : 0.4];
    self.undoButton.enabled = isLoaded && draft.canUndo;
    self.pauseButton.enabled = isLoaded && self.didStart && draft.next > 0;
    self.slider.enabled = isLoaded;
    self.playButton.enabled = isLoaded || self.editor.hasFailed;
    NSString *icon = self.editor.hasFailed ? @"arrow.clockwise" : self.editor.isPlaying ? @"pause.fill" : @"play.fill";
    [YTMUKTVControls setTitle:nil icon:icon ofButton:self.playButton];
    self.playButton.accessibilityLabel = LOC(self.editor.hasFailed ? @"MARK_LOAD_AGAIN" : self.editor.isPlaying ? @"PAUSE" : @"PLAY");
    self.slider.maximumValue = MAX(1, self.editor.duration);
    self.durationLabel.text = [YTMUKTVControls textOfTime:self.editor.duration hasTenths:NO];
}

- (void)tick {
    BOOL isPlaying = self.editor.isPlaying, isLoaded = self.editor.player != nil, hintEnded = self.hintEnd > 0 && CACurrentMediaTime() >= self.hintEnd;
    if (isPlaying != self.wasPlaying || isLoaded != self.wasLoaded || self.editor.hasFailed != self.hadFailed || hintEnded) {
        self.wasPlaying = isPlaying;
        self.wasLoaded = isLoaded;
        self.hadFailed = self.editor.hasFailed;
        if (hintEnded) self.hintEnd = 0;
        [self update];
    }
    NSTimeInterval time = self.slider.isTracking ? self.slider.value : self.editor.time;
    if (!self.slider.isTracking) self.slider.value = time;
    NSString *text = [YTMUKTVControls textOfTime:time hasTenths:YES];
    if (![text isEqualToString:self.timeLabel.text]) self.timeLabel.text = text;

    NSInteger line = [self.editor.draft lineAtTime:self.editor.time];
    if (line == self.currentLine) return;
    self.currentLine = line;
    for (NSIndexPath *indexPath in self.tableView.indexPathsForVisibleRows) [self setUpCell:(YTMULyricsDraftCell *)[self.tableView cellForRowAtIndexPath:indexPath] line:indexPath.row];
    // Afterwards it can be watched
    BOOL isTouched = self.tableView.isDragging || self.tableView.isDecelerating;
    if (line >= 0 && isPlaying && !isTouched && self.editor.draft.next >= self.editor.draft.lines.count) {
        [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:line inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
    }
}

#pragma mark Table

- (NSString *)textOfLine:(YTMULyricsDraftLine *)line {
    return line.isPause ? [@"♪ " stringByAppendingString:LOC(@"MARK_PAUSE")] : line.text;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.editor.draft.lines.count;
}

- (void)setUpCell:(YTMULyricsDraftCell *)cell line:(NSInteger)index {
    YTMULyricsDraftLine *line = self.editor.draft.lines[index];
    BOOL isNext = index == (NSInteger)self.editor.draft.next, isCurrent = index == self.currentLine, isMissing = isnan(line.time);
    UIColor *pink = YTMUPlayerIcons.activeColor;
    cell.box.backgroundColor = isNext ? [pink colorWithAlphaComponent:0.22] : [UIColor clearColor];
    cell.timeLabel.text = isMissing ? @"–" : [YTMUKTVControls textOfTime:line.time hasTenths:YES];
    cell.timeLabel.textColor = isMissing ? [UIColor colorWithWhite:1.0 alpha:0.4] : pink;
    cell.lineLabel.text = [self textOfLine:line];
    cell.lineLabel.textColor = [UIColor colorWithWhite:1.0 alpha:isCurrent || isNext ? 1 : isMissing ? 0.45 : 0.7];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    YTMULyricsDraftCell *cell = [tableView dequeueReusableCellWithIdentifier:@"line" forIndexPath:indexPath];
    [self setUpCell:cell line:indexPath.row];
    return cell;
}

// Plays from a bit before the line, whose time can be marked again
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.editor.player) [self playFromLine:indexPath.row];
}

@end

#pragma mark - Editor

@implementation YTMULyricsEditor

- (instancetype)initWithSource:(YTMULyricsSource *)source lyrics:(YTMULyrics *)lyrics clip:(YTMUSongClip *)clip {
    YTMULyricsTextPage *page = [[YTMULyricsTextPage alloc] initWithSong:nil engine:nil];
    self = [super initWithRootViewController:page];
    if (!self) return nil;
    page.editor = self;
    self.source = source;
    self.draft = [[YTMULyricsDraft alloc] initWithLyrics:lyrics];
    self.clip = clip;
    self.seekTime = NAN;
    self.modalPresentationStyle = UIModalPresentationFullScreen;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.navigationBarHidden = YES;
    // While the user is still writing. Not in viewDidLoad, which iOS may already call before the clip is there.
    [self loadSong];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    self.interactivePopGestureRecognizer.enabled = NO; // The slider is near the edge
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(sessionDidChange:) name:AVAudioSessionInterruptionNotification object:nil];
    [center addObserver:self selector:@selector(sessionDidChange:) name:AVAudioSessionRouteChangeNotification object:nil];
}

- (void)loadSong {
    if (self.player || self.isLoading) return;
    self.isLoading = YES;
    self.hasFailed = NO;
    if (!self.clip) return [self didLoadURL:nil offset:0];
    __weak YTMULyricsEditor *weakSelf = self;
    [self.clip loadFrom:0 to:kMaxDuration completion:^(NSURL *url, NSTimeInterval offset) {
        [weakSelf didLoadURL:url offset:offset];
    }];
}

- (void)didLoadURL:(NSURL *)url offset:(NSTimeInterval)offset {
    self.isLoading = NO;
    AVURLAsset *asset = url ? [AVURLAsset URLAssetWithURL:url options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}] : nil;
    NSTimeInterval duration = asset ? CMTimeGetSeconds(asset.duration) : 0;
    if (!isfinite(duration) || duration < 1) {
        NSLog(@"[YTMusicUltimate] Lyrics editor: %@ has no audio", url);
        self.hasFailed = YES;
        return;
    }
    self.offset = offset;
    self.duration = offset + duration;
    self.player = [AVPlayer playerWithPlayerItem:[AVPlayerItem playerItemWithAsset:asset]];
}

#pragma mark Playing

- (BOOL)isPlaying {
    return self.player.rate > 0;
}

- (NSTimeInterval)time {
    if (!isnan(self.seekTime)) return self.seekTime;
    NSTimeInterval time = CMTimeGetSeconds(self.player.currentTime);
    return isfinite(time) && self.player ? MAX(0, time + self.offset) : 0;
}

- (void)seekToTime:(NSTimeInterval)time {
    if (!self.player) return;
    time = MAX(0, MIN(self.duration, time));
    self.seekTime = time;
    NSUInteger count = ++self.seekCount;
    __weak YTMULyricsEditor *weakSelf = self;
    [self.player seekToTime:CMTimeMakeWithSeconds(MAX(0, time - self.offset), 44100) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (weakSelf.seekCount == count) weakSelf.seekTime = NAN;
        });
    }];
}

- (void)play {
    if (!self.player) return;
    if (!self.timer) {
        self.wasOfflinePlaying = [YTMUOfflinePlayer sharedInstance].isPlaying;
        self.wasAppPlaying = [YTMUAutoDownloader sharedInstance].isAppPlaying;
        // First, so that pausing the app's player doesn't deactivate the session
        self.didTakeSession = !YTMUMediaControl.isSessionTaken;
        // The lock screen and headphones still belong to them
        __weak YTMULyricsEditor *weakSelf = self;
        self.timer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) {
            if (!weakSelf) return [timer invalidate];
            [weakSelf pauseOthers];
        }];
    }
    [YTMUMediaControl takeSessionWithOptions:0];
    [self pauseOthers];
    if (self.time >= self.duration - 0.2) [self seekToTime:0];
    [self.player play];
}

- (void)pause {
    [self.player pause];
}

// Not before this one is played, the song may go on while the lyrics are written
- (void)pauseOthers {
    YTMUOfflinePlayer *offlinePlayer = [YTMUOfflinePlayer sharedInstance];
    YTMUAutoDownloader *app = [YTMUAutoDownloader sharedInstance];
    if (offlinePlayer.isPlaying) [offlinePlayer pause];
    if (app.isAppPlaying) [app pauseApp];
}

// A phone call or unplugged headphones
- (void)sessionDidChange:(NSNotification *)notification {
    BOOL isInterruption = [notification.name isEqualToString:AVAudioSessionInterruptionNotification];
    NSUInteger value = [notification.userInfo[isInterruption ? AVAudioSessionInterruptionTypeKey : AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue];
    if (value != (isInterruption ? AVAudioSessionInterruptionTypeBegan : AVAudioSessionRouteChangeReasonOldDeviceUnavailable)) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self pause];
    });
}

- (void)close {
    [self pause];
    if (self.timer) {
        [self.timer invalidate];
        self.timer = nil;
        if (self.didTakeSession) [YTMUMediaControl returnSession];
        if (self.wasOfflinePlaying) [[YTMUOfflinePlayer sharedInstance] play];
        else if (self.wasAppPlaying) [[YTMUAutoDownloader sharedInstance] resumeApp];
    }
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark Saving

- (void)saveWithTimes:(BOOL)hasTimes page:(YTMUKTVPage *)page {
    if ([YTMULyrics saveWrittenText:[self.draft savedTextWithTimes:hasTimes] forSource:self.source]) {
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
        [self close];
    } else {
        [page showAlert:LOC(@"SOME_FAILED") text:nil hasSettings:NO];
    }
}

// Lyrics have times for all lines or for none
- (void)saveOnPage:(YTMUKTVPage *)page mark:(void (^)(void))mark {
    NSUInteger missing = self.draft.missingCount;
    if (missing == 0) return [self saveWithTimes:YES page:page];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:LOC(@"MARK_MISSING"), (long)missing] message:LOC(@"MARK_MISSING_DESC") preferredStyle:UIAlertControllerStyleAlert];
    if (mark) {
        [alert addAction:[UIAlertAction actionWithTitle:LOC(@"MARK_TIMES") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            mark();
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"SAVE_WITHOUT_TIMES") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self saveWithTimes:NO page:page];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    [page presentViewController:alert animated:YES completion:nil];
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

@end
