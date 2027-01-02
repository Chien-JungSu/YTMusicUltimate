#import <UIKit/UIKit.h>
#import "YTMUKTVAnalysis.h"
#import "YTMULyricsLineView.h"
#import "YTMUSongClip.h"

// A line of the lyrics, without those that have no text
@interface YTMUKTVLine : NSObject
@property (nonatomic, strong) YTMULyricsLineView *view;
@property (nonatomic) NSTimeInterval time; // As in the lyrics
@property (nonatomic) NSTimeInterval endTime; // Where the next one starts, also if that one has no text. 0 for the last one.
@property (nonatomic, copy) NSString *text;
@end

// A click of the metronome
typedef struct {
    int64_t frame;
    bool isAccent;
} YTMUKTVClick;

// The song of KTV mode: its audio, the part that is sung, when its lyrics are sung, and its beats. What the
// user sets for a song is remembered. All methods must be called on the main thread, but the times and audio
// can be read on any while nothing is changed.
@interface YTMUKTVSong : NSObject
- (instancetype)initWithTitle:(NSString *)title artist:(NSString *)artist lines:(NSArray<YTMUKTVLine *> *)lines clip:(YTMUSongClip *)clip;
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, copy, readonly) NSString *artist;
@property (nonatomic, copy, readonly) NSArray<YTMUKTVLine *> *lines; // At least one
@property (nonatomic, strong) UIImage *cover;

// Decodes all of it into a temporary file, which is there until this object is released
- (void)loadWithCompletion:(void (^)(BOOL success))completion;
@property (nonatomic, readonly) NSTimeInterval duration; // 0 until it is loaded
@property (nonatomic, strong, readonly) NSData *samples; // 16 bit, two channels
@property (nonatomic, strong, readonly) NSData *loudness; // floats, see YTMUKTVEnvelopeRate

// The part that is sung
@property (nonatomic, readonly) NSTimeInterval start;
@property (nonatomic, readonly) NSTimeInterval end;
- (void)setStart:(NSTimeInterval)start end:(NSTimeInterval)end;
// With a few seconds of the music before and after it, without the lines that are sung there
- (void)startAtLine:(NSUInteger)line;
- (void)endAfterLine:(NSUInteger)line;
- (void)chooseAll;
@property (nonatomic) NSTimeInterval recordedEnd; // Where the user stopped, the end of the part if everything was sung, 0 before that
@property (nonatomic, readonly) NSTimeInterval videoEnd; // A bit later than that
@property (nonatomic, readonly) NSTimeInterval videoFadeOut; // How long the music becomes quieter before it

// The same part without the vocals, and only the vocals. Takes a while. The completion isn't called if it
// is cancelled, also by changing the part.
- (void)separateWithProgress:(void (^)(float progress, BOOL isFindingNotes))progress completion:(void (^)(BOOL success))completion;
- (void)cancelSeparation;
@property (nonatomic, strong, readonly) NSData *music; // From the start to the end, nil if that changed
@property (nonatomic, strong, readonly) NSData *vocals; // floats like loudness, from the start
@property (nonatomic, strong, readonly) NSData *notes; // YTMUKTVNotes of the vocals, without the key below. Better ones with YTMUKTVModelFile.
@property (nonatomic) float bestScore; // Of the whole song, NAN if there is none
@property (nonatomic, readonly) BOOL isWhole; // Whether all lines are in the part

// Semitones higher or lower, for voices that the song doesn't fit. Only the preview has it right away, the rest
// after changeKey, which needs the music without the vocals. Its completion isn't called if it is cancelled.
@property (nonatomic) NSInteger key;
- (void)changeKeyWithProgress:(void (^)(float progress))progress completion:(void (^)(BOOL success))completion;
- (void)cancelKeyChange;
@property (nonatomic, strong, readonly) NSData *musicInKey, *vocalsInKey; // Only if the key isn't 0, see YTMUKTVKeyLevel

// When the lyrics are sung
@property (nonatomic) NSTimeInterval lyricsDelay;
@property (nonatomic, copy) void (^didMoveLyrics)(NSTimeInterval delay); // To save it
- (NSTimeInterval)startOfLine:(NSUInteger)line;
- (NSTimeInterval)endOfLine:(NSUInteger)line; // Of the voice, if the vocals are known
- (CGFloat)progressOfLine:(NSUInteger)line atTime:(NSTimeInterval)time;
- (NSInteger)lineAtTime:(NSTimeInterval)time; // -1 before the first one
@property (nonatomic, readonly) NSRange linesInPart; // That are sung
@property (nonatomic, readonly) NSRange linesInVideo; // The same up to where the user stopped

// The metronome
@property (nonatomic) double tempo; // Beats per minute, found in the song unless the user changed it
@property (nonatomic, readonly) BOOL isTempoFound;
- (void)findTempo;
@property (nonatomic) NSInteger countIn; // Beats before the song starts, 0 for none
@property (nonatomic, readonly) NSTimeInterval firstBeat; // Since the start of the part, may be before it
- (NSData *)counts; // YTMUKTVCounts before the first line, and before the song if that is much earlier
+ (NSData *)clicksOfCounts:(NSData *)counts; // YTMUKTVClicks
- (NSData *)clicksForAll;

// Of the user, shown in the video. Empty for none.
@property (class, nonatomic, copy) NSString *singer;
@end
