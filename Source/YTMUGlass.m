#import "YTMUGlass.h"
#import <CoreImage/CoreImage.h>
#import <objc/runtime.h>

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

static const void *kFontSizeKey = &kFontSizeKey;

static BOOL isOn(NSString *key) {
    NSDictionary *settings = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    return [settings[@"YTMUltimateIsEnabled"] boolValue] && (!settings[key] || [settings[key] boolValue]);
}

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
        CGFloat padding = title ? 14 : 0;
        configuration.contentInsets = NSDirectionalEdgeInsetsMake(0, padding, 0, padding);
        configuration.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightSemibold];

        UIButton *button = [UIButton buttonWithConfiguration:configuration primaryAction:nil];
        button.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        objc_setAssociatedObject(button, kFontSizeKey, @(size), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self setTitle:title icon:icon ofButton:button];
        return button;
    }
    return nil;
}

+ (void)setTitle:(NSString *)title icon:(NSString *)icon ofButton:(UIButton *)button {
    if (@available(iOS 15.0, *)) {
        UIButtonConfiguration *configuration = button.configuration;
        if (!configuration) return;
        CGFloat size = [objc_getAssociatedObject(button, kFontSizeKey) doubleValue];
        NSDictionary *attributes = @{NSFontAttributeName: [UIFont systemFontOfSize:size weight:UIFontWeightSemibold]};
        configuration.attributedTitle = title ? [[NSAttributedString alloc] initWithString:title attributes:attributes] : nil;
        configuration.image = icon ? [UIImage systemImageNamed:icon] : nil;
        button.configuration = configuration;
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
