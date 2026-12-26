#import "YTMUFolderBar.h"

static const CGFloat kHeight = 36;
static const CGFloat kPadding = 14;
static const CGFloat kLiftedInset = 4; // The lens is larger while it moves
static const NSTimeInterval kLiftTime = 0.25;

// UIKit's lens, private and only since iOS 26
@protocol YTMULiquidLens
- (instancetype)initWithRestingBackground:(UIView *)background;
- (void)setLifted:(BOOL)isLifted animated:(BOOL)animated alongsideAnimations:(void (^)(void))animations completion:(void (^)(void))completion;
- (void)setLiftedContainerView:(UIView *)view;
- (void)setWarpsContentBelow:(BOOL)warpsContentBelow;
- (void)setStyle:(NSInteger)style;
@end

@interface YTMUFolderBar () <UIGestureRecognizerDelegate>
@property (nonatomic, copy, readwrite) NSArray<NSString *> *titles;
@property (nonatomic, copy) NSArray<UILabel *> *labels;
@property (nonatomic, strong) UIView *lens;
@property (nonatomic) BOOL hasLiquidLens;
@property (nonatomic) BOOL isLifted;
@property (nonatomic) NSUInteger liftCount;
@property (nonatomic) BOOL isDragging;
@property (nonatomic) CGFloat dragOffset; // From the finger to the middle of the lens
@property (nonatomic) NSUInteger draggedIndex;
@end

@implementation YTMUFolderBar

- (instancetype)initWithTitles:(NSArray<NSString *> *)titles {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    _titles = [titles copy];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    for (NSString *title in titles) {
        UILabel *label = [[UILabel alloc] init];
        label.text = title;
        label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        label.textColor = [UIColor whiteColor];
        label.textAlignment = NSTextAlignmentCenter;
        label.isAccessibilityElement = YES;
        [self addSubview:label];
        [labels addObject:label];
    }
    self.labels = labels;

    // Above the titles, as it bends what is below it
    self.lens = [self makeLens];
    self.lens.userInteractionEnabled = NO;
    [self addSubview:self.lens];
    [self updateTraits];

    [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(didTap:)]];
    // Starts at once, but only on the lens. The titles can be scrolled everywhere else.
    UILongPressGestureRecognizer *drag = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(didDrag:)];
    drag.minimumPressDuration = 0;
    drag.allowableMovement = CGFLOAT_MAX;
    drag.delegate = self;
    [self addGestureRecognizer:drag];
    return self;
}

- (UIView *)makeLens {
    UIView *background = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kHeight, kHeight)];
    background.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.2];
    background.layer.cornerRadius = kHeight / 2;
    background.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    Class lensClass = NSClassFromString(@"_UILiquidLensView");
    self.hasLiquidLens = [lensClass isSubclassOfClass:[UIView class]]
        && [lensClass instancesRespondToSelector:@selector(initWithRestingBackground:)]
        && [lensClass instancesRespondToSelector:@selector(setLifted:animated:alongsideAnimations:completion:)];
    if (!self.hasLiquidLens) return background;

    UIView<YTMULiquidLens> *lens = (UIView<YTMULiquidLens> *)[(id<YTMULiquidLens>)[lensClass alloc] initWithRestingBackground:background];
    if (!lens) {
        self.hasLiquidLens = NO;
        return background;
    }
    lens.frame = background.frame;
    if ([lens respondsToSelector:@selector(setLiftedContainerView:)]) [lens setLiftedContainerView:self];
    if ([lens respondsToSelector:@selector(setStyle:)]) [lens setStyle:1]; // The tab bar's
    if ([lens respondsToSelector:@selector(setWarpsContentBelow:)]) [lens setWarpsContentBelow:YES];
    return lens;
}

#pragma mark - Layout

- (CGFloat)widthOfLabel:(UILabel *)label {
    return MAX(kHeight, ceil(label.intrinsicContentSize.width) + 2 * kPadding);
}

- (CGSize)intrinsicContentSize {
    CGFloat width = 0;
    for (UILabel *label in self.labels) width += [self widthOfLabel:label];
    return CGSizeMake(width, kHeight);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    BOOL isRTL = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGFloat x = 0;
    for (UILabel *label in self.labels) {
        CGFloat width = [self widthOfLabel:label];
        label.frame = CGRectMake(isRTL ? CGRectGetWidth(self.bounds) - x - width : x, 0, width, CGRectGetHeight(self.bounds));
        x += width;
    }
    if (!self.isDragging && !self.isLifted) {
        [UIView performWithoutAnimation:^{
            [self moveLensToIndex:self.selectedIndex];
        }];
    }
}

- (void)resizeLensForIndex:(NSUInteger)index {
    CGFloat inset = self.isLifted && self.hasLiquidLens ? kLiftedInset : 0;
    CGRect bounds = CGRectMake(0, 0, CGRectGetWidth(self.labels[index].frame) + 2 * inset, kHeight + 2 * inset);
    if (!CGRectEqualToRect(self.lens.bounds, bounds)) self.lens.bounds = bounds;
}

- (void)moveLensToIndex:(NSUInteger)index {
    if (index >= self.labels.count) return;
    [self resizeLensForIndex:index];
    CGPoint center = self.labels[index].center;
    if (!CGPointEqualToPoint(self.lens.center, center)) self.lens.center = center;
}

- (void)animate:(void (^)(void))animations {
    UIViewAnimationOptions options = UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState;
    [UIView animateWithDuration:0.4 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0 options:options animations:animations completion:nil];
}

#pragma mark - Selection

- (void)setSelectedIndex:(NSUInteger)selectedIndex {
    if (selectedIndex >= self.labels.count || selectedIndex == _selectedIndex) return;
    _selectedIndex = selectedIndex;
    [self updateTraits];
    if (self.isDragging) return;
    if (self.window && !CGRectIsEmpty(self.bounds)) {
        [self animate:^{
            [self moveLensToIndex:selectedIndex];
        }];
        [self showSelection];
    } else {
        [self setNeedsLayout];
    }
}

- (void)updateTraits {
    [self.labels enumerateObjectsUsingBlock:^(UILabel *label, NSUInteger index, BOOL *stop) {
        label.accessibilityTraits = UIAccessibilityTraitButton | (index == self.selectedIndex ? UIAccessibilityTraitSelected : 0);
    }];
}

- (void)showSelection {
    UIView *view = self.superview;
    while (view && ![view isKindOfClass:[UIScrollView class]]) view = view.superview;
    UIScrollView *scrollView = (UIScrollView *)view;
    CGRect frame = CGRectInset(self.labels[self.selectedIndex].frame, -kPadding, 0);
    [scrollView scrollRectToVisible:[self convertRect:frame toView:scrollView] animated:YES];
}

- (void)chooseIndex:(NSUInteger)index {
    if (index == self.selectedIndex) return;
    self.selectedIndex = index;
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}

- (NSUInteger)indexAtX:(CGFloat)x {
    NSUInteger nearest = 0;
    CGFloat nearestDistance = CGFLOAT_MAX;
    for (NSUInteger index = 0; index < self.labels.count; index++) {
        CGRect frame = self.labels[index].frame;
        CGFloat distance = MAX(0, MAX(CGRectGetMinX(frame) - x, x - CGRectGetMaxX(frame)));
        if (distance < nearestDistance) {
            nearest = index;
            nearestDistance = distance;
        }
    }
    return nearest;
}

#pragma mark - Touches

- (void)lift {
    self.liftCount++;
    if (self.isLifted) return;
    self.isLifted = YES;
    if (self.hasLiquidLens) [(id<YTMULiquidLens>)self.lens setLifted:YES animated:YES alongsideAnimations:nil completion:nil];
}

// A tap is short, but the lens stays lifted until it is almost there
- (void)unliftAfterDelay {
    NSUInteger count = self.liftCount;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kLiftTime * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.liftCount != count || !strongSelf.isLifted) return;
        strongSelf.isLifted = NO;
        if (strongSelf.hasLiquidLens) [(id<YTMULiquidLens>)strongSelf.lens setLifted:NO animated:YES alongsideAnimations:nil completion:nil];
        [strongSelf animate:^{
            [strongSelf moveLensToIndex:strongSelf.selectedIndex];
        }];
    });
}

- (void)didTap:(UITapGestureRecognizer *)tap {
    [self lift];
    [self chooseIndex:[self indexAtX:[tap locationInView:self].x]];
    [self unliftAfterDelay];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    return CGRectContainsPoint(self.labels[self.selectedIndex].frame, [touch locationInView:self]);
}

- (void)didDrag:(UILongPressGestureRecognizer *)drag {
    CGFloat x = [drag locationInView:self].x;

    if (drag.state == UIGestureRecognizerStateBegan) {
        self.isDragging = YES;
        self.draggedIndex = self.selectedIndex;
        self.dragOffset = self.labels[self.selectedIndex].center.x - x;
        [self lift];
        [self animate:^{
            [self moveLensToIndex:self.selectedIndex];
        }];
    } else if (drag.state == UIGestureRecognizerStateChanged) {
        CGFloat first = self.labels.firstObject.center.x;
        CGFloat last = self.labels.lastObject.center.x;
        CGFloat center = MIN(MAX(x + self.dragOffset, MIN(first, last)), MAX(first, last));
        self.lens.center = CGPointMake(center, self.lens.center.y);

        NSUInteger index = [self indexAtX:center];
        if (index != self.draggedIndex) {
            self.draggedIndex = index;
            [self animate:^{
                [self resizeLensForIndex:index];
            }];
        }
    } else if (drag.state == UIGestureRecognizerStateEnded || drag.state == UIGestureRecognizerStateCancelled || drag.state == UIGestureRecognizerStateFailed) {
        self.isDragging = NO;
        NSUInteger index = drag.state == UIGestureRecognizerStateEnded ? self.draggedIndex : self.selectedIndex;
        [self animate:^{
            [self moveLensToIndex:index];
        }];
        [self chooseIndex:index];
        [self unliftAfterDelay];
    }
}

@end
