#import "YTMUKTVStaff.h"
#import "YTMUPlayerIcons.h"
#import "Headers/Localization.h"

static const double kBefore = 35, kAfter = 70; // Values next to a page that can also be seen
static const float kMostShown = 5; // Semitones of a slide
static const double kPreview = 225; // Until a page after an interlude
static const int kLeastOnPage = 20; // Of a note that started before it
static const double kGradeDelay = 10, kGradeTime = 115;
static const float kLeastRange = 14, kMostRange = 24, kEdge = 1.5; // Semitones
static const double kMoveTime = 45;
static const NSTimeInterval kShownLater = 0.25; // While singing, so that the voice is already there and doesn't change any more
static const int kLineStep = 4; // Semitones, so that an octave has three
static const CGFloat kStaffHeight = 78, kRowHeight = 16, kSpacing = 6, kNameWidth = 17;

typedef struct {
    NSUInteger first, last; // Notes that can be seen
    double start; // Value
    float lowest, highest, middle; // Pitches
} Page;

@interface YTMUKTVStaff ()
@property (nonatomic, strong) YTMUKTVScore *score;
@property (nonatomic, strong) NSData *pages; // Only those with notes
@property (nonatomic) double length; // Of each page
@property (nonatomic) int measures;
@property (nonatomic) float range; // Semitones that fit
@end

@implementation YTMUKTVStaff

// Of all its notes, or without the few that are too far from the others to fit. Those are drawn at the edge.
static void findPitches(Page *page, const YTMUKTVNote *notes) {
    page->lowest = -INFINITY;
    page->highest = INFINITY;
    while (YES) {
        float lowest = INFINITY, highest = -INFINITY, low = 0, high = 0;
        for (NSUInteger i = page->first; i <= page->last; i++) {
            if (notes[i].pitch < page->lowest || notes[i].pitch > page->highest) continue;
            lowest = MIN(lowest, notes[i].pitch);
            highest = MAX(highest, notes[i].pitch);
        }
        page->lowest = lowest;
        page->highest = highest;
        if (highest - lowest <= kMostRange - 2 * kEdge) return;
        for (NSUInteger i = page->first; i <= page->last; i++) {
            if (notes[i].pitch < lowest || notes[i].pitch > highest) continue;
            if (notes[i].pitch < (lowest + highest) / 2) low += notes[i].end - notes[i].start;
            else high += notes[i].end - notes[i].start;
        }
        if (low < high) page->lowest = lowest + 0.5;
        else page->highest = highest - 0.5;
    }
}

- (instancetype)initWithScore:(YTMUKTVScore *)score {
    self = [super init];
    if (!self) return nil;
    self.score = score;
    const YTMUKTVNote *notes = score.notes;
    NSUInteger count = score.noteCount;
    NSMutableData *pages = [NSMutableData data];
    float range = 0;
    double beat = 60 * YTMUKTVEnvelopeRate / MAX(30, score.song.tempo), start = YTMUKTVFindFirstPage(notes, count, beat, score.song.firstBeat * YTMUKTVEnvelopeRate);
    self.measures = YTMUKTVMeasuresOfPage(beat);
    self.length = 4 * beat * self.measures;
    for (NSUInteger next = 0; next < count; start += self.length) {
        double end = start + self.length;
        BOOL hasNotes = NO;
        for (NSUInteger i = next; i < count && notes[i].start < end; i++) hasNotes |= notes[i].start >= start || notes[i].end >= start + kLeastOnPage;
        if (hasNotes) {
            Page page = {.first = next, .start = start};
            while (page.first > 0 && notes[page.first - 1].end > start - kBefore) page.first--;
            page.last = page.first;
            while (page.last + 1 < count && notes[page.last + 1].start < end + kAfter) page.last++;
            findPitches(&page, notes);
            range = MAX(range, page.highest - page.lowest);
            [pages appendBytes:&page length:sizeof(page)];
        }
        while (next < count && notes[next].end <= end) next++;
    }
    self.pages = pages;
    self.range = MAX(kLeastRange, range + 2 * kEdge);
    [self findMiddles:pages];
    return self;
}

// Only moves as far as it has to, so that high notes are also seen to be higher than those of other pages
- (void)findMiddles:(NSMutableData *)data {
    Page *pages = data.mutableBytes;
    NSUInteger count = data.length / sizeof(Page);
    float space = self.range / 2 - kEdge;
    for (NSUInteger i = 0; i < count; i++) {
        float lowest = pages[i].highest - space, highest = pages[i].lowest + space; // Of the middle
        pages[i].middle = i == 0 ? (pages[i].lowest + pages[i].highest) / 2 : MAX(lowest, MIN(highest, pages[i - 1].middle));
    }
}

// It is seen to move
- (float)middleOfPage:(NSUInteger)index atValue:(double)value {
    const Page *pages = self.pages.bytes;
    if (index == 0) return pages[index].middle;
    double shown = MAX(pages[index - 1].start + self.length, pages[index].start - kPreview), rest = 1 - MAX(0, MIN(1, (value - shown) / kMoveTime));
    return pages[index].middle - (pages[index].middle - pages[index - 1].middle) * rest * rest * rest;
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

// Around the middle, 14 wide
static UIBezierPath *vibratoSign(void) {
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(-7, 0)];
    for (int i = 0; i < 4; i++) {
        CGFloat x = -7 + 3.5 * i;
        [path addQuadCurveToPoint:CGPointMake(x + 3.5, 0) controlPoint:CGPointMake(x + 1.75, i % 2 ? 5.5 : -5.5)];
    }
    return path;
}

// An arrow that goes up
static UIBezierPath *scoopSign(void) {
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(-6, 4)];
    [path addQuadCurveToPoint:CGPointMake(4, -4) controlPoint:CGPointMake(3, 4)];
    [path moveToPoint:CGPointMake(0.5, -1.5)];
    [path addLineToPoint:CGPointMake(4, -4.5)];
    [path addLineToPoint:CGPointMake(6.5, -0.5)];
    return path;
}

// To another note and back
static UIBezierPath *turnSign(void) {
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(-7, 3)];
    [path addCurveToPoint:CGPointMake(0, -4) controlPoint1:CGPointMake(-3, 3) controlPoint2:CGPointMake(-3.5, -4)];
    [path addCurveToPoint:CGPointMake(7, 3) controlPoint1:CGPointMake(3.5, -4) controlPoint2:CGPointMake(3, 3)];
    return path;
}

static void drawSign(UIBezierPath *path, CGFloat x, CGFloat y, CGFloat scale) {
    CGAffineTransform transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(x, y), scale, scale);
    [path applyTransform:transform];
    path.lineCapStyle = kCGLineCapRound;
    path.lineJoinStyle = kCGLineJoinRound;
    path.lineWidth = 4.5 * scale;
    [[UIColor colorWithWhite:0.0 alpha:0.55] setStroke];
    [path stroke];
    path.lineWidth = 2 * scale;
    [[YTMUKTVStaff colorOfGrade:YTMUKTVGradePerfect] setStroke];
    [path stroke];
}

// At real pitches, those of C have their names
- (void)drawLinesInRect:(CGRect)rect middle:(float)middle row:(CGFloat)row scale:(CGFloat)scale {
    NSInteger key = self.score.key;
    float half = CGRectGetHeight(rect) / row / 2 + 0.5;
    for (int pitch = kLineStep * (int)ceilf((middle + key - half) / kLineStep); pitch <= middle + key + half; pitch += kLineStep) {
        BOOL isC = pitch % 12 == 0;
        CGFloat y = CGRectGetMidY(rect) - (pitch - key - middle) * row, x = CGRectGetMinX(rect) + kNameWidth * scale;
        if (isC) {
            NSAttributedString *name = textWith([NSString stringWithFormat:@"C%d", pitch / 12 - 1], 8.5 * scale, UIFontWeightSemibold, 0.55);
            [name drawAtPoint:CGPointMake(CGRectGetMinX(rect), y - [name size].height / 2)];
        }
        [[UIColor colorWithWhite:1.0 alpha:isC ? 0.3 : 0.12] setFill];
        [[UIBezierPath bezierPathWithRect:CGRectMake(x, y, CGRectGetMaxX(rect) - x, 1)] fill];
    }
}

// The way of the original singer into a note, thinner than the note itself. Nil if it is too small to be seen.
static UIBezierPath *slidePath(YTMUKTVNote note, CGFloat start, CGPoint end, CGFloat startY, CGFloat thickness) {
    static const int32_t kLeastSlide = 3, kLeastLength = 21; // Values
    static const float kLeastStep = 0.9;
    if (note.slide < kLeastSlide || note.end - note.start < kLeastLength || fabsf(note.slideFrom) < kLeastStep) return nil;
    UIBezierPath *path = [UIBezierPath bezierPath];
    path.lineWidth = 0.55 * thickness;
    path.lineCapStyle = kCGLineCapRound;
    CGFloat x = start + path.lineWidth / 2, middle = x + 0.45 * (end.x - x);
    [path moveToPoint:CGPointMake(x, startY)];
    [path addCurveToPoint:end controlPoint1:CGPointMake(middle, startY + 0.25 * (end.y - startY)) controlPoint2:CGPointMake(middle, end.y)];
    return path;
}

- (void)drawInRect:(CGRect)rect atTime:(NSTimeInterval)time scale:(CGFloat)scale {
    YTMUKTVScore *score = self.score;
    const Page *pages = self.pages.bytes;
    NSUInteger count = self.pages.length / sizeof(Page), index = 0;
    double value = [self valueAtTime:time];
    while (index + 1 < count && value >= pages[index + 1].start) index++;
    if (count == 0) return;
    // During an interlude, until shortly before the next notes
    BOOL isEmpty = index + 1 < count && value >= pages[index].start + self.length;
    if (isEmpty && value >= pages[index + 1].start - kPreview) {
        isEmpty = NO;
        index++;
    }
    Page page = pages[index];

    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    CGContextClipToRect(context, CGRectInset(rect, -8 * scale, 0));
    CGFloat edge = 7 * scale, height = CGRectGetHeight(rect) - 2 * edge, row = height / self.range;
    float middle = [self middleOfPage:index atValue:value];
    CGFloat (^yOf)(float) = ^CGFloat(float pitch) {
        return MAX(CGRectGetMinY(rect) + 2, MIN(CGRectGetMaxY(rect) - 2, CGRectGetMidY(rect) - (pitch - middle) * row));
    };
    [self drawLinesInRect:CGRectInset(rect, 0, edge) middle:middle row:row scale:scale];
    // The names stay visible next to the notes
    rect.origin.x += kNameWidth * scale;
    rect.size.width -= kNameWidth * scale;
    CGContextClipToRect(context, CGRectMake(CGRectGetMinX(rect), CGRectGetMinY(rect), CGRectGetWidth(rect) + 8 * scale, CGRectGetHeight(rect)));

    if (isEmpty) {
        CGContextRestoreGState(context);
        return [self drawGradeInRect:rect atValue:value x:CGRectGetMidX(rect) scale:scale];
    }

    CGFloat width = CGRectGetWidth(rect) / (self.length + kBefore + kAfter), thickness = MIN(9 * scale, MAX(5 * scale, row * 1.15));
    CGFloat (^xOf)(double) = ^CGFloat(double position) {
        return CGRectGetMinX(rect) + (position - page.start + kBefore) * width;
    };

    [[UIColor colorWithWhite:1.0 alpha:0.1] setFill];
    for (int i = 0; i <= self.measures; i++) [[UIBezierPath bezierPathWithRect:CGRectMake(xOf(page.start + i * self.length / self.measures), CGRectGetMinY(rect) + edge, 1, height)] fill];

    NSInteger heard = MIN((NSInteger)score.count, (NSInteger)value);
    const uint8_t *isRight = score.isRight;
    for (NSUInteger i = page.first; i <= page.last; i++) {
        YTMUKTVNote note = score.notes[i];
        CGFloat x = xOf(note.start), y = yOf(note.pitch), slideEnd = xOf(note.start + note.slide);
        UIBezierPath *slide = slidePath(note, x, CGPointMake(slideEnd, y), yOf(note.pitch + MAX(-kMostShown, MIN(kMostShown, note.slideFrom))), thickness);
        if (slide) x = slideEnd - thickness / 2;
        CGFloat barWidth = MAX(thickness, xOf(note.end) - x - 2 * scale);
        UIBezierPath *bar = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, y - thickness / 2, barWidth, thickness) cornerRadius:thickness / 2];
        // Both together, so that it isn't brighter where they meet
        CGContextSaveGState(context);
        CGContextSetAlpha(context, note.end <= value ? 0.28 : 0.45);
        if (slide) CGContextBeginTransparencyLayerWithRect(context, CGRectInset(CGRectUnion(bar.bounds, slide.bounds), -thickness, -thickness), NULL);
        [[UIColor whiteColor] set];
        [bar fill];
        [slide stroke];
        if (slide) CGContextEndTransparencyLayer(context);
        CGContextRestoreGState(context);

        NSInteger end = MIN(note.end, heard);
        [YTMUPlayerIcons.activeColor set];
        for (NSInteger first = note.start; first < end; first++) {
            if (!isRight[first]) continue;
            NSInteger last = first;
            while (last < end && isRight[last]) last++;
            // The rounded end of a short note too
            CGFloat left = xOf(first), right = last == note.end ? CGRectGetMaxX(bar.bounds) : xOf(last);
            CGContextSaveGState(context);
            CGContextClipToRect(context, CGRectMake(left, CGRectGetMinY(rect), right - left, CGRectGetHeight(rect)));
            [bar fill];
            [slide stroke];
            CGContextRestoreGState(context);
            first = last;
        }
    }

    // The voice in the octave of the closest notes
    UIBezierPath *line = [UIBezierPath bezierPath];
    line.lineWidth = 2 * scale;
    line.lineCapStyle = kCGLineCapRound;
    line.lineJoinStyle = kCGLineJoinRound;
    const float *pitches = score.pitches;
    CGPoint last = CGPointZero;
    float lastPitch = NAN, octave = 0;
    NSUInteger note = page.first;
    NSInteger firstValue = MAX(0, (NSInteger)(page.start - kBefore)), end = MIN(heard, (NSInteger)(page.start + self.length + kAfter));
    for (NSInteger i = firstValue, runEnd = firstValue; i < end; i++) {
        if (isnan(pitches[i])) {
            lastPitch = NAN;
            continue;
        }
        if (i >= runEnd) {
            // The same octave until the next break or jump, the one that fits most of it
            float sum = 0;
            for (runEnd = i; runEnd < end && !isnan(pitches[runEnd]) && (runEnd == i || fabsf(pitches[runEnd] - pitches[runEnd - 1]) <= 5); runEnd++) {
                while (note < page.last && runEnd > (score.notes[note].end + score.notes[note + 1].start) / 2) note++;
                sum += YTMUKTVPitchAt(score.notes[note], (int)runEnd) + score.key - pitches[runEnd];
            }
            octave = 12 * roundf(sum / (runEnd - i) / 12);
        }
        // Without the noise of single values
        float pitch = pitches[i];
        if (i > 0 && i + 1 < (NSInteger)score.count && fabsf(pitches[i - 1] - pitch) < 1 && fabsf(pitches[i + 1] - pitch) < 1) pitch = (pitches[i - 1] + pitch + pitches[i + 1]) / 3;
        pitch += octave - score.key;
        last = CGPointMake(xOf(i + 0.5), yOf(pitch));
        if (isnan(lastPitch) || fabsf(pitch - lastPitch) > 5) [line moveToPoint:last];
        else [line addLineToPoint:last];
        lastPitch = pitch;
    }
    [[UIColor whiteColor] setStroke];
    [line stroke];

    // How they were sung, when they are also counted
    const YTMUKTVNoteResult *results = score.results;
    for (NSUInteger i = page.first; i <= page.last && score.notes[i].end <= value - 10; i++) {
        YTMUKTVNote sung = score.notes[i];
        CGFloat start = xOf(sung.start) + 5 * scale, middle = (xOf(sung.start) + xOf(sung.end)) / 2, distance = thickness / 2 + 8 * scale;
        CGFloat y = yOf(sung.pitch) - distance;
        if (y < CGRectGetMinY(rect) + 6 * scale) y += 2 * distance; // No space above it
        if (results[i].hasScoop) {
            drawSign(scoopSign(), start, y, scale);
            middle = MAX(middle, start + 17 * scale);
        }
        if (results[i].hasVibrato) drawSign(vibratoSign(), middle, y, scale);
        else if (results[i].hasTurn) drawSign(turnSign(), middle, y, scale);
    }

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
    [self.heightAnchor constraintEqualToConstant:kRowHeight + kSpacing + kStaffHeight].active = YES;
    return self;
}

- (void)showTime:(NSTimeInterval)time {
    self.time = time - kShownLater;
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    CGFloat width = CGRectGetWidth(self.bounds);
    [self.staff drawAccuracyInRect:CGRectMake(0, 0, width, kRowHeight) atTime:self.time hasCounts:NO];
    [self.staff drawInRect:CGRectMake(0, kRowHeight + kSpacing, width, kStaffHeight) atTime:self.time scale:1];
}

@end
