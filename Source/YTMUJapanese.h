#import <Foundation/Foundation.h>

// A piece of a word, with the reading that is shown above it
@interface YTMURuby : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *ruby; // nil for kana and everything else that needs none
@end

@interface YTMUJapaneseWord : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *reading; // In hiragana, nil if it isn't Japanese or unknown
@property (nonatomic, copy) NSArray<YTMURuby *> *pieces;
@property (nonatomic, readonly) BOOL hasKanji;
@end

// Readings of Japanese lyrics. Words are read by the system, except for
// 1. readings in the lyrics, 運命(さだめ)
// 2. readings chosen by the user
// 3. common words that are usually read in another way in songs
// All methods must be called on the main thread.
@interface YTMUJapanese : NSObject
+ (BOOL)isJapanese:(NSString *)text; // Of a whole song, a single line may have only kanji
+ (BOOL)isRomanized:(NSString *)text; // Japanese that is written only in romaji
+ (NSArray<YTMUJapaneseWord *> *)wordsOfLine:(NSString *)line readings:(NSDictionary<NSString *, NSString *> *)readings;
+ (NSString *)romajiOfWords:(NSArray<YTMUJapaneseWord *> *)words;
+ (NSString *)hiraganaFrom:(NSString *)text; // Of katakana and romaji, nil if something else is left
@end
