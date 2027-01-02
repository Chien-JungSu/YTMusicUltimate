#import "YTMUKTVLayout.h"
#import "YTMUKTVStaff.h"
#import "YTMULyricsDesign.h"
#import "YTMUGlass.h"
#import "YTMUPlayerIcons.h"
#import "Headers/Localization.h"

static const CGFloat kMinFontSize = 17;

static const NSTimeInterval kBreak = 6; // Without singing, nothing is shown then
static const NSTimeInterval kFade = 0.3;
static const NSTimeInterval kMove = 0.5; // To the next line
static const int kDots = 3; // One for each second before the first line after a break
static const CGFloat kOtherScale = 0.77; // Of lines that aren't sung at the moment
static const CGFloat kLineSpacing = 18;
static const CGFloat kBarWidth = 3;
static const CGFloat kWaveHeight = 42;
static const NSTimeInterval kTotalTime = 2.6; // At the end

static CGFloat clamp(CGFloat value) {
    return MAX(0, MIN(1, value));
}

#pragma mark - Line

@interface YTMUKTVPicture ()
@property (nonatomic, copy) NSArray<NSValue *> *rows;
@property (nonatomic) CGFloat rowsWidth; // All of them one after another
@property (nonatomic) CGSize imageSize;
@property (nonatomic) CGSize size;
@end

@implementation YTMUKTVPicture {
    CGImageRef _mask; // Painted with any color
}

+ (instancetype)pictureOfLine:(YTMUKTVLine *)line fontSize:(CGFloat)fontSize width:(CGFloat)width maxHeight:(CGFloat)maxHeight scale:(CGFloat)scale {
    YTMULyricsLineView *view = line.view;
    view.color = [UIColor whiteColor];
    view.fontSize = fontSize;
    while ([view heightForWidth:width] > maxHeight && view.fontSize > kMinFontSize) view.fontSize = MAX(kMinFontSize, view.fontSize - 1.5);

    YTMUKTVPicture *picture = [[YTMUKTVPicture alloc] init];
    CGSize size = CGSizeMake(width, ceil([view heightForWidth:width]));
    picture.imageSize = size;
    picture.rows = [view rowFramesForWidth:width];
    CGFloat contentWidth = 0;
    for (NSValue *row in picture.rows) {
        contentWidth = MAX(contentWidth, CGRectGetMaxX(row.CGRectValue));
        picture.rowsWidth += CGRectGetWidth(row.CGRectValue);
    }
    if (view.romaji.length > 0) {
        NSDictionary *attributes = @{NSFontAttributeName: [UIFont systemFontOfSize:15 * view.fontSize / 22 weight:UIFontWeightMedium]};
        contentWidth = MAX(contentWidth, MIN(width, ceil([view.romaji sizeWithAttributes:attributes].width)));
    }
    picture.size = CGSizeMake(MIN(width, contentWidth), size.height);

    view.frame = CGRectMake(0, 0, size.width, size.height);
    size_t pixelWidth = lround(size.width * scale), pixelHeight = lround(size.height * scale);
    CGContextRef context = CGBitmapContextCreate(NULL, pixelWidth, pixelHeight, 8, 0, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!context) return picture;
    CGContextTranslateCTM(context, 0, pixelHeight);
    CGContextScaleCTM(context, scale, -scale);
    UIGraphicsPushContext(context);
    [view drawRect:view.bounds];
    UIGraphicsPopContext();
    size_t rowSize = CGBitmapContextGetBytesPerRow(context);
    CFDataRef data = CFDataCreate(NULL, CGBitmapContextGetData(context), rowSize * pixelHeight);
    CGDataProviderRef provider = data ? CGDataProviderCreateWithCFData(data) : NULL;
    // Otherwise it paints where the values are 0
    const CGFloat decode[] = {1, 0};
    if (provider) picture->_mask = CGImageMaskCreate(pixelWidth, pixelHeight, 8, 8, rowSize, provider, decode, true);
    CGDataProviderRelease(provider);
    if (data) CFRelease(data);
    CGContextRelease(context);
    return picture;
}

- (void)dealloc {
    CGImageRelease(_mask);
}

- (void)paint:(UIColor *)color alpha:(CGFloat)alpha {
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    CGContextSetFillColorWithColor(context, [color colorWithAlphaComponent:alpha].CGColor);
    CGContextTranslateCTM(context, 0, self.imageSize.height);
    CGContextScaleCTM(context, 1, -1);
    if (_mask) CGContextDrawImage(context, CGRectMake(0, 0, self.imageSize.width, self.imageSize.height), _mask);
    CGContextRestoreGState(context);
}

- (void)drawAtPoint:(CGPoint)point scale:(CGFloat)scale alpha:(CGFloat)alpha progress:(CGFloat)progress hasShadow:(BOOL)hasShadow {
    if (alpha <= 0.01) return;
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, point.x, point.y);
    CGContextScaleCTM(context, scale, scale);
    if (hasShadow) {
        for (int offset = 1; offset <= 2; offset++) {
            CGContextSaveGState(context);
            CGContextTranslateCTM(context, 0, 1.2 * offset);
            [self paint:[UIColor blackColor] alpha:0.28 * alpha];
            CGContextRestoreGState(context);
        }
    }

    if (progress <= 0) {
        [self paint:[UIColor whiteColor] alpha:alpha];
    } else {
        // Each row with its furigana, the romaji below all of them stays white
        CGFloat top = -4, left = progress * self.rowsWidth;
        UIBezierPath *sung = [UIBezierPath bezierPath], *rest = [UIBezierPath bezierPath];
        for (NSValue *value in self.rows) {
            CGRect row = value.CGRectValue;
            CGFloat bottom = CGRectGetMaxY(row), end = progress >= 1 ? self.imageSize.width : MAX(0, MIN(CGRectGetWidth(row), left));
            left -= CGRectGetWidth(row);
            if (end > 0) [sung appendPath:[UIBezierPath bezierPathWithRect:CGRectMake(0, top, end, bottom - top)]];
            [rest appendPath:[UIBezierPath bezierPathWithRect:CGRectMake(end, top, self.imageSize.width - end, bottom - top)]];
            top = bottom;
        }
        [rest appendPath:[UIBezierPath bezierPathWithRect:CGRectMake(0, top, self.imageSize.width, self.imageSize.height + 4 - top)]];
        CGContextSaveGState(context);
        [rest addClip];
        [self paint:[UIColor whiteColor] alpha:alpha];
        CGContextRestoreGState(context);
        if (!sung.isEmpty) {
            [sung addClip];
            [self paint:YTMUPlayerIcons.activeColor alpha:alpha];
        }
    }
    CGContextRestoreGState(context);
}

@end

@implementation YTMUKTVLineView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.opaque = NO;
    self.backgroundColor = [UIColor clearColor];
    self.contentMode = UIViewContentModeRedraw;
    self.userInteractionEnabled = NO;
    return self;
}

- (void)setPicture:(YTMUKTVPicture *)picture {
    if (picture == _picture) return;
    _picture = picture;
    [self setNeedsDisplay];
}

- (void)setProgress:(CGFloat)progress {
    if (progress == _progress) return;
    _progress = progress;
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    CGSize size = self.picture.size;
    CGFloat x = self.isCentered ? MAX(0, (CGRectGetWidth(self.bounds) - size.width) / 2) : 0;
    [self.picture drawAtPoint:CGPointMake(x, (CGRectGetHeight(self.bounds) - size.height) / 2) scale:1 alpha:1 progress:self.progress hasShadow:NO];
}

@end

#pragma mark - Layout

@interface YTMUKTVLayout ()
@property (nonatomic, strong) YTMUKTVSong *song;
@property (nonatomic) YTMUKTVStyle style;
@property (nonatomic) BOOL isWide;
@property (nonatomic) NSRange lines;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, YTMUKTVPicture *> *pictures;
@property (nonatomic, strong) YTMUKTVStaff *staff;
@property (nonatomic) BOOL hasStaff, hasTotal;
@end

@implementation YTMUKTVLayout
@synthesize background = _background;

- (instancetype)initWithSong:(YTMUKTVSong *)song style:(YTMUKTVStyle)style isWide:(BOOL)isWide score:(YTMUKTVScore *)score hasStaff:(BOOL)hasStaff hasTotal:(BOOL)hasTotal {
    self = [super init];
    if (!self) return nil;
    self.song = song;
    self.style = style;
    self.isWide = isWide;
    self.lines = song.linesInVideo;
    // Its own one, it may be drawn on another thread
    if (score && (hasStaff || hasTotal)) self.staff = [[YTMUKTVStaff alloc] initWithScore:[score copy]];
    self.hasStaff = score && hasStaff;
    self.hasTotal = score && hasTotal;
    self.pictures = [NSMutableDictionary dictionary];
    return self;
}

- (CGSize)size {
    return self.isWide ? CGSizeMake(720, 405) : CGSizeMake(360, 640);
}

- (CGFloat)scale {
    return self.isWide ? 1080.0 / 405 : 3;
}

- (YTMUKTVPicture *)pictureOfLine:(NSUInteger)line {
    YTMUKTVPicture *picture = self.pictures[@(line)];
    if (picture) return picture;
    BOOL isClassic = self.style == YTMUKTVStyleClassic;
    CGFloat fontSize = isClassic ? (self.isWide ? 36 : 31) : (self.isWide ? 36 : 35);
    CGFloat width = isClassic ? (self.isWide ? 632 : 312) : CGRectGetWidth(self.linesFrame);
    CGFloat maxHeight = isClassic ? (self.isWide ? (self.hasStaff ? 86 : 100) : 98) : (self.isWide ? 150 : 180);
    picture = [YTMUKTVPicture pictureOfLine:self.song.lines[line] fontSize:fontSize width:width maxHeight:maxHeight scale:self.scale];
    return self.pictures[@(line)] = picture;
}

- (void)prepareLines {
    for (NSUInteger line = self.lines.location; line < NSMaxRange(self.lines); line++) [self pictureOfLine:line];
}

#pragma mark - Background

static CGFloat widthOf(NSString *text, CGFloat size, UIFontWeight weight) {
    return ceil([text sizeWithAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:size weight:weight]}].width);
}

// In one row
static void drawText(NSString *text, CGRect frame, CGFloat size, UIFontWeight weight, CGFloat alpha, NSTextAlignment alignment) {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    style.alignment = alignment;
    [text drawInRect:frame withAttributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:size weight:weight], NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:alpha], NSParagraphStyleAttributeName: style
    }];
}

- (void)drawCoverIn:(CGRect)frame radius:(CGFloat)radius hasShadow:(BOOL)hasShadow {
    UIImage *cover = self.song.cover;
    CGContextRef context = UIGraphicsGetCurrentContext();
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:radius];
    CGContextSaveGState(context);
    if (hasShadow) CGContextSetShadowWithColor(context, CGSizeMake(0, 10), 30, [UIColor colorWithWhite:0.0 alpha:0.5].CGColor);
    [[UIColor colorWithWhite:0.25 alpha:1.0] setFill];
    [path fill];
    CGContextRestoreGState(context);
    if (cover.size.width <= 0 || cover.size.height <= 0) return;
    CGContextSaveGState(context);
    [path addClip];
    CGFloat scale = MAX(CGRectGetWidth(frame) / cover.size.width, CGRectGetHeight(frame) / cover.size.height);
    CGSize size = CGSizeMake(cover.size.width * scale, cover.size.height * scale);
    [cover drawInRect:CGRectMake(CGRectGetMidX(frame) - size.width / 2, CGRectGetMidY(frame) - size.height / 2, size.width, size.height)];
    CGContextRestoreGState(context);
}

// The cover without its details, darker where the lyrics are
- (void)drawBlurredCover {
    CGSize size = self.size;
    CGFloat side = MAX(size.width, size.height) * 1.1;
    [[UIColor colorWithWhite:0.16 alpha:1.0] setFill];
    UIRectFill(CGRectMake(0, 0, size.width, size.height));
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    [[YTMUGlass blurredCover:self.song.cover] drawInRect:CGRectMake((size.width - side) / 2, (size.height - side) / 2, side, side)];
    NSArray *colors = @[(id)[UIColor colorWithWhite:0.0 alpha:0.3].CGColor, (id)[UIColor colorWithWhite:0.0 alpha:0.62].CGColor];
    CGGradientRef gradient = CGGradientCreateWithColors(NULL, (CFArrayRef)colors, NULL);
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, size.height * 0.25), CGPointMake(0, size.height * 0.75), kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(gradient);
}

- (UIImage *)background {
    if (_background) return _background;
    CGSize size = self.size;
    NSString *title = self.song.title, *artist = self.song.artist;
    NSString *singer = YTMUKTVSong.singer.length > 0 ? [NSString stringWithFormat:LOC(@"KTV_COVER_BY"), YTMUKTVSong.singer] : nil;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    if (artist.length > 0) [names addObject:artist];
    if (singer) [names addObject:singer];
    NSString *allNames = [names componentsJoinedByString:@" ・ "];

    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = self.scale;
    format.opaque = YES;
    format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    _background = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        BOOL isClassic = self.style == YTMUKTVStyleClassic;
        if (isClassic) {
            [self drawBlurredCover];
        } else {
            [(self.song.cover ? [YTMULyricsDesign colorOfCover:self.song.cover] : nil) ?: [UIColor colorWithWhite:0.23 alpha:1.0] setFill];
            UIRectFill(CGRectMake(0, 0, size.width, size.height));
        }

        if (isClassic && self.hasStaff) {
            [[UIColor colorWithWhite:0.0 alpha:0.32] setFill];
            UIRectFillUsingBlendMode(CGRectMake(0, 0, size.width, CGRectGetMaxY(self.staffFrame) + 8), kCGBlendModeNormal);
        }
        if (isClassic && self.hasStaff && !self.isWide) {
            [self drawCoverIn:CGRectMake(114, 176, 132, 132) radius:10 hasShadow:YES];
            drawText(title, CGRectMake(24, 322, 312, 26), 20, UIFontWeightBold, 1, NSTextAlignmentCenter);
            drawText(allNames, CGRectMake(24, 350, 312, 18), 13, UIFontWeightMedium, 0.75, NSTextAlignmentCenter);
        } else if (isClassic && self.hasStaff) {
            [self drawCoverIn:CGRectMake(28, 142, 40, 40) radius:6 hasShadow:NO];
            drawText(title, CGRectMake(78, 142, 614, 21), 16, UIFontWeightBold, 1, NSTextAlignmentLeft);
            drawText(allNames, CGRectMake(78, 164, 614, 17), 12, UIFontWeightMedium, 0.75, NSTextAlignmentLeft);
        } else if (isClassic && !self.isWide) {
            [self drawCoverIn:CGRectMake(60, 64, 240, 240) radius:14 hasShadow:YES];
            drawText(title, CGRectMake(24, 322, 312, 26), 20, UIFontWeightBold, 1, NSTextAlignmentCenter);
            drawText(allNames, CGRectMake(24, 350, 312, 18), 13, UIFontWeightMedium, 0.75, NSTextAlignmentCenter);
        } else if (isClassic) {
            CGFloat textWidth = MIN(380, MAX(widthOf(title, 23, UIFontWeightBold), MAX(widthOf(artist, 15, UIFontWeightMedium), widthOf(singer, 15, UIFontWeightMedium))));
            CGFloat x = (size.width - 146 - textWidth) / 2, textX = x + 146, y = 34 + 64 - (singer ? 38 : 27);
            [self drawCoverIn:CGRectMake(x, 34, 128, 128) radius:10 hasShadow:YES];
            drawText(title, CGRectMake(textX, y, textWidth + 1, 30), 23, UIFontWeightBold, 1, NSTextAlignmentLeft);
            drawText(artist, CGRectMake(textX, y + 34, textWidth + 1, 20), 15, UIFontWeightMedium, 0.75, NSTextAlignmentLeft);
            drawText(singer, CGRectMake(textX, y + 56, textWidth + 1, 20), 15, UIFontWeightMedium, 0.75, NSTextAlignmentLeft);
        } else if (!self.isWide) {
            [self drawCoverIn:CGRectMake(22, 28, 60, 60) radius:8 hasShadow:NO];
            drawText(title, CGRectMake(94, 37, 244, 23), 18, UIFontWeightBold, 1, NSTextAlignmentLeft);
            drawText(allNames, CGRectMake(94, 62, 244, 18), 13, UIFontWeightMedium, 0.75, NSTextAlignmentLeft);
        } else {
            [self drawCoverIn:CGRectMake(34, 44, 190, 190) radius:12 hasShadow:NO];
            drawText(title, CGRectMake(34, 250, 200, 25), 19, UIFontWeightBold, 1, NSTextAlignmentLeft);
            drawText(artist, CGRectMake(34, 280, 200, 18), 13, UIFontWeightMedium, 0.75, NSTextAlignmentLeft);
            drawText(singer, CGRectMake(34, 299, 200, 18), 13, UIFontWeightMedium, 0.75, NSTextAlignmentLeft);
        }

        YTMULyricsDesign *design = [[YTMULyricsDesign alloc] init];
        design.background = [UIColor blackColor];
        CGFloat footerY = size.height - (self.isWide ? 33 : 42);
        [design drawFooterAtY:footerY fontSize:12]; // Both fit next to each other
        drawText(LOC(@"KTV_COVER"), CGRectMake(size.width - YTMULyricsDesignPadding - 150, footerY + 2.8, 150, 20), 12, UIFontWeightSemibold, 0.6, NSTextAlignmentRight);
    }];
    return _background;
}

#pragma mark - Drawing

- (void)drawAtTime:(NSTimeInterval)time {
    if (self.style == YTMUKTVStyleClassic) {
        [self drawClassicAtTime:time];
    } else {
        [self drawLargeAtTime:time];
        [self drawProgress:clamp((time - self.song.start) / (self.song.videoEnd - self.song.start))];
    }
    if (self.hasStaff) {
        CGRect frame = self.staffFrame;
        [self.staff drawAccuracyInRect:CGRectMake(CGRectGetMinX(frame), CGRectGetMinY(frame), CGRectGetWidth(frame), 16) atTime:time hasCounts:YES];
        frame.origin.y += 22;
        frame.size.height -= 22;
        [self.staff drawInRect:frame atTime:time scale:1];
    }
    if (self.hasTotal) [self.staff drawTotalInRect:CGRectMake(0, 0, self.size.width, self.size.height) alpha:clamp((time - self.song.videoEnd + kTotalTime) / 0.4)];
}

// With what is above it
- (CGRect)staffFrame {
    if (self.style == YTMUKTVStyleClassic) return self.isWide ? CGRectMake(28, 10, 664, 114) : CGRectMake(20, 20, 320, 132);
    return self.isWide ? CGRectMake(262, 246, 424, 106) : CGRectMake(22, 466, 316, 120);
}

- (NSInteger)currentLineAtTime:(NSTimeInterval)time {
    NSInteger line = [self.song lineAtTime:time];
    return MAX((NSInteger)self.lines.location - 1, MIN((NSInteger)NSMaxRange(self.lines) - 1, line));
}

// The end of what is sung before this line, if there is a break after it. NAN otherwise. Nobody expects the first one,
// so that is always one.
- (NSTimeInterval)breakBeforeLine:(NSInteger)line {
    if (line >= (NSInteger)NSMaxRange(self.lines)) return NAN;
    BOOL isFirst = line == (NSInteger)self.lines.location;
    NSTimeInterval end = isFirst ? self.song.start - 2 : [self.song endOfLine:line - 1];
    return isFirst || [self.song startOfLine:line] - end >= kBreak ? end : NAN;
}

- (void)drawClassicLine:(NSInteger)line atTime:(NSTimeInterval)time alpha:(CGFloat)alpha {
    if (alpha <= 0 || line < (NSInteger)self.lines.location || line >= (NSInteger)NSMaxRange(self.lines)) return;
    BOOL isSecond = (line - self.lines.location) % 2;
    YTMUKTVPicture *picture = [self pictureOfLine:line];
    CGPoint point = self.isWide ? CGPointMake(44, self.hasStaff ? 198 : 178) : CGPointMake(24, 388);
    if (isSecond) point = CGPointMake(self.size.width - point.x - picture.size.width, point.y + (self.isWide ? (self.hasStaff ? 87 : 98) : 104));
    [picture drawAtPoint:point scale:1 alpha:alpha progress:[self.song progressOfLine:line atTime:time] hasShadow:YES];

    NSTimeInterval left = [self.song startOfLine:line] - time;
    if (left <= 0 || left > kDots || isnan([self breakBeforeLine:line])) return;
    for (int dot = 0; dot < (int)ceil(left); dot++) {
        [[YTMUPlayerIcons.activeColor colorWithAlphaComponent:alpha] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(point.x + dot * 15, point.y - 12, 9, 9)] fill];
    }
}

// The next one replaces the line before the current one, so both always change in turn
- (void)drawClassicAtTime:(NSTimeInterval)time {
    NSInteger current = [self currentLineAtTime:time];
    NSTimeInterval end = [self breakBeforeLine:current + 1];
    if (!isnan(end) && time > end + 0.5) {
        NSTimeInterval next = [self.song startOfLine:current + 1] - kDots - kFade;
        if (next < self.song.start + kBreak - kDots) next = self.song.start - kFade; // Not only a moment without lyrics
        CGFloat alpha = clamp((time - next) / kFade), oldAlpha = 1 - clamp((time - end - 1) / kFade);
        [self drawClassicLine:current atTime:time alpha:oldAlpha];
        [self drawClassicLine:current + 1 atTime:time alpha:alpha];
        [self drawClassicLine:current + 2 atTime:time alpha:alpha];
        return;
    }
    if (current < (NSInteger)self.lines.location) {
        [self drawClassicLine:current + 1 atTime:time alpha:1];
        [self drawClassicLine:current + 2 atTime:time alpha:1];
        return;
    }
    NSTimeInterval past = time - [self.song startOfLine:current];
    // It was already gone during the break
    BOOL hasPrevious = isnan([self breakBeforeLine:current]);
    CGFloat previousAlpha = hasPrevious ? 1 - clamp((past - 0.3) / kFade) : 0, nextAlpha = hasPrevious ? clamp((past - 0.3 - kFade) / kFade) : 1;
    // The last one can stay
    if (current + 1 >= (NSInteger)NSMaxRange(self.lines)) previousAlpha = hasPrevious ? 1 : 0;
    [self drawClassicLine:current - 1 atTime:time alpha:previousAlpha];
    [self drawClassicLine:current + 1 atTime:time alpha:isnan([self breakBeforeLine:current + 1]) ? nextAlpha : 0];
    [self drawClassicLine:current atTime:time alpha:1];
}

- (CGRect)linesFrame {
    return self.isWide ? CGRectMake(262, 14, 424, self.hasStaff ? 226 : 280) : CGRectMake(22, 112, 316, self.hasStaff ? 344 : 418);
}

- (CGFloat)scaleOfLine:(NSInteger)line at:(CGFloat)position {
    return kOtherScale + (1 - kOtherScale) * MAX(0, 1 - fabs(position - line));
}

- (void)drawLargeAtTime:(NSTimeInterval)time {
    if (self.lines.length == 0) return;
    NSInteger first = self.lines.location, end = NSMaxRange(self.lines);
    CGFloat position = first;
    for (NSInteger line = first + 1; line < end; line++) {
        CGFloat progress = clamp((time - [self.song startOfLine:line] + 0.2) / kMove);
        if (progress <= 0) break;
        position += 1 - pow(1 - progress, 3);
    }

    CGRect frame = self.linesFrame;
    CGFloat anchor = CGRectGetMinY(frame) + (self.isWide ? 74 : 96);
    NSInteger current = floor(position);
    CGFloat currentHeight = [self pictureOfLine:current].size.height * [self scaleOfLine:current at:position] + kLineSpacing;
    CGFloat y = anchor - (position - current) * currentHeight;
    for (NSInteger line = current; line < end && y < CGRectGetMaxY(frame); line++) y = [self drawLargeLine:line atTime:time position:position y:y];
    y = anchor - (position - current) * currentHeight;
    for (NSInteger line = current - 1; line >= first && y > CGRectGetMinY(frame); line--) {
        y -= [self pictureOfLine:line].size.height * [self scaleOfLine:line at:position] + kLineSpacing;
        [self drawLargeLine:line atTime:time position:position y:y];
    }
}

// Returns where the next one is
- (CGFloat)drawLargeLine:(NSInteger)line atTime:(NSTimeInterval)time position:(CGFloat)position y:(CGFloat)y {
    CGRect frame = self.linesFrame;
    YTMUKTVPicture *picture = [self pictureOfLine:line];
    CGFloat scale = [self scaleOfLine:line at:position], height = picture.size.height * scale;
    CGFloat distance = line - position;
    CGFloat alpha = distance < 0 ? MAX(0.3, 1 + 0.7 * distance) : MAX(0.3, 1 - 0.5 * MIN(1, distance) - 0.2 * MAX(0, distance - 1));
    // Fades out instead of being cut off
    alpha *= clamp((y - CGRectGetMinY(frame) + height * 0.35) / 24) * clamp((CGRectGetMaxY(frame) - y - height) / 24 + 1);
    [picture drawAtPoint:CGPointMake(CGRectGetMinX(frame), y) scale:scale alpha:alpha progress:[self.song progressOfLine:line atTime:time] hasShadow:NO];
    return y + height + kLineSpacing;
}

- (CGRect)waveFrame {
    return self.isWide ? CGRectMake(262, 303, 424, kWaveHeight) : CGRectMake(22, 540, 316, kWaveHeight);
}

- (NSUInteger)peakCount {
    return self.style == YTMUKTVStyleLarge && !self.hasStaff ? (NSUInteger)((CGRectGetWidth(self.waveFrame) + kBarWidth) / (2 * kBarWidth)) : 0;
}

- (void)drawProgress:(CGFloat)progress {
    CGRect bar = self.isWide ? CGRectMake(34, 360, 652, 2) : CGRectMake(22, 105, 316, 2);
    [[UIColor colorWithWhite:1.0 alpha:0.25] setFill];
    UIRectFillUsingBlendMode(bar, kCGBlendModeNormal);
    bar.size.width *= progress;
    [[UIColor whiteColor] setFill];
    UIRectFill(bar);

    CGRect wave = self.waveFrame;
    NSUInteger count = MIN(self.peakCount, self.peaks.length / sizeof(float));
    const float *peaks = self.peaks.bytes;
    UIBezierPath *past = [UIBezierPath bezierPath], *rest = [UIBezierPath bezierPath];
    for (NSUInteger i = 0; i < count; i++) {
        CGFloat height = MAX(kBarWidth, peaks[i] * CGRectGetHeight(wave));
        CGRect frame = CGRectMake(CGRectGetMinX(wave) + 2 * i * kBarWidth, CGRectGetMidY(wave) - height / 2, kBarWidth, height);
        [(i + 0.5) / count <= progress ? past : rest appendPath:[UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:kBarWidth / 2]];
    }
    [YTMUPlayerIcons.activeColor setFill];
    [past fill];
    [[UIColor colorWithWhite:1.0 alpha:0.3] setFill];
    [rest fill];
}

@end
