#import "YTMUKTVStaff.h"
#import "YTMUPlayerIcons.h"
#import "Headers/Localization.h"

static const double kSpan = 800; // Values on one page
static const double kBefore = 40; // Until its first note
static const double kGradeDelay = 35, kGradeTime = 115; // The voice arrives a bit later
static const CGFloat kStaffHeight = 104, kRowHeight = 16, kSpacing = 8;

typedef struct {
    NSUInteger first, last; // Notes
    double start, end; // Values, the end is when the next one is shown
    float middle; // Pitch
} Page;

@interface YTMUKTVStaff ()
@property (nonatomic, strong) YTMUKTVScore *score;
@property (nonatomic, strong) NSData *pages;
@property (nonatomic) float range; // Semitones that fit
@end

@implementation YTMUKTVStaff

- (instancetype)initWithScore:(YTMUKTVScore *)score {
    self = [super init];
    if (!self) return nil;
    self.score = score;
    const YTMUKTVNote *notes = score.notes;
    NSUInteger count = score.noteCount;
    NSMutableData *pages = [NSMutableData data];
    float range = 0;
    for (NSUInteger first = 0; first < count;) {
        Page page = {.first = first, .last = first, .start = notes[first].start - kBefore};
        while (page.last + 1 < count && notes[page.last + 1].end <= page.start + kSpan - kBefore / 2) page.last++;
        if (page.last + 1 < count) {
            // Better at a break than in the middle of a line
            int widest = notes[page.last + 1].start - notes[page.last].end;
            for (NSUInteger i = page.last; i > first && notes[i].start > page.start + kSpan * 0.45; i--) {
                int gap = notes[i].start - notes[i - 1].end;
                if (gap <= widest + 10) continue;
                widest = gap;
                page.last = i - 1;
            }
        }
        float lowest = INFINITY, highest = -INFINITY;
        for (NSUInteger i = page.first; i <= page.last; i++) {
            lowest = MIN(lowest, notes[i].pitch);
            highest = MAX(highest, notes[i].pitch);
        }
        page.middle = (lowest + highest) / 2;
        range = MAX(range, highest - lowest);
        double end = notes[page.last].end;
        page.end = page.last + 1 < count ? MAX(end + 5, MIN(end + kGradeDelay + kGradeTime, notes[page.last + 1].start - 60)) : INFINITY;
        [pages appendBytes:&page length:sizeof(page)];
        first = page.last + 1;
    }
    self.pages = pages;
    self.range = MAX(12, MIN(22, range + 4));
    return self;
}

#pragma mark - Texts

+ (UIColor *)colorOfGrade:(YTMUKTVGrade)grade {
    if (grade == YTMUKTVGradePerfect) return [UIColor colorWithRed:1.0 green:0.84 blue:0.42 alpha:1.0];
    if (grade == YTMUKTVGradeGreat) return YTMUPlayerIcons.activeColor;
    return [UIColor colorWithRed:0.6 green:0.87 blue:1.0 alpha:1.0];
}

+ (NSString *)nameOfGrade:(YTMUKTVGrade)grade {
    return grade == YTMUKTVGradePerfect ? @"PERFECT" : grade == YTMUKTVGradeGreat ? @"GREAT" : grade == YTMUKTVGradeGood ? @"GOOD" : nil;
}

+ (NSAttributedString *)textOfTotal:(float)total size:(CGFloat)size alpha:(CGFloat)alpha {
    NSString *text = [NSString stringWithFormat:@"%.3f", floor(total * 1000) / 1000];
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:size weight:UIFontWeightHeavy], NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:alpha]
    }];
    NSUInteger point = [text rangeOfString:@"."].location;
    [result addAttribute:NSFontAttributeName value:[UIFont monospacedDigitSystemFontOfSize:size * 0.46 weight:UIFontWeightHeavy] range:NSMakeRange(point, text.length - point)];
    return result;
}

static NSAttributedString *textWith(NSString *text, CGFloat size, UIFontWeight weight, CGFloat alpha) {
    return [[NSAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:size weight:weight], NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:alpha]
    }];
}

static CGFloat drawInRow(NSAttributedString *text, CGFloat x, CGRect row) {
    CGSize size = [text size];
    [text drawAtPoint:CGPointMake(x, CGRectGetMidY(row) - size.height / 2)];
    return ceil(size.width);
}

- (double)valueAtTime:(NSTimeInterval)time {
    return (time - self.score.start) * YTMUKTVEnvelopeRate;
}

- (NSArray<NSAttributedString *> *)countsOf:(YTMUKTVRating)rating {
    NSMutableArray<NSAttributedString *> *texts = [NSMutableArray array];
    NSArray *counts = @[@[LOC(@"KTV_VIBRATO"), @(rating.vibratos)], @[LOC(@"KTV_SCOOP"), @(rating.scoops)], @[LOC(@"KTV_TURN"), @(rating.turns)]];
    for (NSArray *count in counts) {
        NSMutableAttributedString *text = [textWith([count[0] stringByAppendingString:@" "], 11.5, UIFontWeightMedium, 0.75) mutableCopy];
        [text appendAttributedString:textWith([count[1] stringValue], 13, UIFontWeightBold, 1)];
        [texts addObject:text];
    }
    return texts;
}

- (YTMUKTVRating)ratingAtTime:(NSTimeInterval)time {
    // The last note may not be judged completely
    return [self.score ratingUntil:MIN([self valueAtTime:time] - 10, (double)self.score.count)];
}

- (void)drawAccuracyInRect:(CGRect)rect atTime:(NSTimeInterval)time hasCounts:(BOOL)hasCounts {
    YTMUKTVRating rating = [self ratingAtTime:time];
    CGFloat x = CGRectGetMinX(rect), end = CGRectGetMaxX(rect);
    x += drawInRow(textWith(LOC(@"KTV_PITCH"), 13, UIFontWeightMedium, 0.75), x, rect) + 10;
    if (hasCounts) {
        for (NSAttributedString *text in [self countsOf:rating].reverseObjectEnumerator) {
            end -= ceil([text size].width);
            drawInRow(text, end, rect);
            end -= 12;
        }
        end -= 4;
    }
    BOOL hasNotes = self.score.noteCount > 0 && self.score.notes[0].end <= [self valueAtTime:time] - 10;
    end -= 42;
    drawInRow(textWith(hasNotes ? [NSString stringWithFormat:@"%d%%", (int)lroundf(rating.pitch)] : @"–", 15, UIFontWeightBold, 1), end + 8, rect);
    if (end - x < 20) return;
    CGRect bar = CGRectMake(x, CGRectGetMidY(rect) - 3, end - x, 6);
    [[UIColor colorWithWhite:1.0 alpha:0.2] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:bar cornerRadius:3] fill];
    bar.size.width *= rating.pitch / 100;
    if (CGRectGetWidth(bar) < 1) return;
    [YTMUPlayerIcons.activeColor setFill];
    [[UIBezierPath bezierPathWithRoundedRect:bar cornerRadius:MIN(3, CGRectGetWidth(bar) / 2)] fill];
}

- (void)drawCountsInRect:(CGRect)rect atTime:(NSTimeInterval)time {
    NSArray<NSAttributedString *> *texts = [self countsOf:[self ratingAtTime:time]];
    CGFloat last = ceil([texts[2] size].width), middle = ceil([texts[1] size].width);
    drawInRow(texts[0], CGRectGetMinX(rect), rect);
    drawInRow(texts[1], CGRectGetMidX(rect) - middle / 2, rect);
    drawInRow(texts[2], CGRectGetMaxX(rect) - last, rect);
}

- (void)drawTotalInRect:(CGRect)rect alpha:(CGFloat)alpha {
    if (alpha <= 0.01) return;
    [[UIColor colorWithWhite:0.0 alpha:0.6 * alpha] setFill];
    [[UIBezierPath bezierPathWithRect:rect] fill];
    NSMutableAttributedString *text = [[YTMUKTVStaff textOfTotal:self.score.rating.total size:78 alpha:alpha] mutableCopy];
    [text appendAttributedString:textWith([@" " stringByAppendingString:LOC(@"KTV_POINTS")], 20, UIFontWeightBold, alpha)];
    CGSize size = [text size];
    CGFloat y = CGRectGetMidY(rect) - size.height / 2 + 8;
    [text drawAtPoint:CGPointMake(CGRectGetMidX(rect) - size.width / 2, y)];
    NSAttributedString *title = textWith(LOC(@"KTV_SCORE"), 17, UIFontWeightSemibold, 0.85 * alpha);
    [title drawAtPoint:CGPointMake(CGRectGetMidX(rect) - [title size].width / 2, y - 16)];
}

#pragma mark - Staff

- (void)drawInRect:(CGRect)rect atTime:(NSTimeInterval)time scale:(CGFloat)scale {
    enum { kLines = 8 };
    YTMUKTVScore *score = self.score;
    const Page *pages = self.pages.bytes;
    NSUInteger count = self.pages.length / sizeof(Page), index = 0;
    double value = [self valueAtTime:time];
    while (index + 1 < count && value >= pages[index].end) index++;
    if (count == 0) return;
    Page page = pages[index];

    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    CGContextClipToRect(context, CGRectInset(rect, -8 * scale, 0));
    [[UIColor colorWithWhite:1.0 alpha:0.13] setFill];
    CGFloat edge = 7 * scale, height = CGRectGetHeight(rect) - 2 * edge;
    for (int i = 0; i < kLines; i++) [[UIBezierPath bezierPathWithRect:CGRectMake(CGRectGetMinX(rect), CGRectGetMinY(rect) + edge + i * height / (kLines - 1), CGRectGetWidth(rect), 1)] fill];

    CGFloat width = CGRectGetWidth(rect) / kSpan, row = height / self.range, thickness = MIN(9 * scale, MAX(5 * scale, row * 1.15));
    CGFloat (^xOf)(double) = ^CGFloat(double position) {
        return CGRectGetMinX(rect) + (position - page.start) * width;
    };
    CGFloat (^yOf)(float) = ^CGFloat(float pitch) {
        return MAX(CGRectGetMinY(rect) + 2, MIN(CGRectGetMaxY(rect) - 2, CGRectGetMidY(rect) - (pitch - page.middle) * row));
    };

    NSInteger heard = MIN((NSInteger)score.count, (NSInteger)value);
    const uint8_t *isRight = score.isRight;
    for (NSUInteger i = page.first; i <= page.last; i++) {
        YTMUKTVNote note = score.notes[i];
        CGFloat x = xOf(note.start), barWidth = MAX(thickness, xOf(note.end) - x - scale);
        UIBezierPath *bar = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, yOf(note.pitch) - thickness / 2, barWidth, thickness) cornerRadius:thickness / 2];
        [[UIColor colorWithWhite:1.0 alpha:note.end <= value ? 0.28 : 0.45] setFill];
        [bar fill];

        NSInteger end = MIN(note.end, heard);
        CGContextSaveGState(context);
        [bar addClip];
        [YTMUPlayerIcons.activeColor setFill];
        for (NSInteger first = note.start; first < end; first++) {
            if (!isRight[first]) continue;
            NSInteger last = first;
            while (last < end && isRight[last]) last++;
            // The rounded end of a short note too
            CGFloat right = last == note.end ? CGRectGetMaxX(bar.bounds) : xOf(last);
            [[UIBezierPath bezierPathWithRect:CGRectMake(xOf(first), CGRectGetMinY(bar.bounds), right - xOf(first), thickness)] fill];
            first = last;
        }
        CGContextRestoreGState(context);
    }

    // The voice in the octave of the closest note
    UIBezierPath *line = [UIBezierPath bezierPath];
    line.lineWidth = 2 * scale;
    line.lineCapStyle = kCGLineCapRound;
    line.lineJoinStyle = kCGLineJoinRound;
    const float *pitches = score.pitches;
    CGPoint last = CGPointZero;
    float lastPitch = NAN;
    NSUInteger note = page.first;
    NSInteger firstValue = MAX(0, (NSInteger)page.start), end = MIN(heard, (NSInteger)(page.start + kSpan));
    for (NSInteger i = firstValue; i < end; i++) {
        while (note < page.last && i > (score.notes[note].end + score.notes[note + 1].start) / 2) note++;
        if (isnan(pitches[i])) {
            lastPitch = NAN;
            continue;
        }
        // Without the noise of single values
        float pitch = pitches[i];
        if (i > 0 && i + 1 < (NSInteger)score.count && fabsf(pitches[i - 1] - pitch) < 1 && fabsf(pitches[i + 1] - pitch) < 1) pitch = (pitches[i - 1] + pitch + pitches[i + 1]) / 3;
        pitch = score.notes[note].pitch + YTMUKTVPitchDifference(pitch - score.key, score.notes[note].pitch);
        last = CGPointMake(xOf(i + 0.5), yOf(pitch));
        if (isnan(lastPitch) || fabsf(pitch - lastPitch) > 5) [line moveToPoint:last];
        else [line addLineToPoint:last];
        lastPitch = pitch;
    }
    [[UIColor whiteColor] setStroke];
    [line stroke];

    CGFloat x = xOf(value);
    if (x >= CGRectGetMinX(rect) && x <= CGRectGetMaxX(rect)) {
        [[UIColor colorWithWhite:1.0 alpha:0.8] setFill];
        [[UIBezierPath bezierPathWithRect:CGRectMake(x - 0.75 * scale, CGRectGetMinY(rect), 1.5 * scale, CGRectGetHeight(rect))] fill];
    }
    if (!isnan(lastPitch) && value - heard < 40) {
        BOOL fits = isRight[end - 1];
        if (fits) {
            [[YTMUPlayerIcons.activeColor colorWithAlphaComponent:0.45] setFill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(last.x - 8 * scale, last.y - 8 * scale, 16 * scale, 16 * scale)] fill];
        }
        [[UIColor whiteColor] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(last.x - 4 * scale, last.y - 4 * scale, 8 * scale, 8 * scale)] fill];
    }
    CGContextRestoreGState(context);
    [self drawGradeInRect:rect atValue:value x:x scale:scale];
}

// After each phrase
- (void)drawGradeInRect:(CGRect)rect atValue:(double)value x:(CGFloat)x scale:(CGFloat)scale {
    for (NSUInteger i = 0; i < self.score.phraseCount; i++) {
        double time = value - self.score.notes[self.score.phrases[i].last].end - kGradeDelay;
        if (time < 0 || time > kGradeTime) continue;
        YTMUKTVGrade grade = [self.score gradeOfPhrase:i];
        NSString *name = [YTMUKTVStaff nameOfGrade:grade];
        if (!name) continue;
        // Jumps out, and goes up while it disappears
        CGFloat appearing = MIN(1, time / 14), leaving = MAX(0, (time - kGradeTime + 35) / 35);
        CGFloat size = appearing < 0.7 ? 0.5 + 0.65 * appearing / 0.7 : 1.15 - 0.15 * (appearing - 0.7) / 0.3, alpha = MIN(1, 2 * appearing) * (1 - leaving);
        NSShadow *shadow = [[NSShadow alloc] init];
        shadow.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.75 * alpha];
        shadow.shadowBlurRadius = 5 * scale;
        shadow.shadowOffset = CGSizeZero;
        UIFont *font = [UIFont systemFontOfSize:23 * scale weight:UIFontWeightBlack];
        UIFontDescriptor *italic = [font.fontDescriptor fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitItalic | UIFontDescriptorTraitBold];
        NSAttributedString *text = [[NSAttributedString alloc] initWithString:name attributes:@{
            NSFontAttributeName: italic ? [UIFont fontWithDescriptor:italic size:font.pointSize] : font,
            NSForegroundColorAttributeName: [[YTMUKTVStaff colorOfGrade:grade] colorWithAlphaComponent:alpha], NSShadowAttributeName: shadow
        }];
        CGSize bounds = [text size];
        CGFloat half = bounds.width * 0.58, center = MAX(CGRectGetMinX(rect) + half, MIN(CGRectGetMaxX(rect) - half, x));
        CGContextRef context = UIGraphicsGetCurrentContext();
        CGContextSaveGState(context);
        CGContextTranslateCTM(context, center, CGRectGetMinY(rect) + (20 - 8 * leaving) * scale);
        CGContextScaleCTM(context, size, size);
        [text drawAtPoint:CGPointMake(-bounds.width / 2, -bounds.height / 2)];
        CGContextRestoreGState(context);
    }
}

@end

#pragma mark - View

@interface YTMUKTVStaffView ()
@property (nonatomic, strong) YTMUKTVStaff *staff;
@property (nonatomic) NSTimeInterval time;
@end

@implementation YTMUKTVStaffView

- (instancetype)initWithScore:(YTMUKTVScore *)score {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.staff = [[YTMUKTVStaff alloc] initWithScore:score];
    self.opaque = NO;
    self.backgroundColor = [UIColor clearColor];
    self.contentMode = UIViewContentModeRedraw;
    self.userInteractionEnabled = NO;
    [self.heightAnchor constraintEqualToConstant:kStaffHeight + 2 * (kRowHeight + kSpacing)].active = YES;
    return self;
}

- (void)showTime:(NSTimeInterval)time {
    self.time = time;
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    CGFloat width = CGRectGetWidth(self.bounds);
    [self.staff drawAccuracyInRect:CGRectMake(0, 0, width, kRowHeight) atTime:self.time hasCounts:NO];
    [self.staff drawCountsInRect:CGRectMake(0, kRowHeight + 2 * kSpacing + kStaffHeight, width, kRowHeight) atTime:self.time];
    [self.staff drawInRect:CGRectMake(0, kRowHeight + kSpacing, width, kStaffHeight) atTime:self.time scale:1];
}

@end
