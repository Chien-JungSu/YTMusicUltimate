#import "YTMULyrics.h"

@interface YTMULyricsDraftLine : NSObject
@property (nonatomic, copy, readonly) NSString *text; // Empty where nothing is sung
@property (nonatomic, readonly) NSTimeInterval time; // NAN if it isn't known
@property (nonatomic, readonly) BOOL isPause;
@end

// Lyrics that the user writes, and whose lines get their times one after another
@interface YTMULyricsDraft : NSObject
- (instancetype)initWithLyrics:(YTMULyrics *)lyrics; // To be corrected, or nil
@property (nonatomic, copy) NSString *text; // Lines that stay the same keep their times. Can have times like LRC files.
@property (nonatomic, copy, readonly) NSArray<YTMULyricsDraftLine *> *lines; // Without empty ones, but with pauses that have a time
@property (nonatomic, readonly) NSUInteger missingCount; // Lines without a time

@property (nonatomic) NSUInteger next; // The line whose time is marked, the count of the lines at the end
- (BOOL)markAtTime:(NSTimeInterval)time; // NO if it is before the previous line
- (NSInteger)addPauseAtTime:(NSTimeInterval)time; // Between the lines at that time, which stay. -1 if there already is one.
- (void)moveLine:(NSUInteger)from to:(NSUInteger)to; // To this index afterwards. Has no time anymore if it isn't between those of the others.
- (void)deleteLines:(NSIndexSet *)indexes;
- (void)clearTimesOfLines:(NSIndexSet *)indexes; // Deletes pauses, they are nothing else
- (NSTimeInterval)undo; // Returns when the last one was marked, or NAN if something else was changed
@property (nonatomic, readonly) BOOL canUndo;
- (NSTimeInterval)timeBeforeLine:(NSUInteger)line; // To hear what comes before it
- (NSInteger)lineAtTime:(NSTimeInterval)time; // -1 if there is none

- (NSString *)savedTextWithTimes:(BOOL)hasTimes;
@end
