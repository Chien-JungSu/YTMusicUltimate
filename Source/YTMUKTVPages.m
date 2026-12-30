#import "YTMUKTVPages.h"
#import "YTMUBusyView.h"
#import "YTMUKTV.h"
#import "YTMUKTVControls.h"
#import "YTMUKTVLayout.h"
#import "YTMUKTVModelFile.h"
#import "YTMUGlass.h"
#import "YTMUOfflineMode.h"
#import "YTMUPlayerIcons.h"
#import "Headers/Localization.h"
#import <AVFoundation/AVFoundation.h>

static const CGFloat kMargin = 20;
static const NSTimeInterval kPreviewLead = 2.5; // Before the first line

#pragma mark - Page

// The display link keeps its target
@interface YTMUKTVTicker : NSObject
@property (nonatomic, weak) YTMUKTVPage *page;
@end

@implementation YTMUKTVTicker
- (void)tick {
    [self.page tick];
}
@end

@interface YTMUKTVPage ()
@property (nonatomic, strong) YTMUKTVSong *song;
@property (nonatomic, strong) YTMUKTVEngine *engine;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILayoutGuide *content;
@property (nonatomic, strong) CADisplayLink *displayLink;
@end

@implementation YTMUKTVPage

- (instancetype)initWithSong:(YTMUKTVSong *)song engine:(YTMUKTVEngine *)engine {
    self = [super initWithNibName:nil bundle:nil];
    if (!self) return nil;
    self.song = song;
    self.engine = engine;
    return self;
}

- (void)dealloc {
    [_displayLink invalidate];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.06 alpha:1.0];
}

- (void)addTitle:(NSString *)title icon:(NSString *)icon {
    UIButton *backButton = [YTMUKTVControls buttonWithTitle:nil icon:icon size:16 height:44 target:self action:@selector(goBack)];
    [backButton.widthAnchor constraintEqualToConstant:44].active = YES;
    backButton.accessibilityLabel = LOC(@"CANCEL");
    self.titleLabel = [YTMUKTVControls labelWithText:title size:17 weight:UIFontWeightSemibold alpha:1];
    self.content = [[UILayoutGuide alloc] init];
    [self.view addLayoutGuide:self.content];
    for (UIView *view in @[backButton, self.titleLabel]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:view];
    }
    UILayoutGuide *safeArea = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [backButton.topAnchor constraintEqualToAnchor:safeArea.topAnchor constant:6],
        [backButton.leadingAnchor constraintEqualToAnchor:safeArea.leadingAnchor constant:16],
        [self.titleLabel.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [self.titleLabel.centerYAnchor constraintEqualToAnchor:backButton.centerYAnchor],
        [self.content.topAnchor constraintEqualToAnchor:backButton.bottomAnchor constant:10],
        [self.content.bottomAnchor constraintEqualToAnchor:safeArea.bottomAnchor constant:-10],
        [self.content.leadingAnchor constraintEqualToAnchor:safeArea.leadingAnchor constant:kMargin],
        [self.content.trailingAnchor constraintEqualToAnchor:safeArea.trailingAnchor constant:-kMargin]
    ]];
}

- (void)goBack {
    [self.engine pause];
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.displayLink invalidate];
    YTMUKTVTicker *ticker = [[YTMUKTVTicker alloc] init];
    ticker.page = self;
    self.displayLink = [CADisplayLink displayLinkWithTarget:ticker selector:@selector(tick)];
    [self.displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [self.displayLink invalidate];
    self.displayLink = nil;
}

- (void)tick {
}

- (void)showAlert:(NSString *)title text:(NSString *)text hasSettings:(BOOL)hasSettings {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:text preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:hasSettings ? LOC(@"CANCEL") : LOC(@"DONE") style:UIAlertActionStyleCancel handler:nil]];
    if (hasSettings) {
        [alert addAction:[UIAlertAction actionWithTitle:LOC(@"SETTINGS") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [[UIApplication sharedApplication] openURL:[NSURL URLWithString:UIApplicationOpenSettingsURLString] options:@{} completionHandler:nil];
        }]];
    }
    [self presentViewController:alert animated:YES completion:nil];
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

@end

@implementation YTMUKTVLook

+ (NSInteger)style {
    return [[NSUserDefaults standardUserDefaults] integerForKey:@"YTMUKTVStyle"];
}

+ (void)setStyle:(NSInteger)style {
    [[NSUserDefaults standardUserDefaults] setInteger:style forKey:@"YTMUKTVStyle"];
}

+ (BOOL)isWide {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"YTMUKTVWide"];
}

+ (void)setIsWide:(BOOL)isWide {
    [[NSUserDefaults standardUserDefaults] setBool:isWide forKey:@"YTMUKTVWide"];
}

+ (BOOL)hasStaff {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"YTMUKTVStaff"];
}

+ (void)setHasStaff:(BOOL)hasStaff {
    [[NSUserDefaults standardUserDefaults] setBool:hasStaff forKey:@"YTMUKTVStaff"];
}

+ (BOOL)hasTotal {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"YTMUKTVTotal"];
}

+ (void)setHasTotal:(BOOL)hasTotal {
    [[NSUserDefaults standardUserDefaults] setBool:hasTotal forKey:@"YTMUKTVTotal"];
}

@end

static UIView *spacer(void) {
    UIView *view = [[UIView alloc] init];
    [view setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    return view;
}

#pragma mark - Preparing

typedef NS_ENUM(NSInteger, YTMUKTVPreview) {
    YTMUKTVPreviewNone,
    YTMUKTVPreviewLyrics,
    YTMUKTVPreviewKey,
    YTMUKTVPreviewBeat
};

// Taps count when the finger comes down, but the page can still be scrolled there
@interface YTMUKTVScrollView : UIScrollView
@end

@implementation YTMUKTVScrollView
- (BOOL)touchesShouldCancelInContentView:(UIView *)view {
    return YES;
}
@end

@interface YTMUKTVPreparePage () <UITextFieldDelegate>
@property (nonatomic, strong) UIScrollView *scroller;
@property (nonatomic, strong) UIStackView *stack;
@property (nonatomic, strong) UIImageView *coverView;
@property (nonatomic, strong) YTMUKTVPartView *partView;
@property (nonatomic, strong) UILabel *startLabel, *endLabel, *totalLabel;
@property (nonatomic, strong) YTMUKTVLineView *lineView;
@property (nonatomic) NSInteger shownLine; // -1 for none
@property (nonatomic, strong) UILabel *delayLabel;
@property (nonatomic, strong) UIButton *lyricsButton;
@property (nonatomic, strong) UILabel *keyLabel;
@property (nonatomic, strong) UIButton *keyButton;
@property (nonatomic, strong) UILabel *tempoLabel;
@property (nonatomic, strong) UIView *beatView;
@property (nonatomic, strong) UIButton *beatButton;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *taps;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UIView *distanceRow; // Only with the speaker
@property (nonatomic) NSInteger hintRoute;
@property (nonatomic, strong) UIButton *recordButton;
@property (nonatomic, strong) UIActivityIndicatorView *indicator;
@property (nonatomic) YTMUKTVPreview preview;
@property (nonatomic) NSTimeInterval firstBeat;
@property (nonatomic, strong) YTMUBusyView *busyView; // Until the page for singing opens
@property (nonatomic) BOOL isChangingKey; // At the end of it
@property (nonatomic) BOOL isSettingUp;
@end

@implementation YTMUKTVPreparePage

- (void)viewDidLoad {
    [super viewDidLoad];
    [self addTitle:LOC(@"KTV") icon:@"xmark"];
    self.shownLine = -1;
    self.hintRoute = -1;

    self.hintLabel = [YTMUKTVControls labelWithText:nil size:12 weight:UIFontWeightMedium alpha:0.7];
    self.hintLabel.numberOfLines = 0;
    self.hintLabel.textAlignment = NSTextAlignmentCenter;
    self.recordButton = [YTMUKTVControls mainButtonWithTitle:LOC(@"KTV_LOADING") icon:nil target:self action:@selector(startRecording)];
    self.recordButton.enabled = NO;
    self.distanceRow = [self distanceSection];
    UIStackView *bottom = [YTMUKTVControls stackOf:@[self.distanceRow, self.hintLabel, self.recordButton] axis:UILayoutConstraintAxisVertical spacing:10];

    self.scroller = [[YTMUKTVScrollView alloc] init];
    self.scroller.showsVerticalScrollIndicator = NO;
    self.scroller.alwaysBounceVertical = YES;
    self.scroller.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.scroller.delaysContentTouches = NO;
    self.stack = [YTMUKTVControls stackOf:@[
        [self songRow],
        [self title:LOC(@"KTV_PART")], [self partSection],
        [self title:LOC(@"KTV_LYRICS_TIME")], [self lyricsSection],
        [self title:LOC(@"KTV_KEY")], [self keySection],
        [self title:LOC(@"KTV_METRONOME")], [self metronomeSection],
        [self title:LOC(@"KTV_SCORING")], [self scoringSection]
    ] axis:UILayoutConstraintAxisVertical spacing:12];
    for (NSUInteger i = 0; i < self.stack.arrangedSubviews.count; i += 2) [self.stack setCustomSpacing:22 afterView:self.stack.arrangedSubviews[i]];
    [YTMUKTVControls pin:self.stack to:self.scroller insets:UIEdgeInsetsMake(4, 0, 16, 0)];

    self.indicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.indicator.color = [UIColor whiteColor];
    for (UIView *view in @[self.scroller, bottom, self.indicator]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [self.scroller.topAnchor constraintEqualToAnchor:self.content.topAnchor],
        [self.scroller.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor],
        [self.scroller.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor],
        [self.scroller.bottomAnchor constraintEqualToAnchor:bottom.topAnchor constant:-10],
        [self.stack.widthAnchor constraintEqualToAnchor:self.scroller.widthAnchor],
        [bottom.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor],
        [bottom.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor],
        [bottom.bottomAnchor constraintEqualToAnchor:self.content.bottomAnchor],
        [self.indicator.centerXAnchor constraintEqualToAnchor:self.partView.centerXAnchor],
        [self.indicator.centerYAnchor constraintEqualToAnchor:self.partView.centerYAnchor]
    ]];
    [self.scroller addGestureRecognizer:[self tapToEndEditing]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillChangeFrameNotification object:nil];

    __weak YTMUKTVPreparePage *weakSelf = self;
    self.engine.didStop = ^{
        [weakSelf stopPreview];
    };
    [self update];
    [self load];
}

- (UIGestureRecognizer *)tapToEndEditing {
    UITapGestureRecognizer *recognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(endEditing)];
    recognizer.cancelsTouchesInView = NO;
    return recognizer;
}

- (void)endEditing {
    [self.view endEditing:YES];
}

- (void)keyboardWillChange:(NSNotification *)notification {
    CGRect frame = [self.view convertRect:[notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    CGFloat covered = MAX(0, CGRectGetMaxY(self.scroller.frame) - CGRectGetMinY(frame));
    self.scroller.contentInset = UIEdgeInsetsMake(0, 0, covered, 0);
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    __weak YTMUKTVPreparePage *weakSelf = self;
    self.engine.didStop = ^{
        [weakSelf stopPreview];
    };
    [self update];
}

- (void)goBack {
    [self stopPreview];
    [self stopPreparing];
    [(YTMUKTV *)self.navigationController close];
}

- (void)load {
    [self.indicator startAnimating];
    self.stack.userInteractionEnabled = NO;
    __weak YTMUKTVPreparePage *weakSelf = self;
    [self.song loadWithCompletion:^(BOOL success) {
        YTMUKTVPreparePage *page = weakSelf;
        if (!page) return;
        [page.indicator stopAnimating];
        if (!success) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil message:LOC(@"VIDEO_SONG_FAILED") preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:LOC(@"DONE") style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
                [weakSelf goBack];
            }]];
            [page presentViewController:alert animated:YES completion:nil];
            return;
        }
        page.stack.userInteractionEnabled = YES;
        [page.partView refresh];
        [page partDidChange];
    }];
}

#pragma mark Sections

- (UILabel *)title:(NSString *)title {
    UILabel *label = [YTMUKTVControls labelWithText:title size:14 weight:UIFontWeightSemibold alpha:0.65];
    return label;
}

- (UIView *)songRow {
    self.coverView = [[UIImageView alloc] init];
    self.coverView.contentMode = UIViewContentModeScaleAspectFill;
    self.coverView.clipsToBounds = YES;
    self.coverView.layer.cornerRadius = 8;
    self.coverView.backgroundColor = [UIColor colorWithWhite:0.2 alpha:1.0];
    [self.coverView.widthAnchor constraintEqualToConstant:64].active = YES;
    [self.coverView.heightAnchor constraintEqualToConstant:64].active = YES;

    UITextField *nameField = [[UITextField alloc] init];
    nameField.text = YTMUKTVSong.singer;
    nameField.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    nameField.textColor = [UIColor whiteColor];
    nameField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:LOC(@"KTV_SINGER") attributes:@{NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.45]}];
    nameField.returnKeyType = UIReturnKeyDone;
    nameField.autocorrectionType = UITextAutocorrectionTypeNo;
    nameField.clearButtonMode = UITextFieldViewModeWhileEditing;
    nameField.delegate = self;
    [nameField addTarget:self action:@selector(nameDidChange:) forControlEvents:UIControlEventEditingChanged];
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"music.mic" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold]]];
    icon.tintColor = [UIColor colorWithWhite:1.0 alpha:0.6];
    [icon setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UILabel *titleLabel = [YTMUKTVControls labelWithText:self.song.title size:18 weight:UIFontWeightBold alpha:1];
    UILabel *artistLabel = [YTMUKTVControls labelWithText:self.song.artist size:14 weight:UIFontWeightRegular alpha:0.65];
    UIStackView *nameRow = [YTMUKTVControls stackOf:@[icon, nameField] axis:UILayoutConstraintAxisHorizontal spacing:6];
    UIStackView *texts = [YTMUKTVControls stackOf:@[titleLabel, artistLabel, nameRow] axis:UILayoutConstraintAxisVertical spacing:3];
    return [YTMUKTVControls stackOf:@[self.coverView, texts] axis:UILayoutConstraintAxisHorizontal spacing:14];
}

- (UIButton *)stepButton:(NSString *)icon size:(CGFloat)size label:(NSString *)label action:(SEL)action {
    UIButton *button = [YTMUKTVControls buttonWithTitle:nil icon:icon size:size > 40 ? 16 : 12 height:size target:self action:action];
    [button.widthAnchor constraintEqualToConstant:size].active = YES;
    button.accessibilityLabel = label;
    [YTMUKTVControls repeatButton:button];
    return button;
}

- (UIView *)partSection {
    self.partView = [[YTMUKTVPartView alloc] initWithSong:self.song];
    self.partView.time = NAN;
    [self.partView.heightAnchor constraintEqualToConstant:76].active = YES;
    __weak YTMUKTVPreparePage *weakSelf = self;
    self.partView.didChange = ^{
        [weakSelf partDidChange];
    };

    self.startLabel = [YTMUKTVControls labelWithText:nil size:14 weight:UIFontWeightSemibold alpha:1];
    self.endLabel = [YTMUKTVControls labelWithText:nil size:14 weight:UIFontWeightSemibold alpha:1];
    self.totalLabel = [YTMUKTVControls labelWithText:nil size:13 weight:UIFontWeightMedium alpha:0.6];
    UIStackView *times = [YTMUKTVControls stackOf:@[
        [self stepButton:@"minus" size:30 label:@"−0.1" action:@selector(moveStartBack)], self.startLabel, [self stepButton:@"plus" size:30 label:@"+0.1" action:@selector(moveStartForward)],
        spacer(),
        [self stepButton:@"minus" size:30 label:@"−0.1" action:@selector(moveEndBack)], self.endLabel, [self stepButton:@"plus" size:30 label:@"+0.1" action:@selector(moveEndForward)]
    ] axis:UILayoutConstraintAxisHorizontal spacing:6];
    UIStackView *buttons = [YTMUKTVControls stackOf:@[
        [YTMUKTVControls buttonWithTitle:LOC(@"KTV_START_LINE") icon:nil size:13 height:36 target:self action:@selector(chooseStartLine:)],
        [YTMUKTVControls buttonWithTitle:LOC(@"KTV_END_LINE") icon:nil size:13 height:36 target:self action:@selector(chooseEndLine:)],
        [YTMUKTVControls buttonWithTitle:LOC(@"KTV_ALL") icon:nil size:13 height:36 target:self action:@selector(chooseAll)],
        spacer()
    ] axis:UILayoutConstraintAxisHorizontal spacing:8];
    self.totalLabel.textAlignment = NSTextAlignmentCenter;
    return [YTMUKTVControls stackOf:@[self.partView, times, self.totalLabel, buttons] axis:UILayoutConstraintAxisVertical spacing:10];
}

- (UIView *)lyricsSection {
    self.lineView = [[YTMUKTVLineView alloc] init];
    self.lineView.isCentered = YES;
    [self.lineView.heightAnchor constraintEqualToConstant:84].active = YES;
    self.delayLabel = [YTMUKTVControls labelWithText:nil size:16 weight:UIFontWeightSemibold alpha:1];
    self.delayLabel.textAlignment = NSTextAlignmentCenter;
    UIStackView *delay = [YTMUKTVControls stackOf:@[
        [self stepButton:@"minus" size:44 label:@"−0.1" action:@selector(makeLyricsEarlier)], self.delayLabel, [self stepButton:@"plus" size:44 label:@"+0.1" action:@selector(makeLyricsLater)]
    ] axis:UILayoutConstraintAxisHorizontal spacing:8];
    self.lyricsButton = [YTMUKTVControls buttonWithTitle:LOC(@"KTV_PREVIEW") icon:@"play.fill" size:14 height:42 target:self action:@selector(toggleLyricsPreview)];
    UIButton *tapButton = [YTMUKTVControls buttonWithTitle:LOC(@"KTV_TAP") icon:@"hand.tap" size:14 height:42 target:nil action:nil];
    [tapButton addTarget:self action:@selector(tapFirstWord) forControlEvents:UIControlEventTouchDown];
    UIStackView *buttons = [YTMUKTVControls stackOf:@[self.lyricsButton, tapButton] axis:UILayoutConstraintAxisVertical spacing:8];
    return [YTMUKTVControls cardAround:[YTMUKTVControls stackOf:@[self.lineView, delay, buttons] axis:UILayoutConstraintAxisVertical spacing:12]];
}

- (UIView *)keySection {
    self.keyLabel = [YTMUKTVControls labelWithText:nil size:24 weight:UIFontWeightBold alpha:1];
    self.keyLabel.textAlignment = NSTextAlignmentCenter;
    UIStackView *key = [YTMUKTVControls stackOf:@[
        [self stepButton:@"minus" size:44 label:@"−1" action:@selector(lowerKey)], self.keyLabel, [self stepButton:@"plus" size:44 label:@"+1" action:@selector(raiseKey)]
    ] axis:UILayoutConstraintAxisHorizontal spacing:8];
    self.keyButton = [YTMUKTVControls buttonWithTitle:LOC(@"KTV_PREVIEW") icon:@"play.fill" size:14 height:42 target:self action:@selector(toggleKeyPreview)];
    UILabel *hint = [YTMUKTVControls labelWithText:LOC(@"KTV_KEY_HINT") size:12 weight:UIFontWeightRegular alpha:0.6];
    hint.numberOfLines = 0;
    return [YTMUKTVControls cardAround:[YTMUKTVControls stackOf:@[key, self.keyButton, hint] axis:UILayoutConstraintAxisVertical spacing:12]];
}

- (UIView *)metronomeSection {
    self.taps = [NSMutableArray array];
    self.tempoLabel = [YTMUKTVControls labelWithText:nil size:24 weight:UIFontWeightBold alpha:1];
    self.tempoLabel.textAlignment = NSTextAlignmentCenter;
    self.beatView = [[UIView alloc] init];
    self.beatView.backgroundColor = YTMUPlayerIcons.activeColor;
    self.beatView.layer.cornerRadius = 6;
    self.beatView.alpha = 0.2;
    [self.beatView.widthAnchor constraintEqualToConstant:12].active = YES;
    [self.beatView.heightAnchor constraintEqualToConstant:12].active = YES;
    UIStackView *tempoText = [YTMUKTVControls stackOf:@[self.beatView, self.tempoLabel] axis:UILayoutConstraintAxisHorizontal spacing:10];
    UIView *left = [[UIView alloc] init], *right = [[UIView alloc] init];
    UIStackView *tempo = [YTMUKTVControls stackOf:@[
        [self stepButton:@"minus" size:44 label:@"−1 BPM" action:@selector(makeSlower)], left, tempoText, right, [self stepButton:@"plus" size:44 label:@"+1 BPM" action:@selector(makeFaster)]
    ] axis:UILayoutConstraintAxisHorizontal spacing:0];
    [left.widthAnchor constraintEqualToAnchor:right.widthAnchor].active = YES;

    UIButton *tapButton = [YTMUKTVControls buttonWithTitle:LOC(@"KTV_TAP_TEMPO") icon:@"hand.tap" size:14 height:42 target:nil action:nil];
    [tapButton addTarget:self action:@selector(tapBeat) forControlEvents:UIControlEventTouchDown];
    UIStackView *corrections = [YTMUKTVControls stackOf:@[
        [YTMUKTVControls buttonWithTitle:@"½" icon:nil size:14 height:38 target:self action:@selector(halveTempo)],
        [YTMUKTVControls buttonWithTitle:@"×2" icon:nil size:14 height:38 target:self action:@selector(doubleTempo)],
        [YTMUKTVControls buttonWithTitle:LOC(@"KTV_FIND_TEMPO") icon:@"wand.and.stars" size:14 height:38 target:self action:@selector(findTempo)],
        spacer()
    ] axis:UILayoutConstraintAxisHorizontal spacing:8];

    YTMUKTVChoice *countIn = [[YTMUKTVChoice alloc] initWithTitles:@[LOC(@"KTV_NONE"), @"4", @"8"]];
    countIn.index = self.song.countIn / 4;
    __weak YTMUKTVPreparePage *weakSelf = self;
    countIn.didChoose = ^(NSInteger index) {
        weakSelf.song.countIn = 4 * index;
    };
    UIStackView *countInRow = [YTMUKTVControls stackOf:@[[YTMUKTVControls labelWithText:LOC(@"KTV_COUNT_IN") size:15 weight:UIFontWeightMedium alpha:1], spacer(), countIn] axis:UILayoutConstraintAxisHorizontal spacing:8];

    self.beatButton = [YTMUKTVControls buttonWithTitle:LOC(@"KTV_PREVIEW_BEAT") icon:@"metronome" size:14 height:42 target:self action:@selector(toggleBeatPreview)];
    UILabel *hint = [YTMUKTVControls labelWithText:LOC(@"KTV_METRONOME_HINT") size:12 weight:UIFontWeightRegular alpha:0.6];
    hint.numberOfLines = 0;
    return [YTMUKTVControls cardAround:[YTMUKTVControls stackOf:@[tempo, corrections, tapButton, self.beatButton, countInRow, hint] axis:UILayoutConstraintAxisVertical spacing:12]];
}

- (UIView *)distanceSection {
    YTMUKTVChoice *choice = [[YTMUKTVChoice alloc] initWithTitles:@[LOC(@"KTV_FAR"), LOC(@"KTV_CLOSE")]];
    choice.index = YTMUKTVEngine.isCloseToPhone;
    __weak YTMUKTVPreparePage *weakSelf = self;
    choice.didChoose = ^(NSInteger index) {
        YTMUKTVEngine.isCloseToPhone = index;
        [weakSelf showHint];
    };
    return [YTMUKTVControls stackOf:@[[YTMUKTVControls labelWithText:LOC(@"KTV_DISTANCE") size:14 weight:UIFontWeightMedium alpha:0.7], spacer(), choice] axis:UILayoutConstraintAxisHorizontal spacing:8];
}

- (UIView *)scoringSection {
    YTMUKTVChoice *choice = [[YTMUKTVChoice alloc] initWithTitles:@[LOC(@"KTV_NONE"), LOC(@"KTV_ON")]];
    choice.index = YTMUKTVScore.isOn;
    choice.didChoose = ^(NSInteger index) {
        YTMUKTVScore.isOn = index;
    };
    UILabel *hint = [YTMUKTVControls labelWithText:LOC(@"KTV_SCORING_HINT") size:12 weight:UIFontWeightRegular alpha:0.6];
    hint.numberOfLines = 0;
    return [YTMUKTVControls stackOf:@[[YTMUKTVControls stackOf:@[choice, spacer()] axis:UILayoutConstraintAxisHorizontal spacing:8], hint] axis:UILayoutConstraintAxisVertical spacing:10];
}

- (void)nameDidChange:(UITextField *)field {
    YTMUKTVSong.singer = field.text;
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    [field resignFirstResponder];
    return YES;
}

#pragma mark State

- (void)update {
    self.coverView.image = self.song.cover;
    self.startLabel.text = [YTMUKTVControls textOfTime:self.song.start hasTenths:YES];
    self.endLabel.text = [YTMUKTVControls textOfTime:self.song.end hasTenths:YES];
    self.totalLabel.text = [NSString stringWithFormat:LOC(@"KTV_TOTAL"), [YTMUKTVControls textOfTime:self.song.end - self.song.start hasTenths:NO]];
    self.delayLabel.text = [YTMUKTVControls textOfDelay:self.song.lyricsDelay];
    self.keyLabel.text = [YTMUKTVControls textOfKey:self.song.key];
    [YTMUKTVControls setTitle:LOC(self.preview == YTMUKTVPreviewKey ? @"KTV_STOP" : @"KTV_PREVIEW") icon:self.preview == YTMUKTVPreviewKey ? @"stop.fill" : @"play.fill" ofButton:self.keyButton];
    self.tempoLabel.text = self.song.tempo > 0 ? [NSString stringWithFormat:@"%g BPM", self.song.tempo] : @"– BPM";
    [YTMUKTVControls setTitle:LOC(self.preview == YTMUKTVPreviewLyrics ? @"KTV_STOP" : @"KTV_PREVIEW") icon:self.preview == YTMUKTVPreviewLyrics ? @"stop.fill" : @"play.fill" ofButton:self.lyricsButton];
    [YTMUKTVControls setTitle:LOC(self.preview == YTMUKTVPreviewBeat ? @"KTV_STOP" : @"KTV_PREVIEW_BEAT") icon:self.preview == YTMUKTVPreviewBeat ? @"stop.fill" : @"metronome" ofButton:self.beatButton];
    BOOL isLoaded = self.song.duration > 0;
    self.recordButton.enabled = isLoaded;
    [YTMUKTVControls setTitle:LOC(isLoaded ? @"KTV_RECORD" : @"KTV_LOADING") icon:isLoaded ? @"mic.fill" : nil ofButton:self.recordButton];
}

- (void)stopPreparing {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(prepareKey) object:nil];
    if (!self.busyView) return;
    [self.song cancelSeparation];
    [self.song cancelKeyChange];
    self.isChangingKey = NO;
    [self.busyView close];
    self.busyView = nil;
}

- (void)partDidChange {
    [self stopPreparing];
    [self stopPreview];
    [self showLine:self.song.linesInPart.length > 0 ? self.song.linesInPart.location : -1];
    [self.partView setNeedsDisplay];
    [self update];
}

- (void)showLine:(NSInteger)line {
    CGFloat width = CGRectGetWidth(self.lineView.bounds);
    if (width <= 0) width = CGRectGetWidth(self.view.bounds) - 2 * kMargin - 32;
    self.shownLine = line;
    self.lineView.progress = 0;
    self.lineView.picture = line >= 0 && width > 0 ? [YTMUKTVPicture pictureOfLine:self.song.lines[line] fontSize:26 width:width maxHeight:84 scale:UIScreen.mainScreen.scale] : nil;
}

- (void)moveStartBy:(NSTimeInterval)start endBy:(NSTimeInterval)end {
    [self.song setStart:MIN(self.song.start + start, self.song.end - 3) end:self.song.end + end];
    [self partDidChange];
}

- (void)moveStartBack {
    [self moveStartBy:-0.1 endBy:0];
}

- (void)moveStartForward {
    [self moveStartBy:0.1 endBy:0];
}

- (void)moveEndBack {
    [self moveStartBy:0 endBy:-0.1];
}

- (void)moveEndForward {
    [self moveStartBy:0 endBy:0.1];
}

- (void)chooseAll {
    [self.song chooseAll];
    [self partDidChange];
}

- (void)chooseLineFrom:(UIView *)button title:(NSString *)title first:(NSUInteger)first handler:(void (^)(NSUInteger line))handler {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [self.song.lines enumerateObjectsUsingBlock:^(YTMUKTVLine *line, NSUInteger index, BOOL *stop) {
        if (index < first) return;
        NSString *text = [NSString stringWithFormat:@"%@  %@", [YTMUKTVControls textOfTime:[self.song startOfLine:index] hasTenths:NO], line.text];
        [sheet addAction:[UIAlertAction actionWithTitle:text style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            handler(index);
            [self partDidChange];
        }]];
    }];
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = button;
    sheet.popoverPresentationController.sourceRect = button.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)chooseStartLine:(UIButton *)button {
    [self chooseLineFrom:button title:LOC(@"KTV_START_LINE") first:0 handler:^(NSUInteger line) {
        [self.song startAtLine:line];
    }];
}

- (void)chooseEndLine:(UIButton *)button {
    // Not before the start
    [self chooseLineFrom:button title:LOC(@"KTV_END_LINE") first:self.song.linesInPart.location handler:^(NSUInteger line) {
        [self.song endAfterLine:line];
    }];
}

#pragma mark Preview

- (void)stopPreview {
    [self.engine pause];
    self.preview = YTMUKTVPreviewNone;
    self.partView.time = NAN;
    self.beatView.alpha = 0.2;
    [self update];
}

- (void)play:(YTMUKTVPreview)preview from:(NSTimeInterval)time clicks:(NSData *)clicks {
    BOOL isPlaying = preview == YTMUKTVPreviewKey ? [self.engine playSongInKeyFrom:time] : [self.engine playSongFrom:time clicks:clicks];
    self.preview = isPlaying ? preview : YTMUKTVPreviewNone;
    self.firstBeat = self.song.start + self.song.firstBeat;
    [self update];
}

- (void)toggleLyricsPreview {
    if (self.preview == YTMUKTVPreviewLyrics) return [self stopPreview];
    NSRange lines = self.song.linesInPart;
    if (lines.length == 0) return;
    [self showLine:lines.location];
    [self play:YTMUKTVPreviewLyrics from:MAX(0, [self.song startOfLine:lines.location] - kPreviewLead) clicks:nil];
}

- (void)toggleBeatPreview {
    if (self.preview == YTMUKTVPreviewBeat) return [self stopPreview];
    [self play:YTMUKTVPreviewBeat from:self.song.start clicks:[self.song clicksForAll]];
}

- (void)tick {
    [self updateHint];
    if (self.coverView.image != self.song.cover) self.coverView.image = self.song.cover; // It is loaded meanwhile
    if (self.preview == YTMUKTVPreviewNone) return;
    NSTimeInterval time = self.engine.time;
    self.partView.time = time;
    if (time >= self.song.duration || (self.preview != YTMUKTVPreviewLyrics && time >= self.song.end)) return [self stopPreview];

    double beat = 60 / self.song.tempo, phase = (time - self.firstBeat) / beat;
    self.beatView.alpha = 0.2 + 0.8 * MAX(0, 1 - 2.5 * (phase - floor(phase)));
    if (self.preview != YTMUKTVPreviewLyrics || self.shownLine < 0) return;
    // Stays a bit longer, so that lyrics that are too early can still be tapped
    NSInteger next = self.shownLine + 1;
    if (next < (NSInteger)self.song.lines.count && time > [self.song startOfLine:next]) [self showLine:next];
    self.lineView.progress = [self.song progressOfLine:self.shownLine atTime:time];
}

- (void)changeLyricsDelayBy:(NSTimeInterval)change {
    self.song.lyricsDelay = round((self.song.lyricsDelay + change) * 10) / 10;
    [self update];
}

- (void)makeLyricsEarlier {
    [self changeLyricsDelayBy:-0.1];
}

- (void)makeLyricsLater {
    [self changeLyricsDelayBy:0.1];
}

// The line that is shown starts now
- (void)tapFirstWord {
    if (self.preview != YTMUKTVPreviewLyrics) return [self toggleLyricsPreview];
    if (self.shownLine < 0) return;
    // If the lyrics are late, it is still the line before, whose time is far away then
    NSTimeInterval time = self.engine.time, delay = time - self.song.lines[self.shownLine].time;
    if (self.shownLine + 1 < (NSInteger)self.song.lines.count) {
        NSTimeInterval nextDelay = time - self.song.lines[self.shownLine + 1].time;
        if (fabs(nextDelay - self.song.lyricsDelay) < fabs(delay - self.song.lyricsDelay)) {
            delay = nextDelay;
            [self showLine:self.shownLine + 1];
        }
    }
    self.song.lyricsDelay = delay;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    [self update];
}

#pragma mark Key

- (void)changeKeyBy:(NSInteger)change {
    self.song.key += change;
    [self.engine keyDidChange];
    [self update];
    if (!self.isChangingKey) return;
    // Again with this one, but not for each step
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(prepareKey) object:nil];
    [self performSelector:@selector(prepareKey) withObject:nil afterDelay:0.5];
}

- (void)lowerKey {
    [self changeKeyBy:-1];
}

- (void)raiseKey {
    [self changeKeyBy:1];
}

- (void)toggleKeyPreview {
    if (self.preview == YTMUKTVPreviewKey) return [self stopPreview];
    // Where somebody sings
    NSRange lines = self.song.linesInPart;
    [self play:YTMUKTVPreviewKey from:lines.length > 0 ? MAX(self.song.start, [self.song startOfLine:lines.location] - 1) : self.song.start clicks:nil];
}

#pragma mark Metronome

- (void)tempoDidChange {
    [self update];
    if (self.preview == YTMUKTVPreviewBeat) [self play:YTMUKTVPreviewBeat from:self.engine.time clicks:[self.song clicksForAll]];
}

- (void)makeSlower {
    self.song.tempo = ceil(self.song.tempo) - 1;
    [self tempoDidChange];
}

- (void)makeFaster {
    self.song.tempo = floor(self.song.tempo) + 1;
    [self tempoDidChange];
}

- (void)halveTempo {
    if (self.song.tempo >= 60) self.song.tempo /= 2;
    [self tempoDidChange];
}

- (void)doubleTempo {
    if (self.song.tempo <= 150) self.song.tempo *= 2;
    [self tempoDidChange];
}

- (void)findTempo {
    [self.song findTempo];
    [self tempoDidChange];
}

// To the song, which starts with the first tap
- (void)tapBeat {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    NSTimeInterval now = CACurrentMediaTime();
    if (self.preview != YTMUKTVPreviewLyrics) {
        // Without the clicks of the old tempo
        [self.taps removeAllObjects];
        [self showLine:self.song.linesInPart.length > 0 ? self.song.linesInPart.location : -1];
        return [self play:YTMUKTVPreviewLyrics from:self.preview == YTMUKTVPreviewBeat ? self.engine.time : self.song.start clicks:nil];
    }
    if (self.taps.count > 0 && now - self.taps.lastObject.doubleValue > 2.2) [self.taps removeAllObjects];
    [self.taps addObject:@(now)];
    if (self.taps.count > 16) [self.taps removeObjectAtIndex:0];
    if (self.taps.count < 4) return;
    NSTimeInterval beat = (now - self.taps.firstObject.doubleValue) / (self.taps.count - 1);
    self.song.tempo = round(60 / beat);
    self.firstBeat = self.song.start + self.song.firstBeat;
    [self update];
}

#pragma mark Recording

- (void)updateHint {
    YTMUKTVRoute route = YTMUKTVEngine.route;
    if (route == self.hintRoute) return;
    self.hintRoute = route;
    [self showHint];
}

- (void)showHint {
    YTMUKTVRoute route = self.hintRoute;
    self.distanceRow.hidden = route != YTMUKTVRouteSpeaker;
    self.hintLabel.text = LOC(route == YTMUKTVRouteWired ? @"KTV_HINT_WIRED" : route == YTMUKTVRouteWireless ? @"KTV_HINT_WIRELESS" : YTMUKTVEngine.isCloseToPhone ? @"KTV_HINT_SPEAKER" : @"KTV_HINT_FAR");
    self.hintLabel.textColor = route == YTMUKTVRouteSpeaker ? [UIColor colorWithRed:1.0 green:0.75 blue:0.55 alpha:1.0] : [UIColor colorWithWhite:1.0 alpha:0.7];
}

- (void)startRecording {
    if (self.busyView) return;
    [self stopPreview];
    [self.view endEditing:YES];
    [[AVAudioSession sharedInstance] requestRecordPermission:^(BOOL isGranted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            isGranted ? [self getModel] : [self showAlert:LOC(@"KTV_NO_MICROPHONE") text:LOC(@"KTV_NO_MICROPHONE_DESC") hasSettings:YES];
        });
    }];
}

// Asks once after each launch
- (void)getModel {
    static BOOL isUnwanted;
    if (!YTMUKTVScore.isOn || isUnwanted || YTMUKTVModelFile.weights) return [self separate];
    [self askForModel:LOC(@"KTV_MODEL") skip:^{
        isUnwanted = YES;
    }];
}

- (void)askForModel:(NSString *)title skip:(void (^)(void))skip {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:LOC(@"KTV_MODEL_DESC") preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction *download = [UIAlertAction actionWithTitle:LOC(@"KTV_MODEL_DOWNLOAD") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self downloadModel:skip];
    }];
    [alert addAction:download];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"KTV_MODEL_SKIP") style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        skip();
        [self separate];
    }]];
    alert.preferredAction = download;
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)downloadModel:(void (^)(void))skip {
    if (YTMUOfflineMode.isOffline) return [self askForModel:LOC(@"KTV_MODEL_FAILED") skip:skip];
    [self startPreparing:LOC(@"KTV_MODEL_LOADING")];
    __weak YTMUKTVPreparePage *weakSelf = self;
    __weak YTMUBusyView *busyView = self.busyView;
    [YTMUKTVModelFile downloadWithProgress:^(float progress) {
        [busyView showTitle:LOC(@"KTV_MODEL_LOADING") progress:progress];
    } completion:^(BOOL success) {
        YTMUKTVPreparePage *page = weakSelf;
        if (!busyView || page.busyView != busyView) return; // Cancelled, but it may be needed later
        if (success) return [page separate];
        [page stopPreparing];
        [page askForModel:LOC(@"KTV_MODEL_FAILED") skip:skip];
    }];
}

- (void)startPreparing:(NSString *)text {
    if (!self.busyView) {
        __weak YTMUKTVPreparePage *weakSelf = self;
        self.busyView = [YTMUBusyView showOn:self hint:LOC(@"BUSY_KEEP_OPEN") cancel:^{
            [weakSelf stopPreparing];
        }];
    }
    [self showProgress:0 of:text];
}

- (void)separate {
    [self startPreparing:LOC(@"KTV_SEPARATING")];
    __weak YTMUKTVPreparePage *weakSelf = self;
    [self.song separateWithProgress:^(float progress, BOOL isFindingNotes) {
        [weakSelf showProgress:progress of:LOC(isFindingNotes ? @"KTV_FINDING_NOTES" : @"KTV_SEPARATING")];
    } completion:^(BOOL success) {
        success ? [weakSelf prepareKey] : [weakSelf endPreparing:LOC(@"VOCALS_FAILED")];
    }];
}

- (void)prepareKey {
    self.isChangingKey = YES;
    __weak YTMUKTVPreparePage *weakSelf = self;
    [self.song changeKeyWithProgress:^(float progress) {
        [weakSelf showProgress:progress of:LOC(@"KTV_CHANGING_KEY")];
    } completion:^(BOOL success) {
        [weakSelf endPreparing:success ? nil : LOC(@"KTV_KEY_FAILED")];
    }];
}

- (void)showProgress:(float)progress of:(NSString *)text {
    [self.busyView showTitle:text progress:progress];
}

- (void)endPreparing:(NSString *)error {
    self.isChangingKey = NO;
    [self.busyView close];
    self.busyView = nil;
    [self stopPreview];
    if (error) return [self showAlert:error text:nil hasSettings:NO];
    [self.navigationController pushViewController:[[YTMUKTVSingPage alloc] initWithSong:self.song engine:self.engine] animated:YES];
}

@end
