#import "YTMUKTVPages.h"
#import "YTMUBusyView.h"
#import "YTMUKTV.h"
#import "YTMUKTVControls.h"
#import "YTMUKTVLayout.h"
#import "YTMUPlayerIcons.h"
#import "YTMUVideoExport.h"
#import "Headers/Localization.h"

static const CGFloat kPreviewHeight = 300;
static const CGFloat kPreviewScale = 2;

@interface YTMUKTVCanvas : UIView
@property (nonatomic, strong) YTMUKTVLayout *layout;
@property (nonatomic) NSTimeInterval time;
@end

@implementation YTMUKTVCanvas

- (void)setTime:(NSTimeInterval)time {
    if (time == _time) return;
    _time = time;
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    [self.layout drawAtTime:self.time];
}

@end

@interface YTMUKTVMixPage () <UITextFieldDelegate>
@property (nonatomic, strong) UITextField *nameField;
@property (nonatomic) BOOL isNameNew; // Not in the preview yet
@property (nonatomic, strong) UIView *previewArea;
@property (nonatomic, strong) UIView *preview;
@property (nonatomic, strong) UIImageView *background;
@property (nonatomic, strong) YTMUKTVCanvas *canvas;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UISlider *timeSlider;
@property (nonatomic) NSTimeInterval time; // While it doesn't play
@property (nonatomic) BOOL wasPlaying; // Before the slider was touched
@property (nonatomic, strong) YTMUKTVSlider *delaySlider;
@property (nonatomic, strong) UIButton *saveButton, *shareButton;
@property (nonatomic, strong) NSURL *directory;
@property (nonatomic, strong) NSURL *exportedURL; // With the current settings
@property (nonatomic, strong) YTMUVideoExport *export;
@property (nonatomic, strong) YTMUBusyView *busyView; // Meanwhile
@end

@implementation YTMUKTVMixPage

- (void)viewDidLoad {
    [super viewDidLoad];
    [self addTitle:LOC(@"KTV_MIX") icon:@"chevron.left"];
    self.time = self.song.start;

    self.previewArea = [[UIView alloc] init];
    [self.previewArea.heightAnchor constraintEqualToConstant:kPreviewHeight].active = YES;
    self.preview = [[UIView alloc] init];
    self.preview.clipsToBounds = YES;
    self.preview.layer.cornerCurve = kCACornerCurveContinuous;
    self.background = [[UIImageView alloc] init];
    self.canvas = [[YTMUKTVCanvas alloc] init];
    self.canvas.opaque = NO;
    self.canvas.backgroundColor = [UIColor clearColor];
    self.canvas.contentScaleFactor = kPreviewScale;
    [self.preview addSubview:self.background];
    [self.preview addSubview:self.canvas];
    [self.previewArea addSubview:self.preview];

    self.playButton = [YTMUKTVControls buttonWithTitle:nil icon:@"play.fill" size:16 height:44 target:self action:@selector(togglePlaying)];
    [self.playButton.widthAnchor constraintEqualToConstant:44].active = YES;
    self.timeSlider = [[UISlider alloc] init];
    self.timeSlider.minimumValue = self.song.start;
    self.timeSlider.maximumValue = self.song.videoEnd;
    self.timeSlider.minimumTrackTintColor = [UIColor whiteColor];
    [self.timeSlider addTarget:self action:@selector(startSeeking) forControlEvents:UIControlEventTouchDown];
    [self.timeSlider addTarget:self action:@selector(seek) forControlEvents:UIControlEventValueChanged];
    [self.timeSlider addTarget:self action:@selector(endSeeking) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    UIStackView *playRow = [YTMUKTVControls stackOf:@[self.playButton, self.timeSlider] axis:UILayoutConstraintAxisHorizontal spacing:12];

    __weak YTMUKTVMixPage *weakSelf = self;
    YTMUKTVChoice *style = [[YTMUKTVChoice alloc] initWithTitles:@[LOC(@"KTV_CLASSIC"), LOC(@"KTV_LARGE")]];
    style.index = YTMUKTVLook.style;
    style.didChoose = ^(NSInteger index) {
        YTMUKTVLook.style = index;
        [weakSelf updateLayout];
    };
    YTMUKTVChoice *shape = [[YTMUKTVChoice alloc] initWithTitles:@[@"9:16", @"16:9"]];
    shape.index = YTMUKTVLook.isWide;
    shape.didChoose = ^(NSInteger index) {
        YTMUKTVLook.isWide = index;
        [weakSelf updateLayout];
    };
    UIView *space = [[UIView alloc] init];
    [space setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *look = [YTMUKTVControls stackOf:@[style, space, shape] axis:UILayoutConstraintAxisHorizontal spacing:8];

    UIStackView *scoring = [YTMUKTVControls stackOf:@[[self choice:LOC(@"KTV_BARS") isOn:YTMUKTVLook.hasStaff change:^(BOOL isOn) {
        YTMUKTVLook.hasStaff = isOn;
    }], [self choice:LOC(@"KTV_SCORE") isOn:YTMUKTVLook.hasTotal change:^(BOOL isOn) {
        YTMUKTVLook.hasTotal = isOn;
    }]] axis:UILayoutConstraintAxisHorizontal spacing:8];
    scoring.distribution = UIStackViewDistributionEqualSpacing;
    scoring.hidden = !self.score;

    UIStackView *stack = [YTMUKTVControls stackOf:@[[self nameSection], self.previewArea, playRow, look, scoring, [self mixSection]] axis:UILayoutConstraintAxisVertical spacing:14];
    UIScrollView *scroller = [[UIScrollView alloc] init];
    scroller.showsVerticalScrollIndicator = NO;
    scroller.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    UITapGestureRecognizer *recognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(endEditing)];
    recognizer.cancelsTouchesInView = NO;
    [scroller addGestureRecognizer:recognizer];
    [YTMUKTVControls pin:stack to:scroller insets:UIEdgeInsetsMake(0, 0, 12, 0)];
    self.saveButton = [YTMUKTVControls buttonWithTitle:LOC(@"SAVE_VIDEO") icon:@"square.and.arrow.down" size:16 height:52 target:self action:@selector(save)];
    self.shareButton = [YTMUKTVControls mainButtonWithTitle:LOC(@"SHARE") icon:@"square.and.arrow.up" target:self action:@selector(share)];
    UIStackView *buttons = [YTMUKTVControls stackOf:@[self.saveButton, self.shareButton] axis:UILayoutConstraintAxisHorizontal spacing:12];
    buttons.distribution = UIStackViewDistributionFillEqually;
    for (UIView *view in @[scroller, buttons]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [scroller.topAnchor constraintEqualToAnchor:self.content.topAnchor],
        [scroller.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor],
        [scroller.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor],
        [scroller.bottomAnchor constraintEqualToAnchor:buttons.topAnchor constant:-10],
        [stack.widthAnchor constraintEqualToAnchor:scroller.widthAnchor],
        [buttons.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor],
        [buttons.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor],
        [buttons.bottomAnchor constraintEqualToAnchor:self.content.bottomAnchor]
    ]];
    [self updateLayout];
}

// At the top, so that the keyboard doesn't cover it and the preview below shows the name
- (UIView *)nameSection {
    static const CGFloat kHeight = 50;
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"music.mic" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold]]];
    icon.tintColor = YTMUPlayerIcons.activeColor;
    icon.contentMode = UIViewContentModeCenter;
    [icon.widthAnchor constraintEqualToConstant:24].active = YES;

    UITextField *field = [[UITextField alloc] init];
    field.text = YTMUKTVSong.singer;
    field.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
    field.textColor = [UIColor whiteColor];
    field.tintColor = YTMUPlayerIcons.activeColor;
    field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:LOC(@"KTV_SINGER") attributes:@{
        NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.55], NSFontAttributeName: [UIFont systemFontOfSize:17 weight:UIFontWeightMedium]
    }];
    field.returnKeyType = UIReturnKeyDone;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.keyboardAppearance = UIKeyboardAppearanceDark;
    field.clearButtonMode = UITextFieldViewModeWhileEditing;
    field.accessibilityLabel = LOC(@"KTV_SINGER_TITLE");
    field.delegate = self;
    [field addTarget:self action:@selector(nameDidChange) forControlEvents:UIControlEventEditingChanged];
    [field.heightAnchor constraintEqualToConstant:kHeight].active = YES; // Can be tapped everywhere
    self.nameField = field;

    UIView *box = [[UIView alloc] init];
    box.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    box.layer.cornerRadius = 14;
    box.layer.cornerCurve = kCACornerCurveContinuous;
    box.layer.borderWidth = 1.5;
    box.layer.borderColor = [YTMUPlayerIcons.activeColor colorWithAlphaComponent:0.7].CGColor;
    [YTMUKTVControls pin:[YTMUKTVControls stackOf:@[icon, field] axis:UILayoutConstraintAxisHorizontal spacing:8] to:box insets:UIEdgeInsetsMake(0, 12, 0, 10)];
    UILabel *title = [YTMUKTVControls labelWithText:LOC(@"KTV_SINGER_TITLE") size:15 weight:UIFontWeightSemibold alpha:1];
    return [YTMUKTVControls stackOf:@[title, box] axis:UILayoutConstraintAxisVertical spacing:8];
}

- (void)nameDidChange {
    if (self.nameField.markedTextRange) return; // Not completely typed
    NSString *name = YTMUKTVSong.singer;
    YTMUKTVSong.singer = self.nameField.text;
    if ([YTMUKTVSong.singer isEqualToString:name]) return;
    self.isNameNew = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(showName) object:nil];
    [self performSelector:@selector(showName) withObject:nil afterDelay:0.4];
}

- (void)showName {
    if (!self.isNameNew) return;
    self.isNameNew = NO;
    [self updateLayout];
}

- (void)textFieldDidEndEditing:(UITextField *)field {
    [self nameDidChange];
    [self showName];
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    [field resignFirstResponder];
    return YES;
}

- (void)endEditing {
    [self.view endEditing:YES];
}

- (UIView *)choice:(NSString *)title isOn:(BOOL)isOn change:(void (^)(BOOL isOn))change {
    __weak YTMUKTVMixPage *weakSelf = self;
    YTMUKTVChoice *choice = [[YTMUKTVChoice alloc] initWithTitles:@[LOC(@"KTV_NONE"), LOC(@"KTV_ON")]];
    choice.index = isOn;
    choice.didChoose = ^(NSInteger index) {
        change(index);
        [weakSelf updateLayout];
    };
    return [YTMUKTVControls stackOf:@[[YTMUKTVControls labelWithText:title size:14 weight:UIFontWeightMedium alpha:0.7], choice] axis:UILayoutConstraintAxisHorizontal spacing:8];
}

- (UIView *)mixSection {
    __weak YTMUKTVMixPage *weakSelf = self;
    NSString *(^percent)(float) = ^NSString *(float value) {
        return [NSString stringWithFormat:@"%d%%", (int)lroundf(value * 100)];
    };
    YTMUKTVSlider *voice = [[YTMUKTVSlider alloc] initWithTitle:LOC(@"KTV_MY_VOICE") from:0 to:2 text:percent];
    voice.value = self.engine.voiceLevel;
    voice.didChange = ^(float value) {
        weakSelf.engine.voiceLevel = value;
        [weakSelf mixDidChange];
    };
    YTMUKTVSlider *music = [[YTMUKTVSlider alloc] initWithTitle:LOC(@"KTV_MUSIC") from:0 to:1.5 text:percent];
    music.value = self.engine.musicLevel;
    music.didChange = ^(float value) {
        weakSelf.engine.musicLevel = value;
        [weakSelf mixDidChange];
    };
    YTMUKTVSlider *reverb = [[YTMUKTVSlider alloc] initWithTitle:LOC(@"KTV_REVERB") from:0 to:1 text:percent];
    reverb.value = self.engine.reverb;
    reverb.didChange = ^(float value) {
        weakSelf.engine.reverb = value;
        [weakSelf mixDidChange];
    };
    self.delaySlider = [[YTMUKTVSlider alloc] initWithTitle:LOC(@"KTV_VOICE_TIME") from:-0.5 to:0.5 text:^NSString *(float value) {
        return [YTMUKTVControls textOfDelay:value];
    }];
    self.delaySlider.value = self.engine.voiceDelay;
    self.delaySlider.didChange = ^(float value) {
        weakSelf.engine.voiceDelay = round(value * 100) / 100;
        [weakSelf mixDidChange];
    };
    UIButton *alignButton = [YTMUKTVControls buttonWithTitle:LOC(@"KTV_ALIGN") icon:@"wand.and.stars" size:12 height:28 target:self action:@selector(align)];
    [(UIStackView *)self.delaySlider.accessory addArrangedSubview:alignButton];
    return [YTMUKTVControls stackOf:@[voice, music, reverb, self.delaySlider] axis:UILayoutConstraintAxisVertical spacing:10];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    __weak YTMUKTVMixPage *weakSelf = self;
    self.engine.didStop = ^{
        [weakSelf pause];
    };
}

- (void)goBack {
    [self pause];
    [self cancelExport];
    [super goBack];
}

- (void)dealloc {
    _export.isCancelled = YES;
    NSURL *directory = _directory;
    if (!directory) return;
    // Other apps may still be reading it
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [[NSFileManager defaultManager] removeItemAtURL:directory error:nil];
    });
}

#pragma mark - Preview

- (YTMUKTVLayout *)newLayout {
    YTMUKTVLayout *layout = [[YTMUKTVLayout alloc] initWithSong:self.song style:YTMUKTVLook.style isWide:YTMUKTVLook.isWide score:self.score hasStaff:YTMUKTVLook.hasStaff hasTotal:YTMUKTVLook.hasTotal];
    if (layout.peakCount > 0) layout.peaks = [self.engine peaksOfVoice:layout.peakCount];
    return layout;
}

- (void)updateLayout {
    [self settingsDidChange];
    YTMUKTVLayout *layout = [self newLayout];
    self.canvas.layout = layout;
    self.background.image = layout.background;
    [self layOutPreview];
    [self.canvas setNeedsDisplay];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layOutPreview];
}

// Drawn in its own size, and made smaller
- (void)layOutPreview {
    CGSize size = self.canvas.layout.size;
    CGFloat width = CGRectGetWidth(self.previewArea.bounds);
    if (width <= 0) width = CGRectGetWidth(self.view.bounds) - 40;
    CGFloat scale = MIN(width / size.width, kPreviewHeight / size.height);
    self.preview.transform = CGAffineTransformIdentity;
    self.preview.bounds = CGRectMake(0, 0, size.width, size.height);
    self.preview.layer.cornerRadius = 14 / scale;
    self.preview.center = CGPointMake(width / 2, kPreviewHeight / 2);
    self.preview.transform = CGAffineTransformMakeScale(scale, scale);
    self.background.frame = self.canvas.frame = self.preview.bounds;
}

- (void)setPlayIcon {
    BOOL isPlaying = self.engine.isPlaying;
    [YTMUKTVControls setTitle:nil icon:isPlaying ? @"pause.fill" : @"play.fill" ofButton:self.playButton];
    self.playButton.accessibilityLabel = LOC(isPlaying ? @"PAUSE" : @"PLAY");
}

- (void)play {
    if (self.time >= self.song.videoEnd - 0.2) self.time = self.song.start;
    [self.engine playMixFrom:self.time];
    [self setPlayIcon];
}

- (void)pause {
    if (self.engine.isPlaying) self.time = self.engine.time;
    [self.engine pause];
    [self setPlayIcon];
}

- (void)togglePlaying {
    self.engine.isPlaying ? [self pause] : [self play];
}

- (void)startSeeking {
    self.wasPlaying = self.engine.isPlaying;
    [self pause];
}

- (void)seek {
    self.time = self.timeSlider.value;
}

- (void)endSeeking {
    if (self.wasPlaying) [self play];
    self.wasPlaying = NO;
}

- (void)tick {
    if (self.engine.isPlaying) {
        self.time = MIN(self.song.videoEnd, self.engine.time);
        if (self.time >= self.song.videoEnd) [self pause];
    }
    if (!self.timeSlider.isTracking) self.timeSlider.value = self.time;
    self.canvas.time = self.time;
}

#pragma mark - Mix

- (void)mixDidChange {
    [self settingsDidChange];
}

- (void)align {
    NSTimeInterval delay = [self.engine findVoiceDelay];
    if (isnan(delay)) return [self showAlert:LOC(@"KTV_ALIGN_FAILED") text:nil hasSettings:NO];
    self.engine.voiceDelay = delay;
    self.delaySlider.value = delay;
    [[[UISelectionFeedbackGenerator alloc] init] selectionChanged];
    [self mixDidChange];
}

#pragma mark - Export

- (void)settingsDidChange {
    self.exportedURL = nil;
    [self cancelExport];
    [self showSaveTitle:LOC(@"SAVE_VIDEO") icon:@"square.and.arrow.down" isEnabled:YES];
}

- (void)showSaveTitle:(NSString *)title icon:(NSString *)icon isEnabled:(BOOL)isEnabled {
    [YTMUKTVControls setTitle:title icon:icon ofButton:self.saveButton];
    self.saveButton.userInteractionEnabled = isEnabled;
}

- (void)cancelExport {
    if (!self.export) return;
    self.export.isCancelled = YES;
    [self endExport];
}

- (void)endExport {
    self.export = nil;
    [self.busyView close];
    self.busyView = nil;
}

- (NSString *)fileName {
    NSString *name = [NSString stringWithFormat:@"%@ - %@", self.song.title, LOC(@"KTV_COVER")];
    name = [[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:\\\n"]] componentsJoinedByString:@" "];
    // File names have a limit in bytes
    while ([name lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 200) name = [name substringToIndex:[name rangeOfComposedCharacterSequenceAtIndex:name.length - 1].location];
    return [name stringByAppendingString:@".mp4"];
}

- (void)failExport {
    [self endExport];
    [self showAlert:LOC(@"VIDEO_FAILED") text:LOC(@"KTV_VIDEO_FAILED_DESC") hasSettings:NO];
}

// Only called if it worked and nothing was changed meanwhile
- (void)exportWithCompletion:(void (^)(NSURL *url))completion {
    if (self.export) return;
    [self endEditing]; // With the whole name
    [self pause];
    if (self.exportedURL) return completion(self.exportedURL);

    if (!self.directory) self.directory = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[@"ytmu_video_" stringByAppendingString:[NSUUID UUID].UUIDString]];
    NSURL *directory = [self.directory URLByAppendingPathComponent:[NSUUID UUID].UUIDString];
    [[NSFileManager defaultManager] createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *audioURL = [directory URLByAppendingPathComponent:@"audio.caf"];

    __weak YTMUKTVMixPage *weakSelf = self;
    YTMUVideoExport *export = [[YTMUVideoExport alloc] init];
    export.url = [directory URLByAppendingPathComponent:[self fileName]];
    export.progress = ^(float progress) {
        [weakSelf.busyView showTitle:LOC(@"MAKING_VIDEO") progress:0.03 + 0.97 * progress];
    };
    self.export = export;
    self.busyView = [YTMUBusyView showOn:self hint:LOC(@"VIDEO_KEEP_OPEN") cancel:^{
        [weakSelf cancelExport];
    }];
    export.progress(0);

    // Its own one, the preview draws at the same time
    YTMUKTVLayout *layout = [self newLayout];
    [layout prepareLines];
    export.size = layout.size;
    export.scale = layout.scale;
    export.bitRate = 8000000;
    export.background = layout.background;
    NSTimeInterval start = self.song.start;
    export.drawing = ^(NSTimeInterval time) {
        [layout drawAtTime:start + time];
    };
    [self.engine writeMixToURL:audioURL completion:^(BOOL success) {
        if (export.isCancelled || !weakSelf) return;
        AVURLAsset *asset = success ? [AVURLAsset URLAssetWithURL:audioURL options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}] : nil;
        AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
        if (!track) return [weakSelf failExport];
        export.asset = asset;
        export.range = track.timeRange;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            BOOL isExported = [export run];
            [[NSFileManager defaultManager] removeItemAtURL:audioURL error:nil];
            dispatch_async(dispatch_get_main_queue(), ^{
                YTMUKTVMixPage *page = weakSelf;
                if (export.isCancelled || !page) return;
                if (!isExported) return [page failExport];
                [page endExport];
                page.exportedURL = export.url;
                completion(export.url);
            });
        });
    }];
}

- (void)save {
    [self exportWithCompletion:^(NSURL *url) {
        self.saveButton.userInteractionEnabled = NO;
        // The file is only kept as long as this page
        UISaveVideoAtPathToSavedPhotosAlbum(url.path, self, @selector(video:didFinishSavingWithError:contextInfo:), (void *)CFBridgingRetain(self));
    }];
}

- (void)video:(NSString *)path didFinishSavingWithError:(NSError *)error contextInfo:(void *)contextInfo {
    CFBridgingRelease(contextInfo);
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:error ? UINotificationFeedbackTypeError : UINotificationFeedbackTypeSuccess];
    if (![path isEqualToString:self.exportedURL.path]) return; // Changed since then
    if (error) {
        [self showSaveTitle:LOC(@"SAVE_VIDEO") icon:@"square.and.arrow.down" isEnabled:YES];
        [self showAlert:LOC(@"SAVE_VIDEO_FAILED") text:LOC(@"SAVE_IMAGE_FAILED_DESC") hasSettings:YES];
    } else {
        [self showSaveTitle:LOC(@"SAVED_TO_PHOTOS") icon:@"checkmark" isEnabled:NO];
    }
}

- (void)share {
    [self exportWithCompletion:^(NSURL *url) {
        UIActivityViewController *controller = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
        controller.popoverPresentationController.sourceView = self.shareButton;
        controller.popoverPresentationController.sourceRect = self.shareButton.bounds;
        [self presentViewController:controller animated:YES completion:nil];
    }];
}

@end
