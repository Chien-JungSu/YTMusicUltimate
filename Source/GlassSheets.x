#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "YTMUGlass.h"

// The app's menus and bottom sheets as floating panels of Liquid Glass. All of them, those of this
// tweak included, end up in a YTBottomSheetController that has a YTActionSheetDialogViewController:
//   YTSheetContainerView > (view port) > sheet, which is dragged > scroll view > dialog view and header
// The glass lies behind the sheet and only covers the part of it that can be seen, the sheet itself
// is longer than that. Small menus that point at a button are GOOPopoverMenuViews.

static const CGFloat kMargin = 8;
static const CGFloat kSheetRadius = 38; // Of the screen's corners, less the margin
static const CGFloat kPopoverRadius = 20;
static const CGFloat kFadeHeight = 12;

static const void *kGlassKey = &kGlassKey;
static const void *kFadeKey = &kFadeKey;

@interface YTDialogContainerScrollView : UIScrollView
- (UIView *)dialogView;
- (UIView *)headerView;
@end

@interface YTActionSheetDialogViewController : UIViewController
@end

@interface YTDraggableView : UIView
@end

@interface YTSheetContainerView : UIView
- (YTDraggableView *)sheet;
- (UIView *)contentView;
@end

@interface YTBottomSheetController : UIViewController
- (UIViewController *)contentViewController;
@end

@interface YTMActionSheetController : NSObject
- (BOOL)enableBuenosAiresStyle;
@end

@interface GOOPopoverView : UIView
@end

@interface YTMMusicMenuTitleView : UIView
@end

@protocol YTMUElevatedLayer
- (void)setElevation:(CGFloat)elevation;
@end

@protocol YTMUPlainGlass
+ (UIVisualEffect *)effectWithStyle:(NSInteger)style;
@end

static id valueOfIvar(id object, const char *name) {
    Ivar ivar = object ? class_getInstanceVariable(object_getClass(object), name) : NULL;
    return ivar ? object_getIvar(object, ivar) : nil;
}

static UIVisualEffectView *glassOf(UIView *view) {
    return view ? objc_getAssociatedObject(view, kGlassKey) : nil;
}

static UIVisualEffectView *addGlass(UIView *view, CGFloat radius) {
    UIVisualEffectView *glass = glassOf(view);
    if (glass) return glass;
    glass = [YTMUGlass viewWithRadius:radius];
    if (!glass) return nil;
    // It is only a background, the default one reacts to touches
    glass.effect = [(Class<YTMUPlainGlass>)NSClassFromString(@"UIGlassEffect") effectWithStyle:0];
    glass.userInteractionEnabled = NO;
    glass.translatesAutoresizingMaskIntoConstraints = YES;
    objc_setAssociatedObject(view, kGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return glass;
}

#pragma mark - Opaque backgrounds

static UIColor *paper; // The last colour that the app gave a sheet

static BOOL getComponents(CGColorRef color, CGFloat components[4]) {
    return color && CGColorGetPattern(color) == NULL
        && [[UIColor colorWithCGColor:color] getRed:&components[0] green:&components[1] blue:&components[2] alpha:&components[3]];
}

static BOOL isPaper(CGColorRef color, BOOL isWide) {
    CGFloat c[4], p[4];
    if (!getComponents(color, c) || c[3] < 0.9) return NO;
    if (isWide && MAX(MAX(c[0], c[1]), c[2]) < 0.3 && MAX(MAX(c[0], c[1]), c[2]) - MIN(MIN(c[0], c[1]), c[2]) < 0.06) return YES;
    return getComponents(paper.CGColor, p) && fabs(c[0] - p[0]) < 0.01 && fabs(c[1] - p[1]) < 0.01 && fabs(c[2] - p[2]) < 0.01;
}

static void clearLayer(CALayer *layer) {
    id owner = layer.delegate;
    if ([owner isKindOfClass:[UIView class]]) {
        ((UIView *)owner).opaque = NO;
        ((UIView *)owner).backgroundColor = [UIColor clearColor];
    }
    layer.backgroundColor = NULL;
}

// Rows, headers and element views bring the sheet's colour along. Separators are thin or translucent
// and buttons are narrower or have another colour, these stay.
static void clearPaper(CALayer *layer, CGFloat width, NSInteger depth) {
    if ([layer.delegate isKindOfClass:[UIVisualEffectView class]]) return;
    CGSize size = layer.bounds.size;
    if (layer.backgroundColor && size.height > 4 && isPaper(layer.backgroundColor, size.width >= width - 2)) clearLayer(layer);
    if ([layer.delegate isKindOfClass:%c(YTMMusicMenuTitleView)] && layer.backgroundColor) clearLayer(layer);
    if (depth == 0) return;
    for (CALayer *sublayer in [layer.sublayers copy]) {
        clearPaper(sublayer, width, depth - 1);
    }
}

static void clearBase(UIView *view) {
    if (!view) return;
    CGFloat components[4];
    if (getComponents(view.layer.backgroundColor, components) && components[3] > 0.9) {
        paper = [UIColor colorWithCGColor:view.layer.backgroundColor];
    }
    if (view.layer.backgroundColor) clearLayer(view.layer);
    view.layer.shadowOpacity = 0; // Would be one of the text now
}

#pragma mark - Bottom sheets

static void updateGlass(YTSheetContainerView *container) {
    UIVisualEffectView *glass = glassOf(container);
    UIView *sheet = [container sheet];
    UIView *host = sheet.superview; // The view port or the container
    if (!glass || !host) return;

    if (glass.superview != host) {
        [host insertSubview:glass atIndex:0];
    } else if (host.subviews.firstObject != glass) {
        [host sendSubviewToBack:glass];
    }

    CGRect frame = CGRectIntersection(sheet.frame, host.bounds);
    BOOL isHidden = CGRectIsNull(frame) || frame.size.height < 1 || frame.size.width < 1;
    if (glass.hidden != isHidden) glass.hidden = isHidden;
    if (!isHidden && !CGRectEqualToRect(glass.frame, frame)) glass.frame = frame;
}

// The header and the footer stay in place while the rows scroll. They were opaque, so now the rows
// have to end there.
static void updateFade(YTSheetContainerView *container) {
    if (!glassOf(container)) return;
    YTDialogContainerScrollView *scrollView = (YTDialogContainerScrollView *)[container contentView];
    if (![scrollView isKindOfClass:%c(YTDialogContainerScrollView)]) return;
    UIView *dialogView = [scrollView dialogView];
    UIView *headerView = [scrollView headerView];
    UIView *footerView = valueOfIvar(container, "_stickyFooterView");
    if (!dialogView) return;

    CGRect bounds = dialogView.bounds;
    CGFloat top = 0, bottom = bounds.size.height;
    if (headerView.superview == scrollView && dialogView.superview == scrollView && !headerView.hidden) {
        top = MAX(0, CGRectGetMaxY(headerView.frame) - CGRectGetMinY(dialogView.frame));
    }
    if (footerView.superview && !footerView.hidden && footerView.bounds.size.height > 0) {
        bottom = MIN(bottom, [dialogView convertPoint:CGPointZero fromView:footerView].y);
    }

    BOOL isTopCut = top > 0.5, isBottomCut = bottom < bounds.size.height - 0.5;
    if (!isTopCut && !isBottomCut) {
        if (dialogView.layer.mask) dialogView.layer.mask = nil;
        return;
    }

    CAGradientLayer *fade = objc_getAssociatedObject(dialogView, kFadeKey);
    if (!fade) {
        fade = [CAGradientLayer layer];
        objc_setAssociatedObject(dialogView, kFadeKey, fade, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGFloat height = MAX(1, bottom - top);
    CGFloat topFade = isTopCut ? MIN(MIN(kFadeHeight, top), height / 2) / height : 0;
    CGFloat bottomFade = isBottomCut ? MIN(kFadeHeight, height / 2) / height : 0;
    id opaque = (id)[UIColor blackColor].CGColor, clear = (id)[UIColor clearColor].CGColor;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    fade.frame = CGRectMake(bounds.origin.x, bounds.origin.y + top, bounds.size.width, height);
    fade.colors = @[isTopCut ? clear : opaque, opaque, opaque, isBottomCut ? clear : opaque];
    fade.locations = @[@0, @(topFade), @(1 - bottomFade), @1];
    if (dialogView.layer.mask != fade) dialogView.layer.mask = fade;
    [CATransaction commit];
}

static void roundCorners(UIView *view, CACornerMask corners) {
    view.clipsToBounds = YES;
    view.layer.cornerRadius = kSheetRadius;
    view.layer.maskedCorners = corners;
    view.layer.cornerCurve = kCACornerCurveContinuous;
}

static void styleContainer(YTSheetContainerView *container) {
    if (!glassOf(container)) return;
    UIView *sheet = [container sheet];
    UIView *footerView = valueOfIvar(container, "_stickyFooterView");
    CGFloat width = sheet.bounds.size.width;

    if (sheet.superview) roundCorners(sheet.superview, kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner);
    roundCorners(sheet, kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);
    if (sheet.layer.mask) sheet.layer.mask = nil;

    YTDialogContainerScrollView *scrollView = (YTDialogContainerScrollView *)[container contentView];
    if ([scrollView isKindOfClass:%c(YTDialogContainerScrollView)]) {
        if (scrollView.layer.mask) scrollView.layer.mask = nil;
        clearBase([scrollView dialogView]);
        clearBase([scrollView headerView]);
    }
    clearBase(scrollView);
    clearBase(sheet);
    if (width > 0) {
        clearPaper(sheet.layer, width, 12);
        if (footerView) clearPaper(footerView.layer, width, 8);
    }
    updateGlass(container);
    updateFade(container);
}

// Only sheets of the kind above have this content, others keep the app's design
static YTSheetContainerView *containerOfController(id controller) {
    if (!YTMUGlass.isEnabled || ![controller isKindOfClass:%c(YTBottomSheetController)]) return nil;
    YTSheetContainerView *container = valueOfIvar(controller, "_sheetContainer");
    if (![container isKindOfClass:%c(YTSheetContainerView)]) return nil;
    if (![[controller contentViewController] isKindOfClass:%c(YTActionSheetDialogViewController)]) return nil;
    return addGlass(container, kSheetRadius) ? container : nil;
}

static YTSheetContainerView *containerOfView(UIView *view) {
    for (NSInteger i = 0; i < 4 && view; i++, view = view.superview) {
        if ([view isKindOfClass:%c(YTSheetContainerView)]) return glassOf(view) ? (YTSheetContainerView *)view : nil;
    }
    return nil;
}

%hook YTBottomSheetController

- (void)viewWillLayoutSubviews {
    YTSheetContainerView *container = containerOfController(self); // First, its frame depends on the glass
    %orig;
    if (container) styleContainer(container);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    YTSheetContainerView *container = containerOfController(self);
    if (container) styleContainer(container);
}

%end

%hook YTSheetContainerView

// Leaves a margin around the panel. Everything in it is laid out for the smaller size.
- (void)setFrame:(CGRect)frame {
    UIView *superview = self.superview;
    if (superview && glassOf(self)) {
        CGSize size = superview.bounds.size;
        if (frame.size.width > size.width - 2 * kMargin) {
            frame.origin.x = kMargin;
            frame.size.width = MAX(0, size.width - 2 * kMargin);
        }
        // With a view port the app has a margin at the bottom already
        CGFloat overlap = CGRectGetMaxY(frame) - (size.height - kMargin);
        if (overlap > 0 && !valueOfIvar(self, "_viewPortView")) {
            if (fabs(frame.size.height - self.bounds.size.height) < 0.5) {
                frame.origin.y -= overlap;
            } else {
                frame.size.height = MAX(0, frame.size.height - overlap);
            }
        }
    }
    %orig(frame);
}

- (void)layoutSubviews {
    %orig;
    styleContainer(self);
}

- (void)addStickyFooter:(UIView *)footerView {
    %orig;
    if (glassOf(self)) [self setNeedsLayout];
}

// For each frame of the sheet's animation
- (void)sheetBehaviorDidUpdate {
    %orig;
    updateGlass(self);
    updateFade(self);
}

%end

%hook YTDraggableView

- (void)setCenter:(CGPoint)center {
    %orig;
    YTSheetContainerView *container = containerOfView(self.superview);
    if (container) {
        updateGlass(container);
        updateFade(container);
    }
}

- (void)setFrame:(CGRect)frame {
    %orig;
    YTSheetContainerView *container = containerOfView(self.superview);
    if (container) {
        updateGlass(container);
        updateFade(container);
    }
}

%end

%hook YTDialogContainerScrollView

// The app makes it as wide as the window, less a margin, each time it is laid out. That isn't the width of
// the panel while the window changes, for example when it is rotated or updated in the background. If this
// was only corrected afterwards, its size would change twice each time, so it would be laid out forever.
- (void)setFrame:(CGRect)frame {
    YTSheetContainerView *container = containerOfView(self.superview);
    if (container && [container contentView] == self) {
        CGFloat width = [container sheet].bounds.size.width;
        if (width > 0) {
            frame.origin.x = 0;
            frame.size.width = width;
        }
    }
    %orig(frame);
}

// Also called while it scrolls
- (void)layoutSubviews {
    %orig;
    YTSheetContainerView *container = containerOfView(self.superview);
    if (!container) return;
    clearPaper(self.layer, self.bounds.size.width, 11);
    updateFade(container);
}

%end

// The colours are set again when the theme changes or something is added
%hook YTActionSheetDialogViewController

- (void)applyColorPaletteTheme {
    %orig;
    YTSheetContainerView *container = containerOfController(self.parentViewController);
    if (container) styleContainer(container);
}

%end

%hook YTDefaultSheetController

- (void)applyColorPaletteTheme {
    %orig;
    YTSheetContainerView *container = containerOfController(valueOfIvar(self, "_containerViewController"));
    if (container) styleContainer(container);
}

%end

%hook YTActionSheetController

- (void)applyColorPaletteTheme {
    %orig;
    YTSheetContainerView *container = containerOfController(valueOfIvar(self, "_containerViewController"));
    if (container) styleContainer(container);
}

// A shadow around the button at the bottom while there is more to scroll
- (void)setStickyFooterButtonElevated:(BOOL)isElevated {
    %orig(isElevated && !containerOfController(valueOfIvar(self, "_containerViewController")));
}

%end

%hook YTMActionSheetController

// Gives the menu its own margins and masks its corners
- (void)actionSheetDialogViewControllerViewWillLayoutSubviews {
    YTSheetContainerView *container = containerOfController(valueOfIvar(self, "_containerViewController")); // First, see setFrame: above
    %orig;
    if (!container) return;
    UIView *view = [container contentView];
    CGRect frame = view.frame;
    frame.origin.x = 0;
    frame.size.width = [container sheet].bounds.size.width;
    if (frame.size.width > 0 && !CGRectEqualToRect(view.frame, frame)) view.frame = frame;
    styleContainer(container);
}

%end

#pragma mark - Popover menus

%hook GOOPopoverView

- (void)layoutSubviews {
    %orig;
    if (!YTMUGlass.isEnabled || ![self isKindOfClass:%c(GOOPopoverMenuView)]) return;
    UIView *contentView = valueOfIvar(self, "_contentView");
    UIVisualEffectView *glass = addGlass(self, kPopoverRadius);
    if (!glass || ![contentView isKindOfClass:[UIView class]]) return;

    if (glass.superview != self) [self insertSubview:glass atIndex:0];
    glass.frame = self.bounds;
    // The view's backgroundColor is only a value that it draws its arrow with, the menus have none
    self.layer.backgroundColor = NULL;
    if ([self.layer respondsToSelector:@selector(setElevation:)]) [(id<YTMUElevatedLayer>)self.layer setElevation:0];

    contentView.clipsToBounds = YES;
    contentView.layer.cornerRadius = kPopoverRadius;
    contentView.layer.cornerCurve = kCACornerCurveContinuous;
    clearBase(contentView);
    clearPaper(contentView.layer, contentView.bounds.size.width, 8);
}

%end
