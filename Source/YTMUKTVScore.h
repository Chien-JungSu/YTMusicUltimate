#import <Foundation/Foundation.h>
#import "YTMUKTVPitch.h"
#import "YTMUKTVSong.h"

// The YTMUKTVNotes of the original singer, from the start of the samples, which are 16 bit with two channels. The
// second ones are taken away from the first ones. nil if it is cancelled. Takes a while, not for the main thread.
NSData *YTMUKTVNotesOf(const int16_t *samples, const int16_t *without, int64_t frames, BOOL (^isCancelled)(void));

// Compares the voice with the original one, already while it is recorded. All methods must be called on the main
// thread, but a copy can be read on any.
@interface YTMUKTVScore : NSObject <NSCopying>
@property (class, nonatomic) BOOL isOn; // Remembered
- (instancetype)initWithSong:(YTMUKTVSong *)song; // nil if nobody sings in it
@property (nonatomic, strong, readonly) YTMUKTVSong *song;

- (void)removeVoice; // For another try
- (void)addVoice:(NSData *)voice until:(NSTimeInterval)end; // As it is recorded. What was replaced is judged again.
- (void)finishVoice:(NSData *)voice until:(NSTimeInterval)end; // More exactly
@property (nonatomic, readonly) YTMUKTVRating rating;

// For the staff, all counted from the start of the part, in values
@property (nonatomic, readonly) NSTimeInterval start;
@property (nonatomic, readonly) NSInteger key;
@property (nonatomic, readonly) NSUInteger noteCount;
@property (nonatomic, readonly) const YTMUKTVNote *notes;
@property (nonatomic, readonly) const YTMUKTVNoteResult *results;
@property (nonatomic, readonly) NSTimeInterval lastEnd; // Of all that is sung, since the start of the song
@property (nonatomic, readonly) NSUInteger count; // Of what is below
@property (nonatomic, readonly) const float *pitches;
@property (nonatomic, readonly) const uint8_t *isRight;
@property (nonatomic, readonly) NSUInteger phraseCount;
@property (nonatomic, readonly) const YTMUKTVPhrase *phrases;
- (YTMUKTVGrade)gradeOfPhrase:(NSUInteger)phrase;
- (NSUInteger)countOfGrade:(YTMUKTVGrade)grade;
- (YTMUKTVRating)ratingUntil:(double)value; // Of the notes that ended

// For the page with the score
@property (nonatomic, readonly) float previousBest; // Of the whole song, NAN if there is none
@property (nonatomic, readonly) BOOL isComplete; // Up to the last note of the part, otherwise the user stopped earlier
@property (nonatomic, readonly) BOOL isOfWholeSong; // Only then it is compared and remembered
- (void)remember;
@property (nonatomic, readonly) NSString *advice; // nil if there is none
@end
