#import "YTMULyricsDraft.h"

static const NSTimeInterval kLead = 3; // Before a line that is marked again
static const NSTimeInterval kLeastPauseDelay = 0.3; // After the start of a line
static const NSTimeInterval kMovedPauseDelay = 3; // Of a pause that was moved after the last line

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
@property (nonatomic, strong) NSMutableArray<NSArray *> *steps; // Lines, next, time and text before each change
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
    [self.steps addObject:@[self.lines, @(self.next), @(time), self.text]];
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
    _text = step[3];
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
    for (NSUInteger i = index; i-- > 0;) {
        if (!lines[i].isPause || lines[i].time < time) continue;
        [lines removeObjectAtIndex:i];
        index--;
    }
    self.lines = lines;

    // Only gaps are filled, or everything is marked again from here on
    NSUInteger next = index + 1;
    while (next < lines.count && lines[next].isPause) next++;
    if (wasMissing) next = [self firstMissingFrom:index];
    self.next = next < lines.count ? next : [self firstMissingFrom:0]; // Those that were skipped
    return YES;
}

- (NSInteger)addPauseAtTime:(NSTimeInterval)time {
    NSInteger previous = [self lineAtTime:time];
    NSUInteger index = previous + 1, end = index;
    while (end < self.lines.count && isnan(self.lines[end].time)) end++;
    // Lines without a time may be on both sides, those before the next one were skipped
    if (self.next > index && self.next <= end) index = self.next;
    if (previous >= 0 && index == (NSUInteger)previous + 1 && (self.lines[previous].isPause || time - self.lines[previous].time < kLeastPauseDelay)) return -1;

    [self rememberStepAtTime:time];
    NSMutableArray<YTMULyricsDraftLine *> *lines = [self.lines mutableCopy];
    YTMULyricsDraftLine *pause = [YTMULyricsDraftLine lineWithText:@"" time:time];
    if (index < lines.count && lines[index].isPause) {
        lines[index] = pause; // Starts earlier
    } else {
        [lines insertObject:pause atIndex:index];
        if (self.next >= index) self.next++;
    }
    self.lines = lines;
    return index;
}

#pragma mark - Order

// The lines of the text that aren't empty, and how many empty ones are before each of them. nil if they are
// others than those of the draft, like with times.
- (NSArray<NSNumber *> *)emptyLinesOfText {
    NSMutableArray<NSNumber *> *counts = [NSMutableArray array];
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSUInteger empty = 0;
    for (NSString *untrimmed in [self.text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *line = [untrimmed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (line.length == 0) {
            empty++;
            continue;
        }
        [texts addObject:line];
        [counts addObject:@(empty)];
        empty = 0;
    }
    return [texts isEqualToArray:[self sungTexts]] ? counts : nil;
}

- (NSArray<NSString *> *)sungTexts {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (YTMULyricsDraftLine *line in self.lines) if (!line.isPause) [texts addObject:line.text];
    return texts;
}

- (void)writeTextWithEmptyLines:(NSArray<NSNumber *> *)counts {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    [[self sungTexts] enumerateObjectsUsingBlock:^(NSString *line, NSUInteger index, BOOL *stop) {
        for (NSUInteger i = index < counts.count ? counts[index].unsignedIntegerValue : 0; i > 0; i--) [texts addObject:@""];
        [texts addObject:line];
    }];
    _text = [texts componentsJoinedByString:@"\n"];
}

static BOOL isInOrder(NSArray<YTMULyricsDraftLine *> *lines) {
    NSTimeInterval last = -1;
    for (YTMULyricsDraftLine *line in lines) {
        if (isnan(line.time)) continue;
        if (line.time < last) return NO;
        last = line.time;
    }
    return YES;
}

- (void)moveLine:(NSUInteger)from to:(NSUInteger)to {
    if (from == to || from >= self.lines.count || to >= self.lines.count) return;
    NSArray<NSNumber *> *counts = [self emptyLinesOfText];
    [self rememberStepAtTime:NAN];
    NSMutableArray<YTMULyricsDraftLine *> *lines = [self.lines mutableCopy];
    YTMULyricsDraftLine *line = lines[from];
    [lines removeObjectAtIndex:from];
    [lines insertObject:line atIndex:to];

    // Only this one is changed, the others were marked where they are heard
    if (!isInOrder(lines)) {
        NSTimeInterval time = NAN;
        if (line.isPause) {
            NSTimeInterval before = NAN, after = NAN;
            for (NSUInteger i = to; i-- > 0 && isnan(before);) before = lines[i].time;
            for (NSUInteger i = to + 1; i < lines.count && isnan(after); i++) after = lines[i].time;
            time = isnan(after) ? before + kMovedPauseDelay : ((isnan(before) ? 0 : before) + after) / 2;
        }
        lines[to] = [YTMULyricsDraftLine lineWithText:line.text time:time];
    }
    self.lines = lines;
    if (self.next == from) self.next = to;
    else if (from < self.next && to >= self.next && self.next < lines.count) self.next--;
    else if (from > self.next && to <= self.next) self.next++;
    if (self.next == lines.count) self.next = [self firstMissingFrom:0];
    [self writeTextWithEmptyLines:counts];
}

- (void)deleteLines:(NSIndexSet *)indexes {
    indexes = [indexes indexesPassingTest:^BOOL(NSUInteger index, BOOL *stop) {
        return index < self.lines.count;
    }];
    if (indexes.count == 0) return;
    // A verse stays apart from the next one
    NSArray<NSNumber *> *counts = [self emptyLinesOfText];
    NSMutableArray<NSNumber *> *left = [NSMutableArray array];
    NSUInteger sung = 0, empty = 0;
    for (NSUInteger i = 0; i < self.lines.count && counts; i++) {
        if (self.lines[i].isPause) continue;
        NSUInteger before = counts[sung++].unsignedIntegerValue;
        empty = MAX(empty, before);
        if ([indexes containsIndex:i]) continue;
        [left addObject:@(left.count > 0 ? empty : 0)];
        empty = 0;
    }

    [self rememberStepAtTime:NAN];
    NSMutableArray<YTMULyricsDraftLine *> *lines = [self.lines mutableCopy];
    [lines removeObjectsAtIndexes:indexes];
    BOOL wasNext = [indexes containsIndex:self.next];
    NSUInteger next = self.next - [indexes countOfIndexesInRange:NSMakeRange(0, self.next)];
    self.lines = lines;
    if (wasNext) next = [self firstMissingFrom:next];
    self.next = next < lines.count ? next : [self firstMissingFrom:0];
    [self writeTextWithEmptyLines:counts ? left : nil];
}

- (void)clearTimesOfLines:(NSIndexSet *)indexes {
    NSMutableArray<YTMULyricsDraftLine *> *lines = [NSMutableArray array];
    BOOL hasChanged = NO;
    for (NSUInteger i = 0; i < self.lines.count; i++) {
        YTMULyricsDraftLine *line = self.lines[i];
        BOOL isCleared = [indexes containsIndex:i] && !isnan(line.time);
        hasChanged |= isCleared;
        if (!isCleared) [lines addObject:line];
        else if (!line.isPause) [lines addObject:[YTMULyricsDraftLine lineWithText:line.text time:NAN]];
    }
    if (!hasChanged) return;
    [self rememberStepAtTime:NAN];
    self.lines = lines;
    self.next = [self firstMissingFrom:0];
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
