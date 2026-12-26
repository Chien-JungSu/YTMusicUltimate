#import <objc/runtime.h>
#import "YTMUGlass.h"
#import "Headers/YTMBrowseViewController.h"
#import "Headers/YTICommand.h"
#import "Headers/Localization.h"

// The app can search in a playlist, but only from its menu. This puts a search field like the one of
// the downloads into the bar at the top of the playlist, which opens the app's own page for it.

static const CGFloat kFieldHeight = 36;

@interface GPBMessage : NSObject
+ (instancetype)message;
- (void)setExtension:(id)extension value:(id)value;
@end

@interface GPBExtensionDescriptor : NSObject
- (Class)msgClass;
@end

@interface YTIPlaylistFilterSearchEndpoint : GPBMessage
@property (nonatomic, copy, readwrite) NSString *playlistId;
@end

@interface YTICommand (YTMUPlaylistSearch)
- (BOOL)ytm_isPlaylistFilterSearchEndpoint;
@end

@interface YTCommandResponderEvent : NSObject
+ (instancetype)eventWithCommand:(id)command fromView:(UIView *)view displayTitle:(NSString *)title firstResponder:(id)responder;
- (void)send;
@end

@interface YTMNavigationBarView : UIView
- (UIView *)titleView;
- (void)setTitleView:(UIView *)view;
- (NSArray<UIView *> *)rightButtons;
@end

@interface YTMBrowseViewController (YTMUPlaylistSearch)
- (YTMNavigationBarView *)navigationBarView;
- (YTICommand *)navigationEndpoint;
- (void)ytmu_addSearchField;
@end

static BOOL YTMU(NSString *key) {
    NSDictionary *YTMUltimateDict = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    return [YTMUltimateDict[key] boolValue];
}

#pragma mark - The app's page

// The commands of the app are extensions of a message, which are only known to functions without a
// name. This method asks for the one that is needed, so it is told apart by who it asks.
@interface YTMUExtensionCatcher : NSObject
@property (nonatomic, strong) id extension;
@end

@implementation YTMUExtensionCatcher
- (BOOL)hasExtension:(id)extension {
    self.extension = extension;
    return NO;
}
@end

static GPBExtensionDescriptor *searchExtension() {
    static GPBExtensionDescriptor *extension;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        SEL selector = @selector(ytm_isPlaylistFilterSearchEndpoint);
        Class commandClass = %c(YTICommand);
        if (![commandClass instancesRespondToSelector:selector]) return;

        YTMUExtensionCatcher *catcher = [[YTMUExtensionCatcher alloc] init];
        ((BOOL (*)(id, SEL))[commandClass instanceMethodForSelector:selector])(catcher, selector);
        id found = catcher.extension;
        BOOL isRightOne = [found respondsToSelector:@selector(msgClass)] && [found msgClass] == %c(YTIPlaylistFilterSearchEndpoint) && [found msgClass];
        if (isRightOne) extension = found;
    });
    return extension;
}

static void openSearch(YTMBrowseViewController *controller, NSString *playlistID, UIView *view) {
    GPBExtensionDescriptor *extension = searchExtension();
    if (!extension || playlistID.length == 0) return;
    YTIPlaylistFilterSearchEndpoint *endpoint = [%c(YTIPlaylistFilterSearchEndpoint) message];
    endpoint.playlistId = playlistID;
    GPBMessage *command = [%c(YTICommand) message];
    [command setExtension:extension value:endpoint];
    [[%c(YTCommandResponderEvent) eventWithCommand:command fromView:view displayTitle:nil firstResponder:controller] send];
}

#pragma mark - The field

// Fills the bar from the buttons on the left to its end, the field in it ends at the buttons on the right
@interface YTMUPlaylistSearchField : UIView
@property (nonatomic, weak) YTMNavigationBarView *bar;
@property (nonatomic, weak) YTMBrowseViewController *controller;
@property (nonatomic, copy) NSString *playlistID;
@end

@implementation YTMUPlaylistSearchField {
    UIView *_field;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;

    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightMedium];
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"magnifyingglass" withConfiguration:configuration]];
    icon.tintColor = [UIColor whiteColor];
    [icon setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [icon setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UILabel *label = [[UILabel alloc] init];
    label.text = LOC(@"SEARCH_SONGS");
    label.font = [UIFont systemFontOfSize:15];
    label.textColor = [UIColor colorWithWhite:1.0 alpha:0.7];
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.8;
    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[icon, label]];
    content.alignment = UIStackViewAlignmentCenter;
    content.spacing = 8;

    _field = [YTMUGlass viewAround:content insets:UIEdgeInsetsMake(0, 12, 0, 12)];
    if (!_field) {
        _field = [[UIView alloc] init];
        _field.backgroundColor = [UIColor colorWithWhite:0.2 alpha:0.8];
        _field.layer.cornerRadius = 10;
        content.frame = CGRectInset(_field.bounds, 12, 0);
        content.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [_field addSubview:content];
    }
    _field.translatesAutoresizingMaskIntoConstraints = YES; // It has a frame
    _field.isAccessibilityElement = YES;
    _field.accessibilityLabel = label.text;
    _field.accessibilityTraits = UIAccessibilityTraitSearchField | UIAccessibilityTraitButton;
    [_field addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(didTap)]];
    [self addSubview:_field];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat end = CGRectGetWidth(self.bounds);
    YTMNavigationBarView *bar = self.bar;
    for (UIView *button in [bar respondsToSelector:@selector(rightButtons)] ? [bar rightButtons] : @[]) {
        if (button.hidden || button.superview != bar || CGRectGetWidth(button.frame) < 1) continue;
        end = MIN(end, [self convertPoint:button.frame.origin fromView:bar].x - 4);
    }
    CGFloat width = end - 4;
    _field.hidden = width < 80;
    if (_field.hidden) return;
    _field.frame = CGRectMake(4, round((CGRectGetHeight(self.bounds) - kFieldHeight) / 2), width, kFieldHeight);
}

// The buttons on the right are below this view
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *view = [super hitTest:point withEvent:event];
    return view == self ? nil : view;
}

- (void)didTap {
    openSearch(self.controller, self.playlistID, self);
}

@end

#pragma mark - The playlist

%hook YTMNavigationBarView
- (void)layoutSubviews {
    %orig;
    UIView *titleView = [self titleView];
    if ([titleView isKindOfClass:[YTMUPlaylistSearchField class]]) [titleView setNeedsLayout];
}
%end

%hook YTMBrowseViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    [self ytmu_addSearchField];
}

// Would show the name again while scrolling
- (void)loadElementHeaderTitleContent:(id)response {
    %orig;
    [self ytmu_addSearchField];
}

%new
- (void)ytmu_addSearchField {
    if (!YTMU(@"YTMUltimateIsEnabled") || !searchExtension()) return;
    if (![self respondsToSelector:@selector(navigationEndpoint)] || ![self respondsToSelector:@selector(navigationBarView)]) return;

    YTICommand *endpoint = [self navigationEndpoint];
    NSString *browseID = [endpoint respondsToSelector:@selector(browseEndpoint)] ? endpoint.browseEndpoint.browseId : nil;
    if (![browseID hasPrefix:@"VL"]) return;

    YTMNavigationBarView *bar = [self navigationBarView];
    if (![bar respondsToSelector:@selector(setTitleView:)] || [[bar titleView] isKindOfClass:[YTMUPlaylistSearchField class]]) return;
    YTMUPlaylistSearchField *field = [[YTMUPlaylistSearchField alloc] init];
    field.bar = bar;
    field.controller = self;
    field.playlistID = [browseID substringFromIndex:2];
    [bar setTitleView:field];
}
%end

#pragma mark - The app's own search fields

@interface YTMSearchQueryTextField : UITextField
- (NSInteger)style;
@end

@interface YTMSearchBarView : UIView
- (UIView *)pillContainer;
@end

static const void *kGlassKey = &kGlassKey;

// Puts glass behind what the view shows, in place of its colour
static void addGlass(UIView *view) {
    UIView *glass = objc_getAssociatedObject(view, kGlassKey);
    if (!glass) {
        glass = [YTMUGlass viewWithRadius:0];
        if (!glass) return;
        glass.translatesAutoresizingMaskIntoConstraints = YES;
        glass.userInteractionEnabled = NO;
        objc_setAssociatedObject(view, kGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != view) [view insertSubview:glass atIndex:0];
    if (!CGRectEqualToRect(glass.frame, view.bounds)) glass.frame = view.bounds;
    if (CGColorGetAlpha(view.backgroundColor.CGColor) > 0) view.backgroundColor = [UIColor clearColor];
}

%hook YTMSearchQueryTextField
- (void)layoutSubviews {
    %orig;
    BOOL isUsual = [self respondsToSelector:@selector(style)] && [self style] == 0; // Others are for light pages or have no shape
    if (YTMU(@"YTMUltimateIsEnabled") && YTMUGlass.isEnabled && isUsual) addGlass(self);
}
%end

%hook YTMSearchBarView
- (void)layoutSubviews {
    %orig;
    if (!YTMU(@"YTMUltimateIsEnabled") || !YTMUGlass.isEnabled || ![self respondsToSelector:@selector(pillContainer)]) return;
    UIView *pill = [self pillContainer];
    if (pill) addGlass(pill);
}
%end
