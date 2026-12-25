#import "YTMULyricsLineView.h"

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

@implementation YTMULyricsLineView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.opaque = NO;
    self.backgroundColor = [UIColor clearColor];
    self.contentMode = UIViewContentModeRedraw;
    self.color = [UIColor whiteColor];
    return self;
}

- (void)setColor:(UIColor *)color {
    _color = color;
    [self setNeedsDisplay];
}

- (UIFont *)font {
    return [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
}

- (UIFont *)rubyFont {
    return [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
}

- (NSDictionary *)romajiAttributes {
    return @{NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightMedium], NSForegroundColorAttributeName: [self.color colorWithAlphaComponent:CGColorGetAlpha(self.color.CGColor) * 0.75]};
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
    return height + (romajiHeight > 0 ? kRomajiSpacing + romajiHeight : 0);
}

- (void)drawRect:(CGRect)rect {
    CGFloat width = CGRectGetWidth(self.bounds);
    NSDictionary *attributes = @{NSFontAttributeName: [self font], NSForegroundColorAttributeName: self.color};
    NSDictionary *rubyAttributes = @{NSFontAttributeName: [self rubyFont], NSForegroundColorAttributeName: self.color};

    NSArray<YTMULyricsUnit *> *units = [self units];
    NSUInteger rows = [self layOutUnits:units width:width];
    CGFloat rubyHeight = [self rubyHeightOfUnits:units];
    CGFloat rowHeight = rubyHeight + ceil([self font].lineHeight);

    for (YTMULyricsUnit *unit in units) {
        CGFloat y = unit.row * rowHeight;
        CGFloat textWidth = [unit.text sizeWithAttributes:attributes].width;
        [unit.text drawAtPoint:CGPointMake(unit.x + (unit.width - textWidth) / 2, y + rubyHeight) withAttributes:attributes];
        if (unit.ruby) {
            CGFloat rubyWidth = [unit.ruby sizeWithAttributes:rubyAttributes].width;
            [unit.ruby drawAtPoint:CGPointMake(unit.x + (unit.width - rubyWidth) / 2, y) withAttributes:rubyAttributes];
        }
    }

    if (self.romaji.length > 0) {
        CGFloat y = rows * rowHeight + kRomajiSpacing;
        [self.romaji drawWithRect:CGRectMake(0, y, width, CGRectGetHeight(self.bounds) - y) options:NSStringDrawingUsesLineFragmentOrigin attributes:[self romajiAttributes] context:nil];
    }
}

@end
