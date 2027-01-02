#import <Foundation/Foundation.h>

// How Japanese lyrics are shown: the options below or a reading was changed
extern NSNotificationName const YTMUJapaneseDidChange;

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
// 1. readings chosen by the user for a single place, as [location, word, reading]
// 2. readings in the lyrics, 運命(さだめ)
// 3. other readings chosen by the user
// 4. common words that are usually read in another way in songs
// The options must be used on the main thread, everything else can be called on any thread.
@interface YTMUJapanese : NSObject
// Chosen on the page with the lyrics, for everything that shows them
@property (class, nonatomic) BOOL showsFurigana;
@property (class, nonatomic) BOOL showsRomaji;
+ (NSString *)withUsualKanji:(NSString *)text; // For ones that only look the same
+ (BOOL)isJapanese:(NSString *)text; // Of a whole song, a single line may have only kanji
+ (BOOL)isRomanized:(NSString *)text; // Japanese that is written only in romaji
+ (NSArray<YTMUJapaneseWord *> *)wordsOfLine:(NSString *)line readings:(NSDictionary<NSString *, NSString *> *)readings single:(NSArray<NSArray *> *)single;
+ (NSString *)romajiOfWords:(NSArray<YTMUJapaneseWord *> *)words;
+ (NSString *)romajiOfWords:(NSArray<YTMUJapaneseWord *> *)words line:(NSString *)line; // nil if the line looks the same
+ (NSString *)hiraganaFrom:(NSString *)text; // Of katakana and romaji, nil if something else is left
@end
