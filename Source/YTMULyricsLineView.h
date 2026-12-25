#import <UIKit/UIKit.h>
#import "YTMUJapanese.h"

// A line of Japanese lyrics with furigana above the kanji and romaji below
@interface YTMULyricsLineView : UIView
@property (nonatomic, copy) NSArray<YTMUJapaneseWord *> *words;
@property (nonatomic, copy) NSString *romaji; // nil to hide it
@property (nonatomic) BOOL showsFurigana;
@property (nonatomic, strong) UIColor *color;
- (CGFloat)heightForWidth:(CGFloat)width;
@end
