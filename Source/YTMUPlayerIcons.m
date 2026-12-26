#import "YTMUPlayerIcons.h"

static const CGFloat kLineWidth = 2;

@implementation YTMUPlayerIcons

+ (UIColor *)activeColor {
    return [UIColor colorWithRed:1.0 green:0.35 blue:0.48 alpha:1.0]; // YouTube's red, but softer
}

// The icon is 20 high, or 28 with the dot. Both are in the middle of the same space.
+ (UIImage *)iconWithWidth:(CGFloat)width isActive:(BOOL)isActive drawing:(void (^)(void))drawing {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(width + 2, 38)];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextTranslateCTM(context.CGContext, 1, isActive ? 5 : 9);
        [[UIColor blackColor] set];
        drawing();
        if (isActive) [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(width / 2 - 2, 24, 4, 4)] fill];
    }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

// The direction is 1 to the right and -1 to the left
static void drawArrow(CGFloat x, CGFloat y, CGFloat direction) {
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(x - 3.1 * direction, y - 3.1)];
    [path addLineToPoint:CGPointMake(x, y)];
    [path addLineToPoint:CGPointMake(x - 3.1 * direction, y + 3.1)];
    path.lineWidth = kLineWidth;
    path.lineCapStyle = kCGLineCapRound;
    [path stroke];
}

+ (UIImage *)shuffleIconActive:(BOOL)isActive {
    return [self iconWithWidth:23 isActive:isActive drawing:^{
        UIBezierPath *path = [UIBezierPath bezierPath];
        [path moveToPoint:CGPointMake(0, 17)];
        [path addLineToPoint:CGPointMake(1.2, 17)];
        [path addCurveToPoint:CGPointMake(6.2, 14.4) controlPoint1:CGPointMake(3.6, 17) controlPoint2:CGPointMake(4.8, 16)];
        [path addLineToPoint:CGPointMake(12.6, 6.8)];
        [path addCurveToPoint:CGPointMake(18, 4) controlPoint1:CGPointMake(14.2, 4.9) controlPoint2:CGPointMake(15.6, 4)];
        [path addLineToPoint:CGPointMake(21, 4)];

        // Both parts of the other line, which is interrupted by this one
        [path moveToPoint:CGPointMake(0, 3)];
        [path addLineToPoint:CGPointMake(1.2, 3)];
        [path addCurveToPoint:CGPointMake(6.2, 5.6) controlPoint1:CGPointMake(3.6, 3) controlPoint2:CGPointMake(4.8, 4)];
        [path addLineToPoint:CGPointMake(7.8, 7.5)];
        [path moveToPoint:CGPointMake(11.8, 12.2)];
        [path addLineToPoint:CGPointMake(12.6, 13.2)];
        [path addCurveToPoint:CGPointMake(18, 16) controlPoint1:CGPointMake(14.2, 15.1) controlPoint2:CGPointMake(15.6, 16)];
        [path addLineToPoint:CGPointMake(21, 16)];
        path.lineWidth = kLineWidth;
        [path stroke];

        drawArrow(21.6, 4, 1);
        drawArrow(21.6, 16, 1);
    }];
}

+ (UIImage *)repeatIconActive:(BOOL)isActive isOne:(BOOL)isOne {
    return [self iconWithWidth:22 isActive:isActive drawing:^{
        UIBezierPath *path = [UIBezierPath bezierPath];
        [path moveToPoint:CGPointMake(10.4, 17)];
        [path addLineToPoint:CGPointMake(17, 17)];
        [path addArcWithCenter:CGPointMake(17, 13) radius:4 startAngle:M_PI_2 endAngle:0 clockwise:NO];
        [path addLineToPoint:CGPointMake(21, 5)];
        [path addArcWithCenter:CGPointMake(17, 5) radius:4 startAngle:0 endAngle:-M_PI_2 clockwise:NO];
        if (isOne) {
            [path addLineToPoint:CGPointMake(16, 1)];
            [path moveToPoint:CGPointMake(6, 1)];
        }
        [path addLineToPoint:CGPointMake(5, 1)];
        [path addArcWithCenter:CGPointMake(5, 5) radius:4 startAngle:-M_PI_2 endAngle:M_PI clockwise:NO];
        [path addLineToPoint:CGPointMake(1, 13)];
        [path addArcWithCenter:CGPointMake(5, 13) radius:4 startAngle:M_PI endAngle:M_PI_2 clockwise:NO];
        [path addLineToPoint:CGPointMake(6, 17)];
        path.lineWidth = kLineWidth;
        [path stroke];
        drawArrow(9.8, 17, -1);

        if (!isOne) return;
        UIBezierPath *one = [UIBezierPath bezierPath];
        [one moveToPoint:CGPointMake(13.1, 9)];
        [one addLineToPoint:CGPointMake(13.1, -1)];
        [one addLineToPoint:CGPointMake(11.5, -1)];
        [one addQuadCurveToPoint:CGPointMake(8.5, 0.9) controlPoint:CGPointMake(11, 0.8)];
        [one addLineToPoint:CGPointMake(8.5, 2.3)];
        [one addLineToPoint:CGPointMake(11.1, 2.3)];
        [one addLineToPoint:CGPointMake(11.1, 9)];
        [one closePath];
        [one fill];
    }];
}

@end
