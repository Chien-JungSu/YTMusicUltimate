#import <UIKit/UIKit.h>
#import "YTMUJapanese.h"

// A line of lyrics, for Japanese ones with furigana above the kanji and romaji below
@interface YTMULyricsLineView : UIView
@property (nonatomic, copy) NSArray<YTMUJapaneseWord *> *words;
@property (nonatomic, copy) NSString *romaji; // nil to hide it
@property (nonatomic) BOOL showsFurigana;
@property (nonatomic, strong) UIColor *color;
@property (nonatomic) CGFloat fontSize; // Of the line, everything else depends on it
@property (nonatomic) CGFloat minimumFontSize; // Gets smaller to fit in the bounds, 0 if it doesn't
@property (nonatomic) BOOL isCentered;
- (void)setText:(NSString *)text; // Instead of words, for other languages
- (CGFloat)heightForWidth:(CGFloat)width;
- (NSArray<NSValue *> *)rowFramesForWidth:(CGFloat)width; // Only of the text, without its readings
// Of a single line with all of it, even if it has no kanji
- (CGFloat)rowHeightWithFurigana:(BOOL)hasFurigana romaji:(BOOL)hasRomaji;
@end
