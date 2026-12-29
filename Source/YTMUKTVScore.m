#import "YTMUKTVScore.h"
#import "Headers/Localization.h"

static NSString *const kOffKey = @"YTMUKTVScoreOff";
static const NSUInteger kPast = 100, kSettled = 50; // Values that are looked at again, and those that don't change anymore
static const NSUInteger kMostAtOnce = 60; // So that the lyrics don't stop
static const NSTimeInterval kSamePart = 5;
static const float kForget = 0.993, kFarAway = 0.25, kQuiet = 0.03; // 6 dB in a second, at most 12 dB, and 30 dB below that is no voice

// Half of the window is on each side of the middle of a value
static int64_t firstFrameOf(NSUInteger value) {
    return (int64_t)value * YTMUKTVEnvelopeStep + YTMUKTVEnvelopeStep / 2 - YTMUKTVPitchWindow / 2;
}

NSData *YTMUKTVNotesOf(const int16_t *samples, const int16_t *without, int64_t frames, BOOL (^isCancelled)(void)) {
    enum { kPart = 200 };
    size_t count = MAX(0, frames) / YTMUKTVEnvelopeStep;
    NSMutableData *candidates = [NSMutableData dataWithLength:count * sizeof(YTMUKTVPitchFrame)];
    YTMUKTVPitchFrame *values = candidates.mutableBytes;
    dispatch_apply((count + kPart - 1) / kPart, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t part) {
        float window[YTMUKTVPitchWindow];
        for (size_t i = part * kPart; i < MIN(count, (part + 1) * kPart) && !isCancelled(); i++) {
            int64_t first = firstFrameOf(i);
            for (int j = 0; j < YTMUKTVPitchWindow; j++) {
                int64_t frame = first + j;
                BOOL isInside = frame >= 0 && frame < frames;
                window[j] = isInside ? (samples[2 * frame] - without[2 * frame] + samples[2 * frame + 1] - without[2 * frame + 1]) / 65536.0f : 0;
            }
            YTMUKTVGetPitch(window, values + i);
        }
    });
    if (isCancelled()) return nil;

    NSMutableData *pitches = [NSMutableData dataWithLength:count * sizeof(float)], *loudness = [NSMutableData dataWithLength:count * sizeof(float)];
    float *levels = loudness.mutableBytes, loudest = 0;
    for (size_t i = 0; i < count; i++) {
        levels[i] = values[i].loudness;
        loudest = MAX(loudest, levels[i]);
    }
    YTMUKTVFindPitches(values, count, loudest, pitches.mutableBytes);
    NSMutableData *notes = [NSMutableData dataWithLength:(count / 6 + 1) * sizeof(YTMUKTVNote)];
    notes.length = YTMUKTVFindNotes(pitches.bytes, levels, count, notes.mutableBytes) * sizeof(YTMUKTVNote);
    return notes;
}

@interface YTMUKTVScore ()
@property (nonatomic, strong) YTMUKTVSong *song;
@property (nonatomic) NSTimeInterval start;
@property (nonatomic) NSInteger key;
@property (nonatomic) NSUInteger count;
@property (nonatomic, strong) NSData *noteData, *phraseData;
@property (nonatomic, strong) NSMutableData *frameData, *pitchData, *loudnessData, *rightData, *resultData;
@property (nonatomic) float loudest, recentLoudest; // Without what isn't a voice
@property (nonatomic) BOOL isFinished;
@property (nonatomic) float previousBest;
@end

@implementation YTMUKTVScore

+ (BOOL)isOn {
    return ![[NSUserDefaults standardUserDefaults] boolForKey:kOffKey];
}

+ (void)setIsOn:(BOOL)isOn {
    [[NSUserDefaults standardUserDefaults] setBool:!isOn forKey:kOffKey];
}

- (instancetype)initWithSong:(YTMUKTVSong *)song {
    NSData *notes = song.notes;
    if (notes.length == 0 || !(self = [super init])) return nil;
    self.song = song;
    self.start = song.start;
    self.noteData = notes = [self notesOfLinesIn:notes];
    if (notes.length == 0) return nil;
    NSMutableData *phrases = [NSMutableData dataWithLength:self.noteCount * sizeof(YTMUKTVPhrase)];
    phrases.length = YTMUKTVFindPhrases(self.notes, self.noteCount, phrases.mutableBytes) * sizeof(YTMUKTVPhrase);
    self.phraseData = phrases;
    NSUInteger values = (NSUInteger)ceil((song.end - song.start) * YTMUKTVEnvelopeRate) + 1;
    self.frameData = [NSMutableData dataWithLength:values * sizeof(YTMUKTVPitchFrame)];
    self.pitchData = [NSMutableData dataWithLength:values * sizeof(float)];
    self.loudnessData = [NSMutableData dataWithLength:values * sizeof(float)];
    self.rightData = [NSMutableData dataWithLength:values];
    self.resultData = [NSMutableData dataWithLength:self.noteCount * sizeof(YTMUKTVNoteResult)];
    [self removeVoice];
    return self;
}

// Without those of the lines before and after the part. It starts a bit before its first line, and ends where the
// next one starts.
- (NSData *)notesOfLinesIn:(NSData *)notes {
    YTMUKTVSong *song = self.song;
    NSUInteger lines = song.lines.count, first = song.linesInPart.location, next = first;
    while (next < lines && [song startOfLine:next] < song.end - 0.3) next++;
    if (next == first) return notes;
    NSUInteger count = notes.length / sizeof(YTMUKTVNote), start = 0, end = count;
    NSUInteger (^startOfLine)(NSUInteger) = ^NSUInteger(NSUInteger line) {
        return YTMUKTVFindLineStart(notes.bytes, count, ([song startOfLine:line] - song.start) * YTMUKTVEnvelopeRate, (song.end - song.start) * YTMUKTVEnvelopeRate);
    };
    if (first > 0) start = startOfLine(first);
    if (next < lines) end = startOfLine(next);
    return end > start ? [notes subdataWithRange:NSMakeRange(start * sizeof(YTMUKTVNote), (end - start) * sizeof(YTMUKTVNote))] : [NSData data];
}

- (id)copyWithZone:(NSZone *)zone {
    YTMUKTVScore *score = [[YTMUKTVScore allocWithZone:zone] init];
    score.song = self.song;
    score.start = self.start;
    score.key = self.key;
    score.count = self.count;
    score.noteData = self.noteData;
    score.phraseData = self.phraseData;
    score.pitchData = [self.pitchData mutableCopy];
    score.rightData = [self.rightData mutableCopy];
    score.resultData = [self.resultData mutableCopy];
    score.isFinished = self.isFinished;
    score.previousBest = self.previousBest;
    return score;
}

- (NSUInteger)noteCount {
    return self.noteData.length / sizeof(YTMUKTVNote);
}

- (const YTMUKTVNote *)notes {
    return self.noteData.bytes;
}

- (const YTMUKTVNoteResult *)results {
    return self.resultData.bytes;
}

- (NSTimeInterval)lastEnd {
    NSTimeInterval end = self.start + self.notes[self.noteCount - 1].end / (double)YTMUKTVEnvelopeRate;
    // The notes may not have been found, but nobody wants to lose a line
    NSRange lines = self.song.linesInPart;
    for (NSUInteger line = NSMaxRange(lines); line-- > lines.location;) {
        if ([self.song.lines[line].text rangeOfCharacterFromSet:[NSCharacterSet letterCharacterSet]].location == NSNotFound) continue;
        if ([self.song startOfLine:line] > end) end = [self.song endOfLine:line];
        break;
    }
    return end;
}

- (const float *)pitches {
    return self.pitchData.bytes;
}

- (const uint8_t *)isRight {
    return self.rightData.bytes;
}

- (NSUInteger)phraseCount {
    return self.phraseData.length / sizeof(YTMUKTVPhrase);
}

- (const YTMUKTVPhrase *)phrases {
    return self.phraseData.bytes;
}

#pragma mark - Voice

- (void)removeVoice {
    self.count = 0;
    self.loudest = self.recentLoudest = 0;
    self.isFinished = NO;
    [self judgeFrom:0];

    self.previousBest = NAN;
    for (NSDictionary *score in self.song.scores) if ([self isOfPart:score]) self.previousBest = [score[@"best"] floatValue];
}

- (BOOL)isOfPart:(NSDictionary *)score {
    return fabs([score[@"start"] doubleValue] - self.song.start) < kSamePart && fabs([score[@"end"] doubleValue] - self.song.end) < kSamePart;
}

- (void)judgeFrom:(NSUInteger)value {
    self.key = self.song.key;
    NSUInteger first = 0;
    while (first < self.noteCount && self.notes[first].end + kSettled < value) first++;
    YTMUKTVJudge(self.notes, self.noteCount, first, self.key, self.pitches, self.loudnessData.bytes, self.count, self.rightData.mutableBytes, self.resultData.mutableBytes);
}

- (void)findPitchesFrom:(NSUInteger)value {
    NSUInteger first = value > kPast ? value - kPast : 0, settled = value > kSettled ? value - kSettled : 0;
    if (self.count <= first) return;
    NSMutableData *pitches = [NSMutableData dataWithLength:(self.count - first) * sizeof(float)];
    YTMUKTVFindPitches((const YTMUKTVPitchFrame *)self.frameData.bytes + first, self.count - first, 0, pitches.mutableBytes);
    memcpy((float *)self.pitchData.mutableBytes + settled, (const float *)pitches.bytes + settled - first, (self.count - settled) * sizeof(float));
}

- (void)readVoice:(NSData *)voice to:(NSUInteger)end {
    const int16_t *samples = voice.bytes;
    int64_t frames = voice.length / sizeof(int16_t);
    YTMUKTVPitchFrame *values = self.frameData.mutableBytes;
    float *loudness = self.loudnessData.mutableBytes, window[YTMUKTVPitchWindow];
    for (NSUInteger i = self.count; i < end; i++) {
        int64_t first = firstFrameOf(i);
        for (int j = 0; j < YTMUKTVPitchWindow; j++) window[j] = first + j >= 0 && first + j < frames ? samples[first + j] / 32768.0f : 0;
        YTMUKTVGetPitch(window, values + i);
        loudness[i] = values[i].loudness;
        BOOL isVoice = NO; // Not something that touched the microphone
        for (int j = 0; j < values[i].count; j++) isVoice |= values[i].costs[j] < 0.3f;
        if (isVoice) self.loudest = MAX(self.loudest, loudness[i]);
        // Somebody who steps back from the phone is still singing, so only what was heard lately counts
        self.recentLoudest = MAX(kForget * self.recentLoudest, kFarAway * self.loudest);
        if (isVoice) self.recentLoudest = MAX(self.recentLoudest, loudness[i]);
        if (loudness[i] < kQuiet * self.recentLoudest) values[i].count = 0;
    }
    self.count = MAX(self.count, end);
}

- (void)addVoice:(NSData *)voice until:(NSTimeInterval)end {
    if (!voice) return;
    int64_t frames = MIN((int64_t)(voice.length / sizeof(int16_t)), llround((end - self.start) * YTMUKTVSampleRate));
    int64_t last = frames - YTMUKTVPitchWindow / 2 - YTMUKTVEnvelopeStep / 2; // Where the last window can be
    NSUInteger available = last < 0 ? 0 : MIN(self.rightData.length, (NSUInteger)(last / YTMUKTVEnvelopeStep) + 1), known = self.count;
    if (self.isFinished || available + 2 < known) {
        // It goes on, or from an earlier line
        self.isFinished = NO;
        self.count = MIN(known, available);
        known = 0;
    } else if (available <= known) {
        return;
    }
    [self readVoice:voice to:MIN(available, self.count + kMostAtOnce)];
    [self findPitchesFrom:known];
    [self judgeFrom:known];
}

- (void)finishVoice:(NSData *)voice until:(NSTimeInterval)end {
    if (!voice) return;
    NSUInteger available = MIN(self.rightData.length, (NSUInteger)MAX(0, (end - self.start) * YTMUKTVEnvelopeRate));
    self.count = MIN(self.count, available);
    [self readVoice:voice to:available];
    self.isFinished = YES;
    NSUInteger count = self.count;
    float *pitches = self.pitchData.mutableBytes, *loudness = self.loudnessData.mutableBytes;
    YTMUKTVFindPitches(self.frameData.bytes, count, 0, pitches);
    // iOS doesn't always know exactly how late the microphone is
    int delay = YTMUKTVFindNoteDelay(self.notes, self.noteCount, self.song.key, pitches, count);
    const YTMUKTVPitchFrame *frames = self.frameData.bytes;
    NSData *found = [NSData dataWithBytes:pitches length:count * sizeof(float)];
    for (NSInteger i = 0; i < (NSInteger)count; i++) {
        BOOL isThere = i + delay >= 0 && i + delay < (NSInteger)count;
        pitches[i] = isThere ? ((const float *)found.bytes)[i + delay] : NAN;
        loudness[i] = isThere ? frames[i + delay].loudness : 0;
    }
    [self judgeFrom:0];
}

#pragma mark - Results

- (YTMUKTVRating)ratingUntil:(double)value {
    NSUInteger notes = 0;
    while (notes < self.noteCount && self.notes[notes].end <= value) notes++;
    return YTMUKTVRate(self.notes, self.results, notes);
}

// Only what was sung, if the user stopped earlier
- (YTMUKTVRating)rating {
    return [self ratingUntil:self.count + 20];
}

- (YTMUKTVGrade)gradeOfPhrase:(NSUInteger)phrase {
    return YTMUKTVGradeOf(self.phrases[phrase], self.notes, self.results);
}

- (NSUInteger)countOfGrade:(YTMUKTVGrade)grade {
    NSUInteger count = 0;
    for (NSUInteger i = 0; i < self.phraseCount; i++) count += [self gradeOfPhrase:i] == grade;
    return count;
}

- (BOOL)isComplete {
    NSUInteger notes = 0;
    while (notes < self.noteCount && self.notes[notes].end <= self.count + 20) notes++;
    return notes >= 0.9 * self.noteCount;
}

- (void)remember {
    float total = self.rating.total;
    if (!self.isComplete || self.previousBest >= total) return;
    NSMutableArray<NSDictionary *> *scores = [NSMutableArray array];
    for (NSDictionary *score in self.song.scores) if (![self isOfPart:score]) [scores addObject:score];
    [scores addObject:@{@"best": @(total), @"start": @(self.song.start), @"end": @(self.song.end)}];
    self.song.scores = scores;
}

// The line that was sung best, and whether another key would fit better
- (NSString *)advice {
    NSMutableArray<NSString *> *sentences = [NSMutableArray array];
    NSRange lines = self.song.linesInPart;
    float bestShare = 0.6;
    NSString *best;
    for (NSUInteger line = lines.location; line < NSMaxRange(lines); line++) {
        double first = ([self.song startOfLine:line] - self.start) * YTMUKTVEnvelopeRate, last = ([self.song endOfLine:line] - self.start) * YTMUKTVEnvelopeRate;
        float length = 0, right = 0;
        NSUInteger notes = 0;
        for (NSUInteger i = 0; i < self.noteCount; i++) {
            float middle = (self.notes[i].start + self.notes[i].end) / 2.0f, duration = self.notes[i].end - self.notes[i].start;
            if (middle < first || middle > last || self.notes[i].end > (NSInteger)self.count) continue;
            notes++;
            length += duration;
            right += duration * YTMUKTVShareOf(self.results[i]);
        }
        if (notes < 4 || right <= bestShare * length) continue;
        bestShare = right / length;
        best = self.song.lines[line].text;
    }
    if (best) [sentences addObject:[NSString stringWithFormat:LOC(@"KTV_BEST_LINE"), best]];

    // How far the highest and lowest quarter of the notes were off
    NSMutableArray<NSNumber *> *sung = [NSMutableArray array];
    for (NSUInteger i = 0; i < self.noteCount; i++) if (!isnan(self.results[i].difference)) [sung addObject:@(i)];
    if (sung.count >= 16) {
        [sung sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
            return [@(self.notes[a.unsignedIntegerValue].pitch) compare:@(self.notes[b.unsignedIntegerValue].pitch)];
        }];
        NSUInteger quarter = sung.count / 4;
        float low = 0, high = 0;
        for (NSUInteger i = 0; i < quarter; i++) {
            low += MAX(-2, MIN(2, self.results[sung[i].unsignedIntegerValue].difference)) / quarter;
            high += MAX(-2, MIN(2, self.results[sung[sung.count - 1 - i].unsignedIntegerValue].difference)) / quarter;
        }
        if (high < -0.3 && high < low - 0.2) [sentences addObject:LOC(@"KTV_LOWER_KEY")];
        else if (low > 0.3 && low > high + 0.2) [sentences addObject:LOC(@"KTV_HIGHER_KEY")];
    }
    return sentences.count > 0 ? [sentences componentsJoinedByString:LOC(@"KTV_BETWEEN_SENTENCES")] : nil;
}

@end
