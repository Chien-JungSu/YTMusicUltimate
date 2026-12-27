#import "YTMULyricsCard.h"
#import "YTMUGlass.h"
#import "Headers/Localization.h"

static const CGFloat kWidth = 360;
static const CGFloat kPadding = 22;
static const CGFloat kCoverSize = 60;
static const CGFloat kLineSpacing = 12;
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

static BOOL isLight(UIColor *color) {
    CGFloat red = 0, green = 0, blue = 0;
    [color getRed:&red green:&green blue:&blue alpha:nil];
    return 0.299 * red + 0.587 * green + 0.114 * blue > 0.6;
}

@interface YTMULyricsCard ()
@property (nonatomic, copy) NSArray<YTMULyricsLineView *> *lines;
@property (nonatomic, copy) NSString *songTitle;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, strong) UIImage *cover;
@property (nonatomic, strong) NSMutableArray<UIColor *> *colors; // The first one is that of the cover
@property (nonatomic) NSUInteger colorIndex;
@property (nonatomic, strong) UIStackView *colorButtons;
@property (nonatomic, strong) UIImageView *preview;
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

static CGFloat heightOfText(NSString *text, NSDictionary *attributes, CGFloat width) {
    return ceil(CGRectGetHeight([text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:attributes context:nil]));
}

static NSDictionary *attributesOf(CGFloat size, UIFontWeight weight, UIColor *color) {
    return @{NSFontAttributeName: [UIFont systemFontOfSize:size weight:weight], NSForegroundColorAttributeName: color};
}

- (UIImage *)pictureWithRadius:(CGFloat)radius {
    UIColor *background = self.colors[self.colorIndex];
    UIColor *color = isLight(background) ? [UIColor blackColor] : [UIColor whiteColor];
    CGFloat width = kWidth - 2 * kPadding;

    CGFloat linesHeight = kLineSpacing * (self.lines.count - 1);
    for (YTMULyricsLineView *line in self.lines) linesHeight += ceil([line heightForWidth:width]);
    CGFloat separatorY = kPadding + kCoverSize + 16;
    CGFloat linesY = separatorY + 18;
    CGFloat footerY = linesY + linesHeight + 22;
    CGRect bounds = CGRectMake(0, 0, kWidth, footerY + 20 + kPadding);

    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = 3;
    format.opaque = radius == 0;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:bounds.size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        if (radius > 0) [[UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:radius] addClip];
        [background setFill];
        UIRectFill(bounds);

        // Cover and title
        CGFloat textX = kPadding;
        if (self.cover) {
            CGRect frame = CGRectMake(kPadding, kPadding, kCoverSize, kCoverSize);
            CGSize size = self.cover.size;
            CGFloat scale = MAX(kCoverSize / size.width, kCoverSize / size.height);
            size = CGSizeMake(size.width * scale, size.height * scale);
            CGContextSaveGState(context.CGContext);
            [[UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:6] addClip];
            [self.cover drawInRect:CGRectMake(CGRectGetMidX(frame) - size.width / 2, CGRectGetMidY(frame) - size.height / 2, size.width, size.height)];
            CGContextRestoreGState(context.CGContext);
            textX = CGRectGetMaxX(frame) + 14;
        }
        CGFloat textWidth = kWidth - kPadding - textX;
        NSStringDrawingOptions options = NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine;
        NSDictionary *titleAttributes = attributesOf(16, UIFontWeightSemibold, color);
        NSDictionary *artistAttributes = attributesOf(14, UIFontWeightRegular, [color colorWithAlphaComponent:0.65]);
        CGFloat titleHeight = MIN(heightOfText(self.songTitle, titleAttributes, textWidth), 40);
        CGFloat artistHeight = self.artist.length > 0 ? 18 : 0;
        CGFloat textY = kPadding + MAX(0, (kCoverSize - titleHeight - artistHeight) / 2);
        [self.songTitle drawWithRect:CGRectMake(textX, textY, textWidth, titleHeight) options:options attributes:titleAttributes context:nil];
        [self.artist drawWithRect:CGRectMake(textX, textY + titleHeight, textWidth, artistHeight) options:options attributes:artistAttributes context:nil];
        [[color colorWithAlphaComponent:0.15] setFill];
        UIRectFillUsingBlendMode(CGRectMake(kPadding, separatorY, width, 1), kCGBlendModeNormal);

        CGFloat y = linesY;
        for (YTMULyricsLineView *line in self.lines) {
            line.color = color;
            line.frame = CGRectMake(0, 0, width, ceil([line heightForWidth:width]));
            CGContextSaveGState(context.CGContext);
            CGContextTranslateCTM(context.CGContext, kPadding, y);
            [line drawRect:line.bounds];
            CGContextRestoreGState(context.CGContext);
            y += CGRectGetHeight(line.bounds) + kLineSpacing;
        }

        UIColor *footerColor = [color colorWithAlphaComponent:0.6];
        UIImage *icon = [[UIImage systemImageNamed:@"play.circle.fill"] imageWithTintColor:footerColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        [icon drawInRect:CGRectMake(kPadding, footerY + 1, 18, 18)];
        [@"YouTube Music" drawAtPoint:CGPointMake(kPadding + 24, footerY + 1) withAttributes:attributesOf(14, UIFontWeightSemibold, footerColor)];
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

    UIButton *shareButton = [YTMUGlass buttonWithTitle:LOC(@"SHARE") icon:@"square.and.arrow.up" size:16 isProminent:YES];
    if (!shareButton) {
        shareButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [shareButton setTitle:LOC(@"SHARE") forState:UIControlStateNormal];
        [shareButton setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
        shareButton.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        shareButton.backgroundColor = [UIColor whiteColor];
        shareButton.layer.cornerRadius = 25;
    }
    [shareButton addTarget:self action:@selector(share:) forControlEvents:UIControlEventTouchUpInside];

    for (UIView *view in @[titleLabel, closeButton, self.preview, colorScroller, shareButton]) {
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

        [self.preview.topAnchor constraintEqualToAnchor:closeButton.bottomAnchor constant:16],
        [self.preview.leadingAnchor constraintEqualToAnchor:safeArea.leadingAnchor constant:24],
        [self.preview.trailingAnchor constraintEqualToAnchor:safeArea.trailingAnchor constant:-24],
        [self.preview.bottomAnchor constraintEqualToAnchor:colorScroller.topAnchor constant:-20],

        [colorScroller.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [colorScroller.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [colorScroller.heightAnchor constraintEqualToConstant:kColorSize],
        [colorScroller.bottomAnchor constraintEqualToAnchor:shareButton.topAnchor constant:-24],
        [self.colorButtons.topAnchor constraintEqualToAnchor:colorScroller.contentLayoutGuide.topAnchor],
        [self.colorButtons.bottomAnchor constraintEqualToAnchor:colorScroller.contentLayoutGuide.bottomAnchor],
        [self.colorButtons.leadingAnchor constraintEqualToAnchor:colorScroller.contentLayoutGuide.leadingAnchor],
        [self.colorButtons.trailingAnchor constraintEqualToAnchor:colorScroller.contentLayoutGuide.trailingAnchor],

        [shareButton.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [shareButton.widthAnchor constraintGreaterThanOrEqualToConstant:130],
        [shareButton.heightAnchor constraintEqualToConstant:50],
        [shareButton.bottomAnchor constraintEqualToAnchor:safeArea.bottomAnchor constant:-20]
    ]];
    [self update];
}

- (void)update {
    if (!self.isViewLoaded) return;
    self.preview.image = [self pictureWithRadius:20];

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

- (void)share:(UIButton *)button {
    UIActivityViewController *controller = [[UIActivityViewController alloc] initWithActivityItems:@[[self pictureWithRadius:0]] applicationActivities:nil];
    controller.popoverPresentationController.sourceView = button;
    controller.popoverPresentationController.sourceRect = button.bounds;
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
