#import "YTMULyricsCard.h"
#import "YTMULyricsDesign.h"
#import "YTMULyricsVideo.h"
#import "YTMUGlass.h"
#import "Headers/Localization.h"

static const CGFloat kColorSize = 40;

static UIColor *colorOf(NSUInteger rgb) {
    return [UIColor colorWithRed:(rgb >> 16 & 0xff) / 255.0 green:(rgb >> 8 & 0xff) / 255.0 blue:(rgb & 0xff) / 255.0 alpha:1.0];
}

// Its average, dark enough for white text
static UIColor *colorOfCover(UIImage *cover) {
    uint8_t pixel[4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixel, 1, 1, 8, 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return nil;
    CGContextSetInterpolationQuality(context, kCGInterpolationMedium);
    CGContextDrawImage(context, CGRectMake(0, 0, 1, 1), cover.CGImage);
    CGContextRelease(context);

    CGFloat hue = 0, saturation = 0, brightness = 0;
    [colorOf((NSUInteger)pixel[0] << 16 | (NSUInteger)pixel[1] << 8 | pixel[2]) getHue:&hue saturation:&saturation brightness:&brightness alpha:nil];
    return [UIColor colorWithHue:hue saturation:MIN(saturation * 1.4, 0.8) brightness:MAX(0.25, MIN(brightness, 0.45)) alpha:1.0];
}

@interface YTMULyricsCard () <UIScrollViewDelegate>
@property (nonatomic, copy) NSArray<YTMULyricsLineView *> *lines;
@property (nonatomic, copy) NSString *songTitle;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, strong) UIImage *cover;
@property (nonatomic, strong) NSMutableArray<UIColor *> *colors; // The first one is that of the cover
@property (nonatomic) NSUInteger colorIndex;
@property (nonatomic, strong) UIStackView *colorButtons;
@property (nonatomic, strong) UIImageView *preview;
@property (nonatomic, strong) UIScrollView *pager; // The picture and the video, if there is one
@property (nonatomic, strong) UIPageControl *pageControl;
@property (nonatomic, strong) YTMULyricsVideoView *videoView;
@property (nonatomic, strong) UIButton *saveButton;
@property (nonatomic, strong) UIButton *shareButton;
@property (nonatomic) BOOL isExporting;
@end

@implementation YTMULyricsCard

- (instancetype)initWithLines:(NSArray<YTMULyricsLineView *> *)lines title:(NSString *)title artist:(NSString *)artist {
    self = [super initWithNibName:nil bundle:nil];
    if (!self) return nil;
    self.lines = lines;
    self.songTitle = title;
    self.artist = artist;
    self.colors = [NSMutableArray arrayWithObject:colorOf(0x3a3a3c)];
    for (NSNumber *color in @[@0x66000e, @0xff5257, @0xffffff, @0x0f0f0f, @0x07403c, @0x083a85, @0xe05b52, @0xaff5a4]) {
        [self.colors addObject:colorOf(color.unsignedIntegerValue)];
    }
    self.modalPresentationStyle = UIModalPresentationPageSheet;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    return self;
}

- (void)loadCoverFromURL:(NSURL *)url {
    if (!url) return;
    [[[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        UIImage *cover = data ? [UIImage imageWithData:data] : nil;
        if (!cover.CGImage) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            self.cover = cover;
            self.colors[0] = colorOfCover(cover) ?: self.colors[0];
            [self update];
        });
    }] resume];
}

#pragma mark - Picture

- (YTMULyricsDesign *)design {
    YTMULyricsDesign *design = [[YTMULyricsDesign alloc] init];
    design.title = self.songTitle;
    design.artist = self.artist;
    design.cover = self.cover;
    design.background = self.colors[self.colorIndex];
    return design;
}

- (UIImage *)pictureWithRadius:(CGFloat)radius {
    YTMULyricsDesign *design = [self design];
    CGFloat padding = YTMULyricsDesignPadding;
    CGFloat width = YTMULyricsDesignWidth - 2 * padding;
    CGFloat linesHeight = YTMULyricsDesignLineSpacing * (self.lines.count - 1);
    for (YTMULyricsLineView *line in self.lines) linesHeight += ceil([line heightForWidth:width]);
    CGFloat linesY = YTMULyricsDesignHeaderHeight + YTMULyricsDesignTopMargin;
    CGFloat footerY = linesY + linesHeight + YTMULyricsDesignBottomMargin;
    CGRect bounds = CGRectMake(0, 0, YTMULyricsDesignWidth, footerY + YTMULyricsDesignFooterHeight);

    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = 3;
    format.opaque = radius == 0;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:bounds.size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        if (radius > 0) [[UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:radius] addClip];
        [design.background setFill];
        UIRectFill(bounds);
        [design drawHeader];

        CGFloat y = linesY;
        for (YTMULyricsLineView *line in self.lines) {
            line.color = design.color;
            line.frame = CGRectMake(0, 0, width, ceil([line heightForWidth:width]));
            CGContextSaveGState(context.CGContext);
            CGContextTranslateCTM(context.CGContext, padding, y);
            [line drawRect:line.bounds];
            CGContextRestoreGState(context.CGContext);
            y += CGRectGetHeight(line.bounds) + YTMULyricsDesignLineSpacing;
        }
        [design drawFooterAtY:footerY];
    }];
}

#pragma mark - Page

- (void)viewDidLoad {
    [super viewDidLoad];

    UILabel *titleLabel = [[UILabel alloc] init];
    titleLabel.text = LOC(@"SHARE_LYRICS");
    titleLabel.textColor = [UIColor whiteColor];
    titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];

    UIButton *closeButton = [YTMUGlass buttonWithTitle:nil icon:@"xmark" size:16 isProminent:NO];
    if (!closeButton) {
        closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
        closeButton.tintColor = [UIColor whiteColor];
        [closeButton setImage:[UIImage systemImageNamed:@"xmark"] forState:UIControlStateNormal];
    }
    closeButton.accessibilityLabel = LOC(@"CANCEL");
    [closeButton addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];

    self.preview = [[UIImageView alloc] init];
    self.preview.contentMode = UIViewContentModeScaleAspectFit;
    [self.preview setContentCompressionResistancePriority:1 forAxis:UILayoutConstraintAxisVertical];
    [self.preview setContentCompressionResistancePriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    [self.preview setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisVertical];
    [self.preview setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    [self setUpPager];

    self.colorButtons = [[UIStackView alloc] init];
    self.colorButtons.spacing = 14;
    for (NSUInteger index = 0; index < self.colors.count; index++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = index;
        button.layer.cornerRadius = kColorSize / 2;
        [button.widthAnchor constraintEqualToConstant:kColorSize].active = YES;
        [button.heightAnchor constraintEqualToConstant:kColorSize].active = YES;
        [button addTarget:self action:@selector(chooseColor:) forControlEvents:UIControlEventTouchUpInside];
        [self.colorButtons addArrangedSubview:button];
    }
    UIScrollView *colorScroller = [[UIScrollView alloc] init];
    colorScroller.showsHorizontalScrollIndicator = NO;
    colorScroller.contentInset = UIEdgeInsetsMake(0, 24, 0, 24);
    self.colorButtons.translatesAutoresizingMaskIntoConstraints = NO;
    [colorScroller addSubview:self.colorButtons];

    self.saveButton = [self buttonWithTitle:LOC(@"SAVE_IMAGE") icon:@"square.and.arrow.down" isProminent:NO action:@selector(save)];
    self.shareButton = [self buttonWithTitle:LOC(@"SHARE") icon:@"square.and.arrow.up" isProminent:YES action:@selector(share:)];
    UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[self.saveButton, self.shareButton]];
    buttons.spacing = 12;

    for (UIView *view in @[titleLabel, closeButton, self.pager, self.pageControl, colorScroller, buttons]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:view];
    }
    UILayoutGuide *safeArea = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [closeButton.topAnchor constraintEqualToAnchor:safeArea.topAnchor constant:16],
        [closeButton.trailingAnchor constraintEqualToAnchor:safeArea.trailingAnchor constant:-16],
        [closeButton.widthAnchor constraintEqualToConstant:44],
        [closeButton.heightAnchor constraintEqualToConstant:44],
        [titleLabel.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [titleLabel.centerYAnchor constraintEqualToAnchor:closeButton.centerYAnchor],

        [self.pager.topAnchor constraintEqualToAnchor:closeButton.bottomAnchor constant:16],
        [self.pager.leadingAnchor constraintEqualToAnchor:safeArea.leadingAnchor],
        [self.pager.trailingAnchor constraintEqualToAnchor:safeArea.trailingAnchor],
        [self.pageControl.topAnchor constraintEqualToAnchor:self.pager.bottomAnchor constant:4],
        [self.pageControl.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [self.pageControl.heightAnchor constraintEqualToConstant:self.video ? 26 : 0],
        [self.pageControl.bottomAnchor constraintEqualToAnchor:colorScroller.topAnchor constant:self.video ? -8 : -16],

        [colorScroller.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [colorScroller.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [colorScroller.heightAnchor constraintEqualToConstant:kColorSize],
        [colorScroller.bottomAnchor constraintEqualToAnchor:buttons.topAnchor constant:-24],
        [self.colorButtons.topAnchor constraintEqualToAnchor:colorScroller.contentLayoutGuide.topAnchor],
        [self.colorButtons.bottomAnchor constraintEqualToAnchor:colorScroller.contentLayoutGuide.bottomAnchor],
        [self.colorButtons.leadingAnchor constraintEqualToAnchor:colorScroller.contentLayoutGuide.leadingAnchor],
        [self.colorButtons.trailingAnchor constraintEqualToAnchor:colorScroller.contentLayoutGuide.trailingAnchor],

        [self.shareButton.widthAnchor constraintGreaterThanOrEqualToConstant:130],
        [buttons.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [buttons.leadingAnchor constraintGreaterThanOrEqualToAnchor:safeArea.leadingAnchor constant:16],
        [buttons.heightAnchor constraintEqualToConstant:50],
        [buttons.bottomAnchor constraintEqualToAnchor:safeArea.bottomAnchor constant:-20]
    ]];
    [self update];
}

- (void)setUpPager {
    self.pager = [[UIScrollView alloc] init];
    self.pager.pagingEnabled = YES;
    self.pager.showsHorizontalScrollIndicator = NO;
    self.pager.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.pager.delegate = self;
    self.pageControl = [[UIPageControl alloc] init];
    self.pageControl.numberOfPages = 2;
    self.pageControl.hidden = !self.video;
    [self.pageControl addTarget:self action:@selector(choosePage) forControlEvents:UIControlEventValueChanged];
    if (self.video) self.videoView = [[YTMULyricsVideoView alloc] initWithVideo:self.video];

    // Always from left to right
    UILayoutGuide *frame = self.pager.frameLayoutGuide, *content = self.pager.contentLayoutGuide;
    NSLayoutXAxisAnchor *left = content.leftAnchor;
    for (UIView *view in self.videoView ? @[self.preview, self.videoView] : @[self.preview]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.pager addSubview:view];
        UILayoutGuide *page = [[UILayoutGuide alloc] init];
        [self.pager addLayoutGuide:page];
        [NSLayoutConstraint activateConstraints:@[
            [page.leftAnchor constraintEqualToAnchor:left],
            [page.widthAnchor constraintEqualToAnchor:frame.widthAnchor],
            [page.topAnchor constraintEqualToAnchor:content.topAnchor],
            [page.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
            [page.heightAnchor constraintEqualToAnchor:frame.heightAnchor],
            [view.leftAnchor constraintEqualToAnchor:page.leftAnchor constant:24],
            [view.rightAnchor constraintEqualToAnchor:page.rightAnchor constant:-24],
            [view.topAnchor constraintEqualToAnchor:page.topAnchor],
            [view.bottomAnchor constraintEqualToAnchor:page.bottomAnchor]
        ]];
        left = page.rightAnchor;
    }
    [content.rightAnchor constraintEqualToAnchor:left].active = YES;
}

- (BOOL)isVideo {
    return self.pageControl.currentPage == 1;
}

- (void)choosePage {
    [self.pager setContentOffset:CGPointMake(self.pageControl.currentPage * CGRectGetWidth(self.pager.bounds), 0) animated:YES];
    [self pageDidChange];
}

// Not while the page control scrolls or the size changes
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    CGFloat width = CGRectGetWidth(scrollView.bounds);
    if (!self.video || width <= 0 || !(scrollView.isDragging || scrollView.isDecelerating)) return;
    NSInteger page = scrollView.contentOffset.x > width / 2 ? 1 : 0;
    if (page == self.pageControl.currentPage) return;
    self.pageControl.currentPage = page;
    [self pageDidChange];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [self.view layoutIfNeeded];
        self.pager.contentOffset = CGPointMake(self.pageControl.currentPage * CGRectGetWidth(self.pager.bounds), 0);
    } completion:nil];
}

- (void)pageDidChange {
    [self.video cancelExport];
    [self setIsExporting:NO];
    [self setIsSaved:NO];
    self.isVideo ? [self.videoView play] : [self.videoView pause];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (!self.isBeingDismissed) return;
    [self.video cancelExport];
    [self.videoView stop];
}

- (UIButton *)buttonWithTitle:(NSString *)title icon:(NSString *)icon isProminent:(BOOL)isProminent action:(SEL)action {
    UIButton *button = [YTMUGlass buttonWithTitle:title icon:icon size:16 isProminent:isProminent];
    if (!button) {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setTitle:title forState:UIControlStateNormal];
        [button setTitleColor:isProminent ? [UIColor blackColor] : [UIColor whiteColor] forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        button.contentEdgeInsets = UIEdgeInsetsMake(0, 20, 0, 20);
        button.backgroundColor = isProminent ? [UIColor whiteColor] : [UIColor colorWithWhite:1.0 alpha:0.15];
        button.layer.cornerRadius = 25;
    }
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)update {
    if (!self.isViewLoaded) return;
    self.preview.image = [self pictureWithRadius:20];
    self.video.lines = self.lines;
    [self.video setDesign:[self design]];
    [self.videoView refresh];
    [self setIsExporting:NO];
    [self setIsSaved:NO]; // Not this picture

    // The same color, but darker
    CGFloat hue = 0, saturation = 0, brightness = 0;
    [self.colors[self.colorIndex] getHue:&hue saturation:&saturation brightness:&brightness alpha:nil];
    self.view.backgroundColor = [UIColor colorWithHue:hue saturation:saturation brightness:brightness > 0.5 ? 0.25 : brightness * 0.6 alpha:1.0];

    for (UIButton *button in self.colorButtons.arrangedSubviews) {
        BOOL isChosen = button.tag == (NSInteger)self.colorIndex;
        button.backgroundColor = self.colors[button.tag];
        button.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:isChosen ? 1.0 : 0.25].CGColor;
        button.layer.borderWidth = isChosen ? 3 : 1;
        button.accessibilityTraits = UIAccessibilityTraitButton | (isChosen ? UIAccessibilityTraitSelected : 0);
    }
}

- (void)chooseColor:(UIButton *)button {
    self.colorIndex = button.tag;
    [self update];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Saving and sharing

- (void)setSaveTitle:(NSString *)title icon:(NSString *)icon {
    if (YTMUGlass.isEnabled) [YTMUGlass setTitle:title icon:icon ofButton:self.saveButton];
    else [self.saveButton setTitle:title forState:UIControlStateNormal];
}

- (void)setIsSaved:(BOOL)isSaved {
    [self setSaveTitle:isSaved ? LOC(@"SAVED_TO_PHOTOS") : LOC(self.isVideo ? @"SAVE_VIDEO" : @"SAVE_IMAGE") icon:isSaved ? @"checkmark" : @"square.and.arrow.down"];
    self.saveButton.userInteractionEnabled = !isSaved;
}

- (void)setIsExporting:(BOOL)isExporting {
    _isExporting = isExporting;
    self.saveButton.userInteractionEnabled = !isExporting;
    self.shareButton.enabled = !isExporting;
}

- (void)showProgress:(float)progress {
    [self setSaveTitle:[NSString stringWithFormat:@"%d%%", (int)(progress * 100)] icon:@"hourglass"];
}

// Only called if it worked
- (void)exportVideo:(void (^)(NSURL *url))completion {
    [self setIsExporting:YES];
    [self showProgress:0];
    __weak YTMULyricsCard *weakSelf = self;
    [self.video exportWithProgress:^(float progress) {
        [weakSelf showProgress:progress];
    } completion:^(NSURL *url, BOOL wasCancelled) {
        YTMULyricsCard *card = weakSelf;
        if (!card || wasCancelled) return;
        [card setIsExporting:NO];
        [card setIsSaved:NO];
        if (url) return completion(url);
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"VIDEO_FAILED") message:LOC(@"VIDEO_FAILED_DESC") preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
        [card presentViewController:alert animated:YES completion:nil];
    }];
}

// The system's page has this too, but often only after "View More"
- (void)save {
    if (self.isVideo) {
        [self exportVideo:^(NSURL *url) {
            self.saveButton.userInteractionEnabled = NO;
            // The file is only kept as long as this page
            UISaveVideoAtPathToSavedPhotosAlbum(url.path, self, @selector(video:didFinishSavingWithError:contextInfo:), (void *)CFBridgingRetain(self));
        }];
        return;
    }
    self.saveButton.userInteractionEnabled = NO;
    UIImageWriteToSavedPhotosAlbum([self pictureWithRadius:0], self, @selector(image:didFinishSavingWithError:contextInfo:), nil);
}

- (void)video:(NSString *)path didFinishSavingWithError:(NSError *)error contextInfo:(void *)contextInfo {
    CFBridgingRelease(contextInfo);
    [self didSaveWithError:error isVideo:YES];
}

- (void)image:(UIImage *)image didFinishSavingWithError:(NSError *)error contextInfo:(void *)contextInfo {
    [self didSaveWithError:error isVideo:NO];
}

- (void)didSaveWithError:(NSError *)error isVideo:(BOOL)isVideo {
    if (isVideo == self.isVideo && !self.isExporting) [self setIsSaved:!error];
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:error ? UINotificationFeedbackTypeError : UINotificationFeedbackTypeSuccess];
    if (!error) return;

    // Mostly because the access was denied, which the error doesn't say
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(isVideo ? @"SAVE_VIDEO_FAILED" : @"SAVE_IMAGE_FAILED") message:LOC(@"SAVE_IMAGE_FAILED_DESC") preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"SETTINGS") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [[UIApplication sharedApplication] openURL:[NSURL URLWithString:UIApplicationOpenSettingsURLString] options:@{} completionHandler:nil];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)share:(UIButton *)button {
    if (!self.isVideo) return [self shareItem:[self pictureWithRadius:0]];
    [self exportVideo:^(NSURL *url) {
        [self.videoView pause];
        [self shareItem:url];
    }];
}

- (void)shareItem:(id)item {
    UIActivityViewController *controller = [[UIActivityViewController alloc] initWithActivityItems:@[item] applicationActivities:nil];
    controller.excludedActivityTypes = @[UIActivityTypeAssignToContact, UIActivityTypePrint];
    controller.popoverPresentationController.sourceView = self.shareButton;
    controller.popoverPresentationController.sourceRect = self.shareButton.bounds;
    __weak YTMULyricsCard *weakSelf = self;
    controller.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, NSArray *items, NSError *error) {
        YTMULyricsCard *card = weakSelf;
        if (!completed || !card) return;
        void (^didShare)(void) = card.didShare;
        [card dismissViewControllerAnimated:YES completion:^{
            if (didShare) didShare();
        }];
    };
    [self presentViewController:controller animated:YES completion:nil];
}

@end
