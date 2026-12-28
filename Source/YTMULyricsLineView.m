#import "YTMULyricsLineView.h"

static const CGFloat kFontSize = 22;
static const CGFloat kRomajiSpacing = 4;

// A part that is not broken over two lines
@interface YTMULyricsUnit : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *ruby;
@property (nonatomic) CGFloat width;
@property (nonatomic) CGFloat x;
@property (nonatomic) NSUInteger row;
@end

@implementation YTMULyricsUnit
@end

@implementation YTMULyricsLineView {
    CGFloat _scale; // Smaller to fit in the bounds
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.opaque = NO;
    self.backgroundColor = [UIColor clearColor];
    self.contentMode = UIViewContentModeRedraw;
    _scale = 1;
    self.fontSize = kFontSize;
    self.color = [UIColor whiteColor];
    return self;
}

- (void)setText:(NSString *)text {
    YTMURuby *piece = [[YTMURuby alloc] init];
    piece.text = text;
    YTMUJapaneseWord *word = [[YTMUJapaneseWord alloc] init];
    word.text = text;
    word.pieces = @[piece];
    self.words = @[word];
    self.romaji = nil;
}

// Relative to the usual size
- (CGFloat)sizeOf:(CGFloat)size {
    return size * _scale * self.fontSize / kFontSize;
}

- (void)setColor:(UIColor *)color {
    _color = color;
    [self setNeedsDisplay];
}

- (UIFont *)font {
    return [UIFont systemFontOfSize:[self sizeOf:kFontSize] weight:UIFontWeightBold];
}

- (UIFont *)rubyFont {
    return [UIFont systemFontOfSize:[self sizeOf:11] weight:UIFontWeightSemibold];
}

- (NSDictionary *)romajiAttributes {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = self.isCentered ? NSTextAlignmentCenter : NSTextAlignmentNatural;
    return @{NSFontAttributeName: [UIFont systemFontOfSize:[self sizeOf:15] weight:UIFontWeightMedium], NSParagraphStyleAttributeName: style, NSForegroundColorAttributeName: [self.color colorWithAlphaComponent:CGColorGetAlpha(self.color.CGColor) * 0.75]};
}

#pragma mark - Layout

// Latin words stay together, Japanese may be broken anywhere but before some characters
- (NSArray<YTMULyricsUnit *> *)units {
    static NSCharacterSet *noBreakBefore;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        noBreakBefore = [NSCharacterSet characterSetWithCharactersInString:@"、。，．,.!?！？」』）)】〉》ー〜～…ぁぃぅぇぉっゃゅょァィゥェォッャュョ"];
    });

    NSMutableArray<YTMULyricsUnit *> *units = [NSMutableArray array];
    BOOL canJoin = NO; // The last unit is part of a latin word
    for (YTMUJapaneseWord *word in self.words) {
        for (YTMURuby *piece in word.pieces) {
            if (self.showsFurigana && piece.ruby) {
                YTMULyricsUnit *unit = [[YTMULyricsUnit alloc] init];
                unit.text = piece.text;
                unit.ruby = piece.ruby;
                [units addObject:unit];
                canJoin = NO;
                continue;
            }

            NSString *text = piece.text;
            NSUInteger i = 0;
            while (i < text.length) {
                NSRange range = [text rangeOfComposedCharacterSequenceAtIndex:i];
                NSString *character = [text substringWithRange:range];
                unichar c = [text characterAtIndex:i];
                BOOL isLatin = c > ' ' && c < 0x2e80;
                BOOL staysWithPrevious = units.count > 0 && !units.lastObject.ruby && [noBreakBefore characterIsMember:c];
                if (units.count > 0 && ((isLatin && canJoin) || staysWithPrevious)) {
                    units.lastObject.text = [units.lastObject.text stringByAppendingString:character];
                } else {
                    YTMULyricsUnit *unit = [[YTMULyricsUnit alloc] init];
                    unit.text = character;
                    [units addObject:unit];
                }
                canJoin = isLatin;
                i = NSMaxRange(range);
            }
        }
    }
    return units;
}

// Returns the number of rows
- (NSUInteger)layOutUnits:(NSArray<YTMULyricsUnit *> *)units width:(CGFloat)width {
    NSDictionary *attributes = @{NSFontAttributeName: [self font]};
    NSDictionary *rubyAttributes = @{NSFontAttributeName: [self rubyFont]};
    CGFloat x = 0;
    NSUInteger row = 0;
    for (YTMULyricsUnit *unit in units) {
        unit.width = [unit.text sizeWithAttributes:attributes].width;
        if (unit.ruby) unit.width = MAX(unit.width, [unit.ruby sizeWithAttributes:rubyAttributes].width + 2);

        BOOL isSpace = [unit.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].length == 0;
        if (x > 0 && x + unit.width > width && !isSpace) {
            x = 0;
            row++;
        }
        unit.x = x;
        unit.row = row;
        if (x > 0 || row == 0 || !isSpace) x += unit.width;
    }
    return units.count > 0 ? row + 1 : 0;
}

- (CGFloat)rubyHeightOfUnits:(NSArray<YTMULyricsUnit *> *)units {
    for (YTMULyricsUnit *unit in units) {
        if (unit.ruby) return ceil([self rubyFont].lineHeight);
    }
    return 0;
}

- (CGRect)romajiRectForWidth:(CGFloat)width {
    if (self.romaji.length == 0) return CGRectZero;
    return [self.romaji boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:[self romajiAttributes] context:nil];
}

- (CGFloat)heightForWidth:(CGFloat)width {
    NSArray<YTMULyricsUnit *> *units = [self units];
    NSUInteger rows = [self layOutUnits:units width:width];
    CGFloat height = rows * ([self rubyHeightOfUnits:units] + ceil([self font].lineHeight));
    CGFloat romajiHeight = ceil(CGRectGetHeight([self romajiRectForWidth:width]));
    return height + (romajiHeight > 0 ? [self sizeOf:kRomajiSpacing] + romajiHeight : 0);
}

- (NSArray<NSValue *> *)rowFramesForWidth:(CGFloat)width {
    NSArray<YTMULyricsUnit *> *units = [self units];
    NSUInteger rows = [self layOutUnits:units width:width];
    CGFloat rubyHeight = [self rubyHeightOfUnits:units], height = ceil([self font].lineHeight);
    NSMutableArray<NSValue *> *frames = [NSMutableArray array];
    for (NSUInteger row = 0; row < rows; row++) {
        CGFloat rowWidth = 0;
        for (YTMULyricsUnit *unit in units) {
            if (unit.row == row) rowWidth = MAX(rowWidth, unit.x + unit.width);
        }
        [frames addObject:[NSValue valueWithCGRect:CGRectMake(0, row * (rubyHeight + height) + rubyHeight, MIN(rowWidth, width), height)]];
    }
    return frames;
}

- (CGFloat)rowHeightWithFurigana:(BOOL)hasFurigana romaji:(BOOL)hasRomaji {
    _scale = 1; // Drawing sets it again
    CGFloat height = ceil([self font].lineHeight);
    if (hasFurigana) height += ceil([self rubyFont].lineHeight);
    if (hasRomaji) height += [self sizeOf:kRomajiSpacing] + ceil([(UIFont *)[self romajiAttributes][NSFontAttributeName] lineHeight]);
    return height;
}

- (void)drawRect:(CGRect)rect {
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat top = 0;
    _scale = 1;
    if (self.minimumFontSize > 0) {
        CGFloat height = CGRectGetHeight(self.bounds);
        while ([self heightForWidth:width] > height + 0.5 && self.fontSize * _scale > self.minimumFontSize) _scale -= 0.05;
        top = MAX(0, floor((height - [self heightForWidth:width]) / 2));
    }

    NSDictionary *attributes = @{NSFontAttributeName: [self font], NSForegroundColorAttributeName: self.color};
    NSDictionary *rubyAttributes = @{NSFontAttributeName: [self rubyFont], NSForegroundColorAttributeName: self.color};

    NSArray<YTMULyricsUnit *> *units = [self units];
    NSUInteger rows = [self layOutUnits:units width:width];
    CGFloat rubyHeight = [self rubyHeightOfUnits:units];
    CGFloat rowHeight = rubyHeight + ceil([self font].lineHeight);

    if (self.isCentered) {
        NSMutableDictionary<NSNumber *, NSNumber *> *rowWidths = [NSMutableDictionary dictionary];
        for (YTMULyricsUnit *unit in units) rowWidths[@(unit.row)] = @(unit.x + unit.width);
        for (YTMULyricsUnit *unit in units) unit.x += MAX(0, (width - rowWidths[@(unit.row)].doubleValue) / 2);
    }

    for (YTMULyricsUnit *unit in units) {
        CGFloat y = top + unit.row * rowHeight;
        CGFloat textWidth = [unit.text sizeWithAttributes:attributes].width;
        [unit.text drawAtPoint:CGPointMake(unit.x + (unit.width - textWidth) / 2, y + rubyHeight) withAttributes:attributes];
        if (unit.ruby) {
            CGFloat rubyWidth = [unit.ruby sizeWithAttributes:rubyAttributes].width;
            [unit.ruby drawAtPoint:CGPointMake(unit.x + (unit.width - rubyWidth) / 2, y) withAttributes:rubyAttributes];
        }
    }

    if (self.romaji.length > 0) {
        CGFloat y = top + rows * rowHeight + [self sizeOf:kRomajiSpacing];
        [self.romaji drawWithRect:CGRectMake(0, y, width, CGRectGetHeight(self.bounds) - y) options:NSStringDrawingUsesLineFragmentOrigin attributes:[self romajiAttributes] context:nil];
    }
}

@end
