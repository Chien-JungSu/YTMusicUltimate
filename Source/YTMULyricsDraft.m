#import "YTMULyricsDraft.h"

static const NSTimeInterval kLead = 3; // Before a line that is marked again

@interface YTMULyricsDraftLine ()
@property (nonatomic, copy) NSString *text;
@property (nonatomic) NSTimeInterval time;
@end

// Never changed, so that former lines can be kept
@implementation YTMULyricsDraftLine

+ (instancetype)lineWithText:(NSString *)text time:(NSTimeInterval)time {
    YTMULyricsDraftLine *line = [[self alloc] init];
    line.text = text;
    line.time = time;
    return line;
}

- (BOOL)isPause {
    return self.text.length == 0;
}

@end

// For each new line the former one that it is, or -1. Equal numbers are equal lines. As many lines between two
// that stayed the same are the same ones with corrections.
static void findFormerLines(const int *former, int formerCount, const int *lines, int count, int *found) {
    int width = count + 1;
    int *lengths = calloc((size_t)(formerCount + 1) * width, sizeof(int)); // Of the longest common part from there on
    for (int j = 0; j < count; j++) found[j] = -1;
    if (!lengths) return;
    for (int i = formerCount - 1; i >= 0; i--) {
        for (int j = count - 1; j >= 0; j--) {
            int skipped = lengths[(i + 1) * width + j] > lengths[i * width + j + 1] ? lengths[(i + 1) * width + j] : lengths[i * width + j + 1];
            lengths[i * width + j] = former[i] == lines[j] ? lengths[(i + 1) * width + j + 1] + 1 : skipped;
        }
    }
    BOOL hasSame = lengths[0] > 0; // Otherwise they are other lyrics
    int i = 0, j = 0, firstFormer = 0, first = 0;
    while (true) {
        BOOL isEnd = i >= formerCount || j >= count;
        BOOL isSame = !isEnd && former[i] == lines[j];
        if (isEnd) {
            i = formerCount;
            j = count;
        }
        if (isEnd || isSame) {
            if (i - firstFormer == j - first && hasSame) for (int k = 0; k < j - first; k++) found[first + k] = firstFormer + k;
            if (isEnd) break;
            found[j] = i;
            firstFormer = ++i;
            first = ++j;
        } else if (lengths[(i + 1) * width + j] >= lengths[i * width + j + 1]) {
            i++;
        } else {
            j++;
        }
    }
    free(lengths);
}

@interface YTMULyricsDraft ()
@property (nonatomic, copy) NSArray<YTMULyricsDraftLine *> *lines;
@property (nonatomic, strong) NSMutableArray<NSArray *> *steps; // Lines, next and time before each mark
@end

@implementation YTMULyricsDraft

- (instancetype)initWithLyrics:(YTMULyrics *)lyrics {
    self = [super init];
    if (!self) return nil;
    self.steps = [NSMutableArray array];
    NSMutableArray<YTMULyricsDraftLine *> *lines = [NSMutableArray array];
    for (YTMULyricsLine *line in lyrics.lines) {
        if (lyrics.isSynced || line.text.length > 0) [lines addObject:[YTMULyricsDraftLine lineWithText:line.text time:lyrics.isSynced ? MAX(0, line.time) : NAN]];
    }
    _text = [[lyrics.lines valueForKey:@"text"] componentsJoinedByString:@"\n"] ?: @"";
    self.lines = lines;
    self.next = [self firstMissingFrom:0];
    return self;
}

- (void)setText:(NSString *)text {
    if ([text isEqualToString:_text]) return;
    _text = [text copy];
    [self.steps removeAllObjects];

    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSUInteger timedCount = 0;
    for (NSString *untrimmed in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *line = [untrimmed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *withoutTime = [line stringByReplacingOccurrencesOfString:@"^(\\s*\\[\\d+:\\d+(\\.\\d+)?\\])+\\s*" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, line.length)];
        if (withoutTime.length < line.length) timedCount++;
        if (withoutTime.length > 0 && ![withoutTime hasPrefix:@"[ytmu-"]) [texts addObject:withoutTime];
    }

    NSMutableArray<YTMULyricsDraftLine *> *lines = [NSMutableArray array];
    if (timedCount * 2 > texts.count) {
        for (YTMULyricsLine *line in [[YTMULyrics alloc] initWithText:text].lines) [lines addObject:[YTMULyricsDraftLine lineWithText:line.text time:line.time]];
    } else {
        // Pauses belong to the line before them
        NSMutableDictionary<NSString *, NSNumber *> *numbers = [NSMutableDictionary dictionary];
        NSMutableArray<YTMULyricsDraftLine *> *former = [NSMutableArray array];
        NSMutableDictionary<NSNumber *, NSMutableArray *> *pauses = [NSMutableDictionary dictionary];
        for (YTMULyricsDraftLine *line in self.lines) {
            if (line.isPause) {
                NSNumber *previous = @((NSInteger)former.count - 1);
                if (!pauses[previous]) pauses[previous] = [NSMutableArray array];
                [pauses[previous] addObject:line];
            } else {
                [former addObject:line];
            }
        }
        int (^numberOf)(NSString *) = ^int(NSString *line) {
            if (!numbers[line]) numbers[line] = @(numbers.count);
            return numbers[line].intValue;
        };
        NSMutableData *formerNumbers = [NSMutableData dataWithLength:(former.count + 1) * sizeof(int)], *newNumbers = [NSMutableData dataWithLength:(texts.count + 1) * sizeof(int)], *found = [newNumbers mutableCopy];
        for (NSUInteger i = 0; i < former.count; i++) ((int *)formerNumbers.mutableBytes)[i] = numberOf(former[i].text);
        for (NSUInteger i = 0; i < texts.count; i++) ((int *)newNumbers.mutableBytes)[i] = numberOf(texts[i]);
        findFormerLines(formerNumbers.bytes, (int)former.count, newNumbers.bytes, (int)texts.count, found.mutableBytes);

        [lines addObjectsFromArray:pauses[@(-1)] ?: @[]];
        for (NSUInteger i = 0; i < texts.count; i++) {
            int index = ((const int *)found.bytes)[i];
            [lines addObject:[YTMULyricsDraftLine lineWithText:texts[i] time:index >= 0 ? former[index].time : NAN]];
            if (index >= 0) [lines addObjectsFromArray:pauses[@(index)] ?: @[]];
        }
    }
    self.lines = lines;
    self.next = [self firstMissingFrom:0];
}

- (NSUInteger)firstMissingFrom:(NSUInteger)start {
    for (NSUInteger i = start; i < self.lines.count; i++) if (isnan(self.lines[i].time)) return i;
    return self.lines.count;
}

- (NSUInteger)missingCount {
    NSUInteger count = 0;
    for (YTMULyricsDraftLine *line in self.lines) count += isnan(line.time);
    return count;
}

#pragma mark - Times

- (void)rememberStepAtTime:(NSTimeInterval)time {
    [self.steps addObject:@[self.lines, @(self.next), @(time)]];
}

- (BOOL)canUndo {
    return self.steps.count > 0;
}

- (NSTimeInterval)undo {
    NSArray *step = self.steps.lastObject;
    if (!step) return NAN;
    [self.steps removeLastObject];
    self.lines = step[0];
    self.next = [step[1] unsignedIntegerValue];
    return [step[2] doubleValue];
}

// Of the last line before this one, not of a pause. -1 if there is none.
- (NSTimeInterval)previousTimeOfLine:(NSUInteger)line {
    for (NSUInteger i = MIN(line, self.lines.count); i-- > 0;) {
        if (!self.lines[i].isPause && !isnan(self.lines[i].time)) return self.lines[i].time;
    }
    return -1;
}

// What was marked after the line, but isn't later anymore
- (void)removeTimesUntil:(NSTimeInterval)time from:(NSUInteger)start in:(NSMutableArray<YTMULyricsDraftLine *> *)lines {
    for (NSUInteger i = lines.count; i-- > start;) {
        if (isnan(lines[i].time) || lines[i].time > time) continue;
        if (lines[i].isPause) [lines removeObjectAtIndex:i];
        else lines[i] = [YTMULyricsDraftLine lineWithText:lines[i].text time:NAN];
    }
}

- (BOOL)markAtTime:(NSTimeInterval)time {
    NSUInteger index = self.next;
    if (index >= self.lines.count || time <= [self previousTimeOfLine:index]) return NO;
    [self rememberStepAtTime:time];
    NSMutableArray<YTMULyricsDraftLine *> *lines = [self.lines mutableCopy];
    BOOL wasMissing = isnan(lines[index].time);
    lines[index] = [YTMULyricsDraftLine lineWithText:lines[index].text time:time];
    [self removeTimesUntil:time from:index + 1 in:lines];
    while (index > 0 && lines[index - 1].isPause && lines[index - 1].time >= time) [lines removeObjectAtIndex:--index];
    self.lines = lines;

    // Only gaps are filled, or everything is marked again from here on
    NSUInteger next = index + 1;
    while (next < lines.count && lines[next].isPause) next++;
    if (wasMissing) next = [self firstMissingFrom:index];
    self.next = next < lines.count ? next : [self firstMissingFrom:0]; // Those that were skipped
    return YES;
}

- (BOOL)addPauseAtTime:(NSTimeInterval)time {
    NSUInteger index = self.next;
    if (index == 0 || self.lines[index - 1].isPause || time <= [self previousTimeOfLine:index]) return NO;
    [self rememberStepAtTime:time];
    NSMutableArray<YTMULyricsDraftLine *> *lines = [self.lines mutableCopy];
    [self removeTimesUntil:time from:index in:lines];
    [lines insertObject:[YTMULyricsDraftLine lineWithText:@"" time:time] atIndex:index];
    self.lines = lines;
    self.next = index + 1;
    return YES;
}

- (NSTimeInterval)timeBeforeLine:(NSUInteger)line {
    if (line < self.lines.count && !isnan(self.lines[line].time)) return MAX(0, self.lines[line].time - kLead);
    return MAX(0, [self previousTimeOfLine:line]); // The one before is heard first
}

- (NSInteger)lineAtTime:(NSTimeInterval)time {
    NSInteger found = -1;
    for (NSUInteger i = 0; i < self.lines.count; i++) if (self.lines[i].time <= time) found = i; // Never with NAN
    return found;
}

- (NSString *)savedTextWithTimes:(BOOL)hasTimes {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    if (hasTimes) {
        for (YTMULyricsDraftLine *line in self.lines) [texts addObject:[NSString stringWithFormat:@"[%02d:%05.2f]%@", (int)(line.time / 60), fmod(line.time, 60), line.text]];
        return [texts componentsJoinedByString:@"\n"];
    }
    // The empty lines between verses stay
    if (![self.text containsString:@"["]) return self.text;
    for (YTMULyricsDraftLine *line in self.lines) if (!line.isPause) [texts addObject:line.text];
    return [texts componentsJoinedByString:@"\n"];
}

@end
