#import "YTMULyricsDesign.h"

const CGFloat YTMULyricsDesignWidth = 360;
const CGFloat YTMULyricsDesignPadding = 22;
const CGFloat YTMULyricsDesignHeaderHeight = 99;
const CGFloat YTMULyricsDesignFooterHeight = 42;
const CGFloat YTMULyricsDesignTopMargin = 17;
const CGFloat YTMULyricsDesignBottomMargin = 22;
const CGFloat YTMULyricsDesignLineSpacing = 12;

static const CGFloat kCoverSize = 60;

// The app's own one in a single color. Its picture has a word next to it, and is only there for English.
static UIImage *logo(void) {
    static UIImage *logo;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *path = [[NSBundle mainBundle] pathForResource:@"ytm_signin_music_logo_ringo2@3x" ofType:@"png" inDirectory:nil forLocalization:@"en"];
        UIImage *picture = path ? [UIImage imageWithContentsOfFile:path] : nil;
        CGFloat height = CGImageGetHeight(picture.CGImage);
        CGImageRef icon = height > 0 ? CGImageCreateWithImageInRect(picture.CGImage, CGRectMake(0, 0, height, height)) : NULL;
        logo = icon ? [UIImage imageWithCGImage:icon] : [UIImage systemImageNamed:@"play.circle.fill"];
        CGImageRelease(icon);
    });
    return logo;
}

static BOOL isLight(UIColor *color) {
    CGFloat red = 0, green = 0, blue = 0;
    [color getRed:&red green:&green blue:&blue alpha:nil];
    return 0.299 * red + 0.587 * green + 0.114 * blue > 0.6;
}

static CGFloat heightOfText(NSString *text, NSDictionary *attributes, CGFloat width) {
    return ceil(CGRectGetHeight([text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:attributes context:nil]));
}

static NSDictionary *attributesOf(CGFloat size, UIFontWeight weight, UIColor *color) {
    return @{NSFontAttributeName: [UIFont systemFontOfSize:size weight:weight], NSForegroundColorAttributeName: color};
}

@implementation YTMULyricsDesign

+ (UIColor *)colorOfCover:(UIImage *)cover {
    uint8_t pixel[4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixel, 1, 1, 8, 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return nil;
    CGContextSetInterpolationQuality(context, kCGInterpolationMedium);
    CGContextDrawImage(context, CGRectMake(0, 0, 1, 1), cover.CGImage);
    CGContextRelease(context);

    CGFloat hue = 0, saturation = 0, brightness = 0;
    [[UIColor colorWithRed:pixel[0] / 255.0 green:pixel[1] / 255.0 blue:pixel[2] / 255.0 alpha:1.0] getHue:&hue saturation:&saturation brightness:&brightness alpha:nil];
    return [UIColor colorWithHue:hue saturation:MIN(saturation * 1.4, 0.8) brightness:MAX(0.25, MIN(brightness, 0.45)) alpha:1.0];
}

- (UIColor *)color {
    return isLight(self.background) ? [UIColor blackColor] : [UIColor whiteColor];
}

- (void)drawHeader {
    CGFloat padding = YTMULyricsDesignPadding;
    UIColor *color = self.color;
    CGFloat textX = padding;
    if (self.cover) {
        CGRect frame = CGRectMake(padding, padding, kCoverSize, kCoverSize);
        CGSize size = self.cover.size;
        CGFloat scale = MAX(kCoverSize / size.width, kCoverSize / size.height);
        size = CGSizeMake(size.width * scale, size.height * scale);
        CGContextRef context = UIGraphicsGetCurrentContext();
        CGContextSaveGState(context);
        [[UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:6] addClip];
        [self.cover drawInRect:CGRectMake(CGRectGetMidX(frame) - size.width / 2, CGRectGetMidY(frame) - size.height / 2, size.width, size.height)];
        CGContextRestoreGState(context);
        textX = CGRectGetMaxX(frame) + 14;
    }
    CGFloat textWidth = YTMULyricsDesignWidth - padding - self.trailingSpace - textX;
    NSStringDrawingOptions options = NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine;
    NSDictionary *titleAttributes = attributesOf(16, UIFontWeightSemibold, color);
    NSDictionary *artistAttributes = attributesOf(14, UIFontWeightRegular, [color colorWithAlphaComponent:0.65]);
    CGFloat titleHeight = MIN(heightOfText(self.title, titleAttributes, textWidth), 40);
    CGFloat artistHeight = self.artist.length > 0 ? 18 : 0;
    CGFloat textY = padding + MAX(0, (kCoverSize - titleHeight - artistHeight) / 2);
    [self.title drawWithRect:CGRectMake(textX, textY, textWidth, titleHeight) options:options attributes:titleAttributes context:nil];
    [self.artist drawWithRect:CGRectMake(textX, textY + titleHeight, textWidth, artistHeight) options:options attributes:artistAttributes context:nil];
    [[color colorWithAlphaComponent:0.15] setFill];
    UIRectFillUsingBlendMode(CGRectMake(padding, YTMULyricsDesignHeaderHeight - 1, YTMULyricsDesignWidth - 2 * padding, 1), kCGBlendModeNormal);
}

- (void)drawFooterAtY:(CGFloat)y {
    UIColor *color = [self.color colorWithAlphaComponent:0.6];
    [[logo() imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal] drawInRect:CGRectMake(YTMULyricsDesignPadding, y, 20, 20)];
    [@"YouTube Music" drawAtPoint:CGPointMake(YTMULyricsDesignPadding + 27, y + 1.5) withAttributes:attributesOf(14, UIFontWeightSemibold, color)];
}

@end
