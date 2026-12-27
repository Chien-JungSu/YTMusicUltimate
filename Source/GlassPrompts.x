#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "YTMUGlass.h"
#import "YTMUTabBar.h"

// Liquid Glass for what the app shows for a moment: messages at the bottom, dialogs and hints.
// The menus are in GlassSheets.x.

@interface MDCSnackbarMessageView : UIView
@property (nonatomic, readonly) UIView *glassEffectView; // The background, a flat colour
- (void)setMessageTextColor:(UIColor *)color;
- (void)setButtonTitleColor:(UIColor *)color forState:(UIControlState)state;
- (void)setCornerRadius:(CGFloat)radius;
@end

@interface GOOHUDMessageViewDefault : UIView
@property (nonatomic, readonly) UIView *containerView;
@property (nonatomic, readonly) UILabel *label;
@property (nonatomic, readonly) NSArray<UIView *> *buttons;
@end

@interface YTHUDSnackbarMessageView : UIView
@end

@interface YTHUDCollapsingSnackbarMessageView : UIView
@end

@interface GOODialogViewAction : NSObject
@property (nonatomic, readonly) UIButton *button;
@property (nonatomic, readonly) int style;
@end

@interface GOODialogView : UIView
@property (nonatomic, readonly) NSArray<GOODialogViewAction *> *actions;
@property (nonatomic, readonly) UIView *extraContentView;
@property (nonatomic, readonly) UILabel *subtitleLabel;
@property (nonatomic, readonly) UIView *attributedTextLabel;
@end

@interface GOOModalView : UIView
@property (nonatomic, readonly) GOODialogView *dialogView;
@end

@interface YTBubbleHintView : UIView
@property (nonatomic, readonly) UILabel *hintLabel;
@property (nonatomic, readonly) UILabel *detailsLabel;
@property (nonatomic, readonly) UIButton *acceptButton;
@property (nonatomic, readonly) UIButton *dismissButton;
@end

// Texture, which draws what the server describes
@protocol YTMUDisplayNode <NSObject>
@optional
- (id)asyncdisplaykit_node;
- (NSArray *)subnodes;
- (NSAttributedString *)attributedText;
- (void)setAttributedText:(NSAttributedString *)text;
@end

static const CGFloat kMessageRadius = 22;
static const CGFloat kDialogRadius = 28;
static const CGFloat kHintRadius = 16;
static const CGFloat kButtonHeight = 40;
static const NSInteger kHUDButtonTag = 20000; // Of the button within each view of -buttons
static const int kCancelStyle = 1;

static const void *kGlassKey = &kGlassKey;
static const void *kCapsuleKey = &kCapsuleKey;
static const void *kRetryKey = &kRetryKey;

#pragma mark - Helpers

// Adds it once, behind everything else. Touches go to the view.
static void addGlass(UIView *view, CGFloat radius) {
    if (!view || objc_getAssociatedObject(view, kGlassKey)) return;
    UIVisualEffectView *glass = [YTMUGlass viewWithRadius:radius];
    if (!glass) return;
    objc_setAssociatedObject(view, kGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    glass.userInteractionEnabled = NO;
    [view insertSubview:glass atIndex:0];
    [NSLayoutConstraint activateConstraints:@[
        [glass.topAnchor constraintEqualToAnchor:view.topAnchor],
        [glass.bottomAnchor constraintEqualToAnchor:view.bottomAnchor],
        [glass.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
        [glass.trailingAnchor constraintEqualToAnchor:view.trailingAnchor]
    ]];
}

static BOOL isLight(UIColor *color) {
    CGFloat red = 0, green = 0, blue = 0, alpha = 0;
    if (![color getRed:&red green:&green blue:&blue alpha:&alpha]) return NO;
    return 0.299 * red + 0.587 * green + 0.114 * blue > 0.5;
}

// Removes the background colours that fill the whole root, whichever layer has them
static BOOL clearBackground(CALayer *layer, CALayer *root, BOOL *wasLight) {
    if ([layer.delegate isKindOfClass:[UIVisualEffectView class]]) return NO;
    CGSize size = [root convertRect:layer.bounds fromLayer:layer].size;
    if (size.width < root.bounds.size.width * 0.95 || size.height < root.bounds.size.height * 0.95) return NO;

    BOOL isCleared = NO;
    CGColorRef color = layer.backgroundColor;
    if (color && !CGColorGetPattern(color) && CGColorGetAlpha(color) > 0.3) {
        if (wasLight && isLight([UIColor colorWithCGColor:color])) *wasLight = YES;
        layer.backgroundColor = nil;
        isCleared = YES;
    }
    for (CALayer *sublayer in [layer.sublayers copy]) {
        if (clearBackground(sublayer, root, wasLight)) isCleared = YES;
    }
    return isCleared;
}

static void whitenNode(id<YTMUDisplayNode> node) {
    if ([node isKindOfClass:%c(ASTextNode)]) {
        NSMutableAttributedString *text = [[node attributedText] mutableCopy];
        __block BOOL isChanged = NO;
        [[text copy] enumerateAttribute:NSForegroundColorAttributeName inRange:NSMakeRange(0, text.length) options:0 usingBlock:^(UIColor *color, NSRange range, BOOL *stop) {
            if ([color isKindOfClass:[UIColor class]] && isLight(color)) return;
            [text addAttribute:NSForegroundColorAttributeName value:[UIColor whiteColor] range:range];
            isChanged = YES;
        }];
        if (isChanged) [node setAttributedText:text];
    }
    if (![node respondsToSelector:@selector(subnodes)]) return;
    for (id<YTMUDisplayNode> subnode in [[node subnodes] copy]) whitenNode(subnode);
}

// For content that was dark on a light background
static void whitenText(UIView *view) {
    if ([view respondsToSelector:@selector(asyncdisplaykit_node)]) {
        id<YTMUDisplayNode> node = [(id<YTMUDisplayNode>)view asyncdisplaykit_node];
        if (node) {
            whitenNode(node);
            return;
        }
    }
    for (UIView *subview in view.subviews) whitenText(subview);
}

#pragma mark - Messages

// Of YTMToastController, with or without a button
static void styleSnackbar(MDCSnackbarMessageView *view) {
    if (!view || !YTMUGlass.isEnabled) return;
    view.glassEffectView.hidden = YES;
    addGlass(view, kMessageRadius);
    [view setCornerRadius:kMessageRadius];
    [view setMessageTextColor:[UIColor whiteColor]];
    [view setButtonTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [view setButtonTitleColor:[UIColor colorWithWhite:1 alpha:0.6] forState:UIControlStateHighlighted];
}

%hook MDCSnackbarMessageView
- (id)initWithMessage:(id)message dismissHandler:(id)handler snackbarManager:(id)manager {
    self = %orig;
    styleSnackbar(self);
    return self;
}

// The glass has its own
- (BOOL)shouldDrawLegacyShadow {
    return YTMUGlass.isEnabled ? NO : %orig;
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) styleSnackbar(self);
}
%end

// As wide as the floating tab bar
%hook MDCSnackbarOverlayView
- (CGFloat)leadingMargin {
    return YTMUGlass.isTabBarEnabled ? YTMUTabBar.margin : %orig;
}

- (CGFloat)trailingMargin {
    return YTMUGlass.isTabBarEnabled ? YTMUTabBar.margin : %orig;
}
%end

%hook GOOHUDOverlayView
- (CGFloat)sideMargin {
    return YTMUGlass.isTabBarEnabled ? YTMUTabBar.margin : %orig;
}
%end

// Of the code that the app shares with YouTube
%hook GOOHUDMessageViewDefault
- (void)pageStyleDidChange:(NSInteger)pageStyle {
    %orig;
    if (!YTMUGlass.isEnabled) return;
    addGlass(self, kMessageRadius);
    self.layer.shadowOpacity = 0;
    self.containerView.backgroundColor = [UIColor clearColor];
    self.containerView.layer.cornerRadius = kMessageRadius;
    self.label.textColor = [UIColor whiteColor];

    for (UIView *view in self.buttons) {
        UIButton *button = [view isKindOfClass:[UIView class]] ? [view viewWithTag:kHUDButtonTag] : nil;
        if (![button isKindOfClass:[UIButton class]]) continue;
        for (NSNumber *state in @[@(UIControlStateNormal), @(UIControlStateHighlighted)]) {
            NSMutableAttributedString *title = [[button attributedTitleForState:state.unsignedIntegerValue] mutableCopy];
            if (!title) continue;
            [title addAttribute:NSForegroundColorAttributeName value:[UIColor whiteColor] range:NSMakeRange(0, title.length)];
            [button setAttributedTitle:title forState:state.unsignedIntegerValue];
        }
    }
}
%end

// The server describes the content of these. It stays as it is if its background isn't found.
static void styleServerMessage(UIView *view) {
    if (!YTMUGlass.isEnabled) return;
    Ivar ivar = class_getInstanceVariable([view class], "_contentView");
    UIView *content = ivar ? object_getIvar(view, ivar) : nil;
    if (![content isKindOfClass:[UIView class]] || CGRectIsEmpty(content.bounds)) return;

    BOOL wasLight = NO;
    if (clearBackground(content.layer, content.layer, &wasLight)) {
        addGlass(view, kMessageRadius);
        view.layer.cornerRadius = kMessageRadius;
        content.layer.cornerRadius = kMessageRadius;
        if (wasLight) whitenText(content);
    } else if (!objc_getAssociatedObject(view, kGlassKey) && !objc_getAssociatedObject(view, kRetryKey)) {
        // It may not be there yet
        objc_setAssociatedObject(view, kRetryKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIView *weakView = view;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakView setNeedsLayout]; });
    }
}

%hook YTHUDSnackbarMessageView
- (void)layoutSubviews {
    %orig;
    styleServerMessage(self);
}
%end

%hook YTHUDCollapsingSnackbarMessageView
- (void)layoutSubviews {
    %orig;
    styleServerMessage(self);
}
%end

#pragma mark - Dialogs

// The menus use the same views, but aren't alerts
static BOOL isAlert(UIView *view) {
    return YTMUGlass.isEnabled && ([view isKindOfClass:%c(YTAlertView)] || [view isKindOfClass:%c(YTMAlertView)]);
}

// The buttons are only text. The newer ones, YTQTMButton, are capsules in the same colours already.
static void styleButtons(NSArray<GOODialogViewAction *> *actions) {
    GOODialogViewAction *mainAction = actions.count == 1 ? actions.firstObject : nil;
    if (actions.count > 1) {
        NSIndexSet *others = [actions indexesOfObjectsPassingTest:^BOOL(GOODialogViewAction *action, NSUInteger index, BOOL *stop) {
            return action.style != kCancelStyle;
        }];
        // None stands out if there are several
        if (others.count == 1) mainAction = actions[others.firstIndex];
    }

    for (GOODialogViewAction *action in actions) {
        UIButton *button = action.button;
        if (![button isMemberOfClass:%c(GOODialogActionMDCButton)]) continue;
        BOOL isMain = action == mainAction;

        UIView *capsule = objc_getAssociatedObject(button, kCapsuleKey);
        if (!capsule) {
            capsule = [[UIView alloc] init];
            capsule.userInteractionEnabled = NO;
            capsule.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            objc_setAssociatedObject(button, kCapsuleKey, capsule, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [button insertSubview:capsule atIndex:0];
        }
        CGRect bounds = button.bounds;
        capsule.frame = CGRectInset(bounds, 0, MAX(0, (bounds.size.height - kButtonHeight) / 2));
        capsule.layer.cornerRadius = MIN(capsule.bounds.size.height, capsule.bounds.size.width) / 2;
        capsule.backgroundColor = [UIColor colorWithWhite:1 alpha:isMain ? 1 : 0.14];

        UIColor *color = isMain ? [UIColor blackColor] : [UIColor whiteColor];
        if (![[button titleColorForState:UIControlStateNormal] isEqual:color]) [button setTitleColor:color forState:UIControlStateNormal];
        if (![button.imageView.tintColor isEqual:color]) button.imageView.tintColor = color;
    }
}

%hook GOOModalView
- (void)setDialogBackgroundColor:(UIColor *)color {
    if (!isAlert(self)) {
        %orig;
        return;
    }
    %orig([UIColor clearColor]);
    [self.dialogView setNeedsLayout];
}
%end

%hook GOODialogView
- (void)layoutSubviews {
    %orig;
    if (!isAlert(self.superview)) return;
    addGlass(self, kDialogRadius);
    self.backgroundColor = [UIColor clearColor];
    self.subtitleLabel.backgroundColor = [UIColor clearColor];
    self.attributedTextLabel.backgroundColor = [UIColor clearColor];
    self.layer.cornerRadius = kDialogRadius;
    self.clipsToBounds = YES;

    // Such as a YTTextDialogView, it has its own background
    UIView *content = self.extraContentView;
    BOOL wasLight = NO;
    if (content && !CGRectIsEmpty(content.bounds) && clearBackground(content.layer, content.layer, &wasLight) && wasLight) whitenText(content);

    styleButtons(self.actions);
}

- (void)updateButtonColors {
    %orig;
    if (isAlert(self.superview)) [self setNeedsLayout];
}
%end

// Sets its background when it appears
%hook YTTextDialogView
- (void)pageStyleDidChange:(NSInteger)pageStyle {
    %orig;
    if (!YTMUGlass.isEnabled) return;
    for (UIView *view = ((UIView *)self).superview; view; view = view.superview) {
        if (![view isKindOfClass:%c(GOODialogView)]) continue;
        [view setNeedsLayout];
        break;
    }
}
%end

#pragma mark - Hints

%hook YTBubbleHintView
- (CGFloat)bubbleHintCornerRadius {
    return YTMUGlass.isEnabled ? kHintRadius : %orig;
}

- (void)updateHintColor {
    %orig;
    if (!YTMUGlass.isEnabled) return;
    Ivar backgroundIvar = class_getInstanceVariable(%c(YTBubbleHintView), "_backgroundView");
    Ivar arrowIvar = class_getInstanceVariable(%c(YTBubbleHintView), "_arrowImage");
    UIView *background = backgroundIvar ? object_getIvar(self, backgroundIvar) : nil;
    UIView *arrow = arrowIvar ? object_getIvar(self, arrowIvar) : nil;
    if (!background) return;

    addGlass(background, kHintRadius);
    background.backgroundColor = [UIColor clearColor];
    arrow.tintColor = [UIColor colorWithWhite:0.35 alpha:0.6]; // A picture, it can't be glass
    self.hintLabel.textColor = [UIColor whiteColor];
    self.detailsLabel.textColor = [UIColor colorWithWhite:1 alpha:0.7];
    [self.acceptButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [self.dismissButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
}
%end
