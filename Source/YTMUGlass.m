#import "YTMUGlass.h"
#import <CoreImage/CoreImage.h>

@protocol YTMUGlassEffect
+ (UIVisualEffect *)effectWithStyle:(NSInteger)style;
@property (nonatomic, getter=isInteractive) BOOL interactive;
@end

@protocol YTMUCornerRadius
+ (id)fixedRadius:(CGFloat)radius;
@end

@protocol YTMUCornerConfiguration
+ (id)capsuleConfiguration;
+ (id)configurationWithRadius:(id)radius;
@end

@interface UIView (YTMUCornerConfiguration)
@property (nonatomic, copy) id cornerConfiguration;
@end

API_AVAILABLE(ios(15.0))
@protocol YTMUGlassButtonConfiguration
+ (UIButtonConfiguration *)glassButtonConfiguration;
+ (UIButtonConfiguration *)prominentGlassButtonConfiguration;
@end

static const CGFloat kPadding = 14;
static const CGFloat kSmallPadding = 8;
static const CGFloat kMinScale = 0.7; // Of titles that are too long
static const CGFloat kSpare = 1; // A title is already cut off if less than a pixel is missing

static BOOL isOn(NSString *key) {
    NSDictionary *settings = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    return [settings[@"YTMUltimateIsEnabled"] boolValue] && (!settings[key] || [settings[key] boolValue]);
}

// Some titles are much longer in other languages. A title of a configuration can't adjust its font itself.
API_AVAILABLE(ios(15.0))
@interface YTMUGlassButton : UIButton
@property (nonatomic, copy) NSString *text;
@property (nonatomic) CGFloat fontSize; // If there is enough room
@end

@implementation YTMUGlassButton

- (NSAttributedString *)titleOfSize:(CGFloat)size {
    return [[NSAttributedString alloc] initWithString:self.text attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:size weight:UIFontWeightSemibold]}];
}

- (void)setPadding:(CGFloat)padding of:(UIButtonConfiguration *)configuration {
    configuration.contentInsets = NSDirectionalEdgeInsetsMake(0, padding, 0, padding);
}

- (void)setText:(NSString *)text icon:(NSString *)icon {
    self.text = text;
    UIButtonConfiguration *configuration = self.configuration;
    configuration.attributedTitle = text ? [self titleOfSize:self.fontSize] : nil;
    configuration.image = icon ? [UIImage systemImageNamed:icon] : nil;
    [self setPadding:text ? kPadding : 0 of:configuration];
    self.configuration = configuration;
    [self setNeedsLayout];
}

// The icon and the space next to it
- (CGFloat)iconWidth {
    UIButtonConfiguration *configuration = self.configuration;
    UIImage *image = configuration.image;
    UIImageSymbolConfiguration *symbol = configuration.preferredSymbolConfigurationForImage;
    if (image && symbol) image = [image imageByApplyingSymbolConfiguration:symbol] ?: image;
    CGFloat width = image ? image.size.width + configuration.imagePadding : 0;
    // The button may not say that it needs more than it has now
    return MAX(width, [super intrinsicContentSize].width - configuration.attributedTitle.size.width - 2 * configuration.contentInsets.leading);
}

// Always for the full size, so that it is used again once there is room for it
- (CGSize)intrinsicContentSize {
    CGSize size = [super intrinsicContentSize];
    if (self.text.length > 0) size.width = ceil([self iconWidth] + [self titleOfSize:self.fontSize].size.width + 2 * kPadding + 2 * kSpare);
    return size;
}

- (void)layoutSubviews {
    UILabel *label = self.titleLabel;
    if (self.text.length > 0 && !label.adjustsFontSizeToFitWidth) {
        // If the space for it is still a bit smaller than expected
        label.adjustsFontSizeToFitWidth = YES;
        label.minimumScaleFactor = kMinScale;
    }
    [super layoutSubviews];
    UIButtonConfiguration *configuration = self.configuration;
    NSAttributedString *title = configuration.attributedTitle;
    if (title.length == 0 || CGRectGetWidth(self.bounds) <= 0) return;

    CGFloat padding = configuration.contentInsets.leading;
    CGFloat width = CGRectGetWidth(self.bounds) - [self iconWidth];
    __block CGFloat size = self.fontSize, newPadding = kPadding;
    BOOL (^fits)(void) = ^BOOL {
        return [self titleOfSize:size].size.width + 2 * newPadding + kSpare <= width;
    };
    if (!fits()) newPadding = kSmallPadding;
    while (!fits() && size - 0.5 >= kMinScale * self.fontSize) size -= 0.5;

    UIFont *font = [title attribute:NSFontAttributeName atIndex:0 effectiveRange:nil];
    if (fabs(font.pointSize - size) < 0.1 && padding == newPadding) return;
    configuration.attributedTitle = [self titleOfSize:size];
    [self setPadding:newPadding of:configuration];
    self.configuration = configuration;
}

@end

@implementation YTMUGlass

+ (BOOL)isAvailable {
    static BOOL isAvailable;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (@available(iOS 26.0, *)) {
            isAvailable = [NSClassFromString(@"UIGlassEffect") respondsToSelector:@selector(effectWithStyle:)]
                && [UIButtonConfiguration respondsToSelector:@selector(glassButtonConfiguration)]
                && [UIButtonConfiguration respondsToSelector:@selector(prominentGlassButtonConfiguration)];
        }
    });
    return isAvailable;
}

+ (BOOL)isEnabled {
    static BOOL isEnabled;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        isEnabled = self.isAvailable && isOn(@"liquidGlass");
    });
    return isEnabled;
}

+ (BOOL)isTabBarEnabled {
    static BOOL isEnabled;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        isEnabled = self.isAvailable && isOn(@"floatingTabBar");
    });
    return isEnabled;
}

#pragma mark - Views

+ (UIVisualEffect *)effect {
    if (!self.isEnabled) return nil;
    UIVisualEffect *effect = [(Class<YTMUGlassEffect>)NSClassFromString(@"UIGlassEffect") effectWithStyle:0];
    ((id<YTMUGlassEffect>)effect).interactive = YES;
    return effect;
}

+ (UIVisualEffectView *)viewWithRadius:(CGFloat)radius {
    if (!self.isEnabled) return nil;
    UIVisualEffectView *view = [[UIVisualEffectView alloc] initWithEffect:[self effect]];
    view.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [self setRadius:radius ofView:view];
    return view;
}

+ (void)setRadius:(CGFloat)radius ofView:(UIView *)view {
    Class<YTMUCornerConfiguration> configurationClass = NSClassFromString(@"UICornerConfiguration");
    Class<YTMUCornerRadius> radiusClass = NSClassFromString(@"UICornerRadius");
    if (configurationClass && radiusClass && [view respondsToSelector:@selector(setCornerConfiguration:)]) {
        view.cornerConfiguration = radius > 0 ? [configurationClass configurationWithRadius:[radiusClass fixedRadius:radius]] : [configurationClass capsuleConfiguration];
    }
}

+ (UIVisualEffectView *)viewAround:(UIView *)content insets:(UIEdgeInsets)insets {
    UIVisualEffectView *view = [self viewWithRadius:0];
    if (!view) return nil;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [view.contentView addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.topAnchor constraintEqualToAnchor:view.contentView.topAnchor constant:insets.top],
        [content.bottomAnchor constraintEqualToAnchor:view.contentView.bottomAnchor constant:-insets.bottom],
        [content.leadingAnchor constraintEqualToAnchor:view.contentView.leadingAnchor constant:insets.left],
        [content.trailingAnchor constraintEqualToAnchor:view.contentView.trailingAnchor constant:-insets.right]
    ]];
    return view;
}

#pragma mark - Buttons

+ (UIButton *)buttonWithTitle:(NSString *)title icon:(NSString *)icon size:(CGFloat)size isProminent:(BOOL)isProminent {
    if (!self.isEnabled) return nil;
    if (@available(iOS 15.0, *)) {
        Class<YTMUGlassButtonConfiguration> configurationClass = (Class<YTMUGlassButtonConfiguration>)[UIButtonConfiguration class];
        UIButtonConfiguration *configuration = isProminent ? [configurationClass prominentGlassButtonConfiguration] : [configurationClass glassButtonConfiguration];
        configuration.baseForegroundColor = isProminent ? [UIColor blackColor] : [UIColor whiteColor];
        if (isProminent) configuration.baseBackgroundColor = [UIColor whiteColor];
        configuration.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        configuration.titleLineBreakMode = NSLineBreakByTruncatingTail;
        configuration.imagePadding = 6;
        configuration.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightSemibold];

        YTMUGlassButton *button = [YTMUGlassButton buttonWithConfiguration:configuration primaryAction:nil];
        button.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        button.fontSize = size;
        [button setText:title icon:icon];
        return button;
    }
    return nil;
}

+ (void)setTitle:(NSString *)title icon:(NSString *)icon ofButton:(UIButton *)button {
    if (@available(iOS 15.0, *)) {
        if ([button isKindOfClass:[YTMUGlassButton class]]) [(YTMUGlassButton *)button setText:title icon:icon];
    }
}

#pragma mark - Content

+ (void)styleCell:(UITableViewCell *)cell isHighlighted:(BOOL)isHighlighted {
    if (@available(iOS 15.0, *)) {
        cell.configurationUpdateHandler = ^(UITableViewCell *updatedCell, UICellConfigurationState *state) {
            UIBackgroundConfiguration *background = [UIBackgroundConfiguration clearConfiguration];
            BOOL isVisible = isHighlighted || state.isSelected || state.isHighlighted;
            background.backgroundColor = [UIColor colorWithWhite:1.0 alpha:isVisible ? 0.12 : 0.0];
            background.cornerRadius = 14;
            background.backgroundInsets = NSDirectionalEdgeInsetsMake(2, 8, 2, 8);
            updatedCell.backgroundConfiguration = background;
        };
        [cell setNeedsUpdateConfiguration];
    }
}

+ (UIImage *)blurredCover:(UIImage *)cover {
    if (cover.size.width <= 0 || cover.size.height <= 0) return nil;

    // It is only colors in the end, so a small one is enough
    CGRect rect = CGRectMake(0, 0, 96, 96);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1;
    format.opaque = YES;
    UIImage *small = [[[UIGraphicsImageRenderer alloc] initWithSize:rect.size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [cover drawInRect:rect];
    }];
    if (!small.CGImage) return nil;

    CIImage *image = [[CIImage imageWithCGImage:small.CGImage] imageByClampingToExtent];
    image = [image imageByApplyingFilter:@"CIGaussianBlur" withInputParameters:@{kCIInputRadiusKey: @12}];
    image = [image imageByApplyingFilter:@"CIColorControls" withInputParameters:@{kCIInputSaturationKey: @1.3}];
    static CIContext *context;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        context = [CIContext context];
    });
    CGImageRef result = [context createCGImage:image fromRect:rect];
    if (!result) return nil;
    UIImage *blurred = [UIImage imageWithCGImage:result];
    CGImageRelease(result);
    return blurred;
}

@end
