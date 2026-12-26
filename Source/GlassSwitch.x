#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "YTMUGlass.h"

// All switches of the app and of this tweak's settings are drawn by the app in the old Material style.
// This puts the one of iOS, which has a thumb of Liquid Glass, in place of its parts.

@interface ABCSwitch : UIControl
@property (nonatomic, strong) UIColor *onTintColor;
@property (nonatomic, assign, readwrite, getter=isOn) BOOL on;
- (void)setOn:(BOOL)on animated:(BOOL)animated userGenerated:(BOOL)isUserGenerated;
@end

static const void *kSwitchKey = &kSwitchKey;

static UISwitch *switchOf(ABCSwitch *view) {
    return objc_getAssociatedObject(view, kSwitchKey);
}

static CGSize switchSize() {
    static CGSize size;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        size = [[UISwitch alloc] init].frame.size;
    });
    return size;
}

// The app's own setters always use the size of the old switch
static void setRectOfSuper(ABCSwitch *view, SEL selector, CGRect rect) {
    rect.size = switchSize();
    struct objc_super receiver = {view, class_getSuperclass(%c(ABCSwitch))};
    ((void (*)(struct objc_super *, SEL, CGRect))objc_msgSendSuper)(&receiver, selector, rect);
}

%hook ABCSwitch

- (void)commonInit {
    %orig;
    if (!YTMUGlass.isEnabled || switchOf(self)) return;
    for (NSString *name in @[@"_trackView", @"_thumbShadowView", @"_thumbView"]) {
        Ivar ivar = class_getInstanceVariable(%c(ABCSwitch), name.UTF8String);
        UIView *view = ivar ? object_getIvar(self, ivar) : nil;
        if (!view) return; // Would show both
        view.hidden = YES;
    }

    UISwitch *control = [[UISwitch alloc] init];
    control.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    control.onTintColor = self.onTintColor;
    control.on = self.isOn;
    control.enabled = self.isEnabled;
    [control addTarget:self action:@selector(ytmu_didSwitch:) forControlEvents:UIControlEventValueChanged];
    objc_setAssociatedObject(self, kSwitchKey, control, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self addSubview:control];
    self.frame = self.frame;
}

%new
- (void)ytmu_didSwitch:(UISwitch *)control {
    [self setOn:control.isOn animated:YES userGenerated:YES];
}

- (void)setOn:(BOOL)on animated:(BOOL)animated userGenerated:(BOOL)isUserGenerated {
    %orig;
    UISwitch *control = switchOf(self);
    if (control && control.isOn != self.isOn) [control setOn:self.isOn animated:animated]; // An action may have set it back
}

- (void)setOnTintColor:(UIColor *)color {
    %orig;
    switchOf(self).onTintColor = color;
}

- (void)setEnabled:(BOOL)isEnabled {
    %orig;
    switchOf(self).enabled = isEnabled;
}

- (void)setFrame:(CGRect)frame {
    if (switchOf(self)) setRectOfSuper(self, _cmd, frame);
    else %orig;
}

- (void)setBounds:(CGRect)bounds {
    if (switchOf(self)) setRectOfSuper(self, _cmd, bounds);
    else %orig;
}

- (CGSize)intrinsicContentSize {
    return switchOf(self) ? switchSize() : %orig;
}

- (void)layoutSubviews {
    %orig;
    UISwitch *control = switchOf(self);
    if (!control) return;
    self.layer.affineTransform = CGAffineTransformIdentity; // It is mirrored for languages from right to left, as iOS's own already is
    control.frame = self.bounds;
}

// The ripple around the old thumb
- (BOOL)inkTouchController:(id)controller shouldProcessInkTouchesAtTouchLocation:(CGPoint)location {
    return switchOf(self) ? NO : %orig;
}

%end
