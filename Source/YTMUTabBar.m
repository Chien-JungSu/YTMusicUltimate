#import "YTMUTabBar.h"
#import "YTMUOfflineMode.h"
#import "Headers/YTPivotBarItemView.h"
#import "Headers/YTIPivotBarItemRenderer.h"

// What the system uses on iPhones. The real position is measured, see alignWithView:.
static const CGFloat kBarHeight = 83;
static const CGFloat kGlassHeight = 62;
static CGFloat glassMargin = 21;

@interface YTPivotBarItemView (YTMUTabBar)
@property (nonatomic, strong, readonly) YTIPivotBarItemRenderer *renderer;
@property (nonatomic, strong, readonly) UIView *indicatorDot;
- (BOOL)selected;
- (void)doTap;
@end

@interface UIView (YTMUFloatingPivotBar)
- (UIView *)contentView;
- (NSArray *)itemViews;
- (BOOL)isVertical;
@end

@interface YTMUTabBar () <UITabBarDelegate>
@property (nonatomic, weak) UIView *pivotBar;
@property (nonatomic, copy) NSArray<YTPivotBarItemView *> *itemViews;
@property (nonatomic) CGFloat offset;
@property (nonatomic) BOOL isOutdated;
@end

static YTMUTabBar *tabBarOf(UIView *pivotBar) {
    for (UIView *subview in pivotBar.subviews) {
        if ([subview isKindOfClass:[YTMUTabBar class]]) return (YTMUTabBar *)subview;
    }
    return nil;
}

static BOOL isInBackground(void) {
    return [UIApplication sharedApplication].applicationState == UIApplicationStateBackground;
}

@implementation YTMUTabBar

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.isOutdated = isInBackground();
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:self selector:@selector(didEnterBackground) name:UIApplicationDidEnterBackgroundNotification object:nil];
        [center addObserver:self selector:@selector(replaceIfOutdated) name:UIApplicationDidBecomeActiveNotification object:nil];
    }
    return self;
}

#pragma mark - Replacing it

// The system sometimes draws the glass above the icons, which makes them dark, and it stays like that. A new one is
// used whenever the system had to set up its glass again: after the background, after it was away from the screen and
// with another number of tabs.

- (void)didEnterBackground {
    self.isOutdated = YES;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) {
        [self replaceIfOutdated];
    } else {
        self.isOutdated = YES;
    }
}

- (void)replaceIfOutdated {
    if (self.isOutdated) [self.pivotBar setNeedsLayout]; // Calls updateInPivotBar:
}

#pragma mark - Pivot bar

+ (void)updateInPivotBar:(UIView *)pivotBar {
    if (![pivotBar respondsToSelector:@selector(contentView)] || ![pivotBar respondsToSelector:@selector(itemViews)]) return;

    NSMutableArray<YTPivotBarItemView *> *itemViews = [NSMutableArray array];
    BOOL isVertical = [pivotBar respondsToSelector:@selector(isVertical)] && [pivotBar isVertical];
    for (YTPivotBarItemView *itemView in isVertical ? @[] : [pivotBar itemViews]) {
        BOOL isTab = [itemView respondsToSelector:@selector(renderer)] && [itemView respondsToSelector:@selector(doTap)] && [itemView respondsToSelector:@selector(selected)];
        if (isTab && itemView.renderer) [itemViews addObject:itemView];
    }

    YTMUTabBar *tabBar = tabBarOf(pivotBar);
    UIView *contentView = [pivotBar contentView];
    if (itemViews.count == 0) {
        if (tabBar) contentView.alpha = 1;
        [tabBar removeFromSuperview];
        return;
    }

    CGFloat offset = tabBar.offset;
    if (tabBar && !isInBackground() && (tabBar.isOutdated || tabBar.items.count != itemViews.count)) {
        [tabBar removeFromSuperview];
        tabBar = nil;
    }

    if (!tabBar) {
        tabBar = [[YTMUTabBar alloc] initWithFrame:CGRectZero];
        tabBar.offset = offset;
        tabBar.pivotBar = pivotBar;
        tabBar.delegate = tabBar;
        tabBar.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        tabBar.tintColor = [UIColor whiteColor];
        [pivotBar addSubview:tabBar];
    }

    // The app's own way to drag from tab to tab
    for (UIGestureRecognizer *recognizer in [pivotBar.gestureRecognizers arrayByAddingObjectsFromArray:contentView.gestureRecognizers ?: @[]]) {
        if ([recognizer isKindOfClass:[UIPanGestureRecognizer class]]) recognizer.enabled = NO;
    }
    contentView.alpha = 0;
    if (pivotBar.subviews.lastObject != tabBar) [pivotBar bringSubviewToFront:tabBar];

    [tabBar updateItems:itemViews];
    [tabBar alignWithView:contentView];
}

+ (BOOL)pivotBar:(UIView *)pivotBar containsPoint:(CGPoint)point {
    YTMUTabBar *tabBar = tabBarOf(pivotBar);
    if (!tabBar) return NO;
    UIView *glass = [tabBar glassInView:tabBar] ?: [pivotBar contentView];
    return CGRectContainsPoint(CGRectInset([glass convertRect:glass.bounds toView:pivotBar], -4, -4), point);
}

+ (CGFloat)margin {
    return glassMargin;
}

#pragma mark - Items

- (void)updateItems:(NSArray<YTPivotBarItemView *> *)itemViews {
    if (self.items.count != itemViews.count) {
        NSMutableArray<UITabBarItem *> *items = [NSMutableArray array];
        for (NSUInteger index = 0; index < itemViews.count; index++) [items addObject:[[UITabBarItem alloc] init]];
        [self setItems:items animated:NO];
    }
    self.itemViews = itemViews;

    UITabBarItem *selectedItem;
    for (NSUInteger index = 0; index < itemViews.count; index++) {
        YTPivotBarItemView *itemView = itemViews[index];
        UITabBarItem *item = self.items[index];
        UIButton *button = itemView.navigationButton;

        // Without a title if the labels are turned off
        NSString *title = [button titleForState:UIControlStateNormal];
        if (title.length == 0) title = nil;
        if (title != item.title && ![title isEqualToString:item.title]) item.title = title;
        item.accessibilityLabel = itemView.renderer.accessibility.accessibilityData.label ?: title;

        [self setImage:[button imageForState:UIControlStateNormal] ofItem:item isSelected:NO];
        [self setImage:[button imageForState:UIControlStateSelected] ofItem:item isSelected:YES];

        BOOL isEnabled = ![YTMUOfflineMode isTabDisabled:itemView.renderer.pivotIdentifier];
        if (item.enabled != isEnabled) item.enabled = isEnabled;

        // The dot of a tab with something new
        UIView *dot = [itemView respondsToSelector:@selector(indicatorDot)] ? itemView.indicatorDot : nil;
        NSString *badge = dot.superview && !dot.hidden && !CGRectIsEmpty(dot.bounds) ? @"" : nil;
        if (badge != item.badgeValue && ![badge isEqualToString:item.badgeValue]) item.badgeValue = badge;

        if (itemView.selected) selectedItem = item;
    }
    if (selectedItem && self.selectedItem != selectedItem) self.selectedItem = selectedItem;
}

- (void)setImage:(UIImage *)image ofItem:(UITabBarItem *)item isSelected:(BOOL)isSelected {
    // Only photos have their own colors
    if (image.renderingMode == UIImageRenderingModeAutomatic) image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIImage *oldImage = isSelected ? item.selectedImage : item.image;
    if (!image || image == oldImage || [image isEqual:oldImage]) return;
    if (isSelected) {
        item.selectedImage = image;
    } else {
        item.image = image;
    }
}

- (void)tabBar:(UITabBar *)tabBar didSelectItem:(UITabBarItem *)item {
    NSUInteger index = [self.items indexOfObjectIdenticalTo:item];
    if (index >= self.itemViews.count) return;
    [self.itemViews[index] doTap];

    // The app doesn't always open the tab
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (weakSelf.itemViews) [weakSelf updateItems:weakSelf.itemViews];
    });
}

#pragma mark - Position

- (UIView *)glassInView:(UIView *)view {
    UIView *glass;
    for (UIView *subview in view.subviews) {
        UIView *found = [NSStringFromClass([subview class]) containsString:@"Platter"] ? subview : [self glassInView:subview];
        BOOL isLarger = CGRectGetWidth(found.bounds) > CGRectGetWidth(glass.bounds);
        if (CGRectGetHeight(found.bounds) > 30 && (!glass || isLarger)) glass = found;
    }
    return glass;
}

// Its glass goes where the app expects its own one, as the pages and the player leave space for it
- (void)alignWithView:(UIView *)view {
    UIView *pivotBar = self.pivotBar;
    if (!pivotBar.window || CGRectIsEmpty(view.bounds)) return;

    CGRect target = [view convertRect:view.bounds toView:pivotBar];
    CGFloat width = CGRectGetWidth(pivotBar.window.bounds);
    CGRect frame = CGRectMake(CGRectGetMidX(target) - width / 2, CGRectGetMidY(target) - kGlassHeight / 2 + self.offset, width, kBarHeight);
    if (!CGRectEqualToRect(self.frame, frame)) self.frame = frame;
    [self layoutIfNeeded];

    UIView *glass = [self glassInView:self];
    if (!glass) return;
    // It is much narrower with few tabs or in landscape, and scaled while it is touched
    CGFloat margin = CGRectGetMinX([glass convertRect:glass.bounds toView:self]);
    if (CGAffineTransformIsIdentity(glass.transform) && margin >= 8 && margin <= 40) glassMargin = margin;

    CGFloat difference = CGRectGetMidY(target) - CGRectGetMidY([glass convertRect:glass.bounds toView:pivotBar]);
    if (fabs(difference) < 0.5 || fabs(self.offset + difference) > kGlassHeight) return;
    self.offset += difference;
    self.frame = CGRectOffset(self.frame, 0, difference);
}

@end
