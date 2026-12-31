#import "YTMUKTVPitch.h"
#import <math.h>
#import <stdlib.h>
#import <string.h>
#import <sys/param.h>

static const float kRate = YTMUKTVSampleRate / 2; // Enough for voices
enum {
    kCompared = 800, kMinPeriod = 15, kMaxPeriod = 316, // Samples at that rate, for 70 to 1450 Hz
    kSamples = kCompared + kMaxPeriod + 1,
    kFilter = 7 // Frames on each side
};
_Static_assert(YTMUKTVPitchWindow == 2 * (kSamples + kFilter), "The window has to fit");

static const float kMaxCost = 0.5; // Of a candidate
static const float kOctaveCost = 0.04; // Two periods look like one, so the higher one is right
static const float kSilenceCost = 0.28, kSwitchCost = 0.2, kJumpCost = 0.07, kMaxJumpCost = 0.6;
static const float kQuiet = 0.03; // Of the loudest
static const float kHighPass = 0.975; // About 90 Hz, twice

#pragma mark - Pitch

static float costOf(float pitch) {
    return kOctaveCost * (84 - pitch) / 12;
}

// Like YIN: how different the sound is from itself a period later, compared with shorter periods
void YTMUKTVGetPitch(const float *window, YTMUKTVPitchFrame *frame) {
    static const float filter[kFilter + 1] = {0.5, 0.3075, 0, -0.077, 0, 0.0235, 0, -0.004};
    float samples[kSamples], energy = 0;
    for (int i = 0; i < kSamples; i++) {
        const float *center = window + kFilter + 2 * i;
        float sum = filter[0] * center[0];
        for (int j = 1; j <= kFilter; j += 2) sum += filter[j] * (center[-j] + center[j]);
        samples[i] = sum;
    }
    // Rooms hum, and that is loud when the voice is far away
    for (int pass = 0; pass < 2; pass++) {
        float last = samples[0], value = 0;
        for (int i = 0; i < kSamples; i++) {
            float sample = samples[i];
            samples[i] = value = kHighPass * (value + sample - last);
            last = sample;
        }
    }
    for (int i = 0; i < kCompared; i++) energy += samples[kMaxPeriod / 2 + i] * samples[kMaxPeriod / 2 + i];
    frame->loudness = sqrtf(energy / kCompared);
    frame->count = 0;
    if (frame->loudness < 0.0001f) return;

    float differences[kMaxPeriod + 2] = {1}, total = 0;
    for (int period = 1; period <= kMaxPeriod + 1; period++) {
        // Eight at once, the compiler isn't allowed to do that by itself
        float sums[8] = {0};
        // Both around the middle, otherwise high notes would seem to be earlier than low ones
        const float *first = samples + MAX(0, kMaxPeriod - period) / 2, *later = first + period;
        for (int i = 0; i < kCompared; i += 8) {
            for (int j = 0; j < 8; j++) {
                float difference = first[i + j] - later[i + j];
                sums[j] += difference * difference;
            }
        }
        float sum = 0;
        for (int j = 0; j < 8; j++) sum += sums[j];
        total += sum;
        differences[period] = total > 0 ? sum * period / total : 1;
    }

    for (int period = kMinPeriod; period <= kMaxPeriod; period++) {
        float before = differences[period - 1], value = differences[period], after = differences[period + 1];
        if (value >= before || value > after || value >= kMaxCost) continue;
        float curve = before - 2 * value + after, offset = curve > 0 ? 0.5f * (before - after) / curve : 0;
        float cost = fmaxf(0, value - 0.25f * (before - after) * offset), pitch = 69 + 12 * log2f(kRate / (period + offset) / 440);
        int index = -1;
        if (frame->count < YTMUKTVPitchCandidates) {
            index = frame->count++;
        } else {
            float worst = cost + costOf(pitch);
            for (int i = 0; i < YTMUKTVPitchCandidates; i++) {
                float other = frame->costs[i] + costOf(frame->pitches[i]);
                if (other <= worst) continue;
                worst = other;
                index = i;
            }
        }
        if (index < 0) continue;
        frame->costs[index] = cost;
        frame->pitches[index] = pitch;
    }
}

void YTMUKTVFindPitches(const YTMUKTVPitchFrame *frames, size_t count, float loudest, float *pitches) {
    enum { kSilence = YTMUKTVPitchCandidates, kStates };
    if (count == 0) return;
    int8_t (*origins)[kStates] = malloc(count * sizeof(*origins));
    if (!origins) {
        for (size_t i = 0; i < count; i++) pitches[i] = NAN;
        return;
    }
    float costs[kStates] = {0};
    int states = 0; // Of the last frame, without silence
    for (size_t i = 0; i < count; i++) {
        const YTMUKTVPitchFrame *frame = frames + i;
        int candidates = frame->loudness >= kQuiet * loudest ? frame->count : 0;
        float next[kStates], best = INFINITY, bestOctave = 0;
        for (int state = 0; state < candidates; state++) {
            float octave = costOf(frame->pitches[state]);
            if (frame->costs[state] < best) {
                best = frame->costs[state];
                bestOctave = octave;
            }
        }
        for (int state = 0; state <= candidates; state++) {
            bool isSilence = state == candidates;
            float lowest = INFINITY;
            int origin = kSilence;
            for (int last = 0; last <= (i > 0 ? states : 0); last++) {
                bool wasSilence = i == 0 || last == states;
                int index = wasSilence ? kSilence : last;
                float change = isSilence != wasSilence ? kSwitchCost : isSilence ? 0 : fminf(kMaxJumpCost, kJumpCost * fabsf(frame->pitches[state] - frames[i - 1].pitches[last]));
                if (costs[index] + change >= lowest) continue;
                lowest = costs[index] + change;
                origin = index;
            }
            int index = isSilence ? kSilence : state;
            next[index] = lowest + (isSilence ? (candidates > 0 ? kSilenceCost + bestOctave : 0) : frame->costs[state] + costOf(frame->pitches[state]));
            origins[i][index] = origin;
        }
        memcpy(costs, next, sizeof(costs));
        states = candidates;
    }
    int state = kSilence;
    for (int i = 0; i < states; i++) if (costs[i] < costs[state]) state = i;
    for (size_t i = count; i-- > 0;) {
        pitches[i] = state == kSilence ? NAN : frames[i].pitches[state];
        state = origins[i][state];
    }
    free(origins);
}

static int compare(const void *first, const void *second) {
    float a = *(const float *)first, b = *(const float *)second;
    return a < b ? -1 : a > b;
}

#pragma mark - Judging

static const float kTolerance = 0.5;
static const float kLateCost = 0.5; // Of a short note, as many wrong values for each one that it is late or early
enum {
    kVibrato = 9, // Values on each side that are longer than one wave
    kBeforeRight = 4, kAfterRight = 2, // Around what is right, the first consonant isn't wrong
    kBreak = 12, kEarly = 30, kLate = 45, // Where a note after a break may start
    kLong = 70
};

float YTMUKTVPitchDifference(float pitch, float note) {
    float difference = pitch - note;
    return difference - 12 * roundf(difference / 12);
}

// Without vibrato, only in the part. NAN if there is no voice.
static float smoothed(const float *differences, int length, int index, int side) {
    float sum = 0;
    int values = 0;
    for (int i = index - side < 0 ? 0 : index - side; i <= index + side && i < length; i++) {
        if (isnan(differences[i])) continue;
        sum += differences[i];
        values++;
    }
    return values > 0 && !isnan(differences[index]) ? sum / values : NAN;
}

// Even waves of a usual speed and size
static bool hasVibrato(const float *differences, const float *smooth, int length) {
    int waves = 0, last = -1;
    float top = 0;
    for (int i = 1; i < length; i++) {
        float value = differences[i] - smooth[i], before = differences[i - 1] - smooth[i - 1];
        if (isnan(value) || isnan(before)) {
            waves = 0;
            last = -1;
            continue;
        }
        if ((value > 0) == (before > 0)) {
            top = fmaxf(top, fabsf(value));
            continue;
        }
        int time = i - last;
        waves = last >= 0 && time >= 5 && time <= 14 && top >= 0.12f && top <= 1.6f ? waves + 1 : 0;
        if (waves >= 5) return true;
        last = i;
        top = fabsf(value);
    }
    return false;
}

// To another note and back
static bool hasTurn(const float *differences, int length, float middle) {
    for (int start = 8; start < length - 8; start++) {
        if (isnan(differences[start]) || fabsf(differences[start] - middle) < 0.4f || !(fabsf(differences[start - 1] - middle) < 0.4f)) continue;
        int end = start;
        float top = 0;
        while (end < length && fabsf(differences[end] - middle) >= 0.4f) top = fmaxf(top, fabsf(differences[end++] - middle));
        if (end < length - 5 && !isnan(differences[end]) && end - start >= 4 && end - start <= 20 && top >= 0.8f && top <= 4) return true;
        start = end;
    }
    return false;
}

// Nobody hits every note of a fast run on time and in the middle. What is right for this one, from its own pitch.
typedef struct {
    float lowest, highest;
    int latest; // Values, and as much earlier
} Tolerance;

static Tolerance toleranceOf(const YTMUKTVNote *notes, size_t noteCount, size_t index) {
    enum { kShort = 20, kUsual = 35, kFast = 25, kLatest = 10, kNoBreak = 5 }; // Values
    static const float kMost = 0.65, kBetween = 1, kTurn = 2.2; // Semitones
    YTMUKTVNote note = notes[index];
    int length = note.end - note.start;
    float part = fmaxf(0, fminf(1, (float)(kUsual - length) / (kUsual - kShort))), usual = kTolerance + part * (kMost - kTolerance);
    Tolerance result = {-usual, usual, length <= kFast ? kLatest : (int)(part * kLatest)};
    if (length > kShort) return result;
    float steps[2] = {0, 0};
    if (index > 0 && note.start - notes[index - 1].end < kNoBreak) steps[0] = notes[index - 1].pitch - note.pitch;
    if (index + 1 < noteCount && notes[index + 1].start - note.end < kNoBreak) steps[1] = notes[index + 1].pitch - note.pitch;
    // Who stays at the same pitch when the original only leaves it for a moment, for example because of a consonant,
    // and who goes through the middle of two notes
    bool isTurn = fabsf(steps[0] - steps[1]) < 0.5f && fabsf(steps[0]) > 0.5f && fabsf(steps[0]) < kTurn;
    for (int i = 0; i < 2; i++) {
        float allowed = isTurn ? fabsf(steps[i]) + kTolerance : fminf(kBetween, fabsf(steps[i]) / 2);
        if (steps[i] > 0) result.highest = fmaxf(result.highest, allowed);
        else result.lowest = fminf(result.lowest, -allowed);
    }
    return result;
}

float YTMUKTVPitchAt(YTMUKTVNote note, int value) {
    return note.pitch + (value < note.start + note.slide ? note.slideFrom / 2 : 0);
}

static void getDifferences(YTMUKTVNote note, float key, const float *pitches, int count, int later, int length, float *differences) {
    for (int first = 0, end; first < length; first = end + 1) {
        float sum = 0;
        for (end = first; end < length; end++) {
            int value = note.start + end + later;
            float middle = YTMUKTVPitchAt(note, note.start + end) - note.pitch;
            differences[end] = value >= 0 && value < count ? middle + YTMUKTVPitchDifference(pitches[value], note.pitch + middle + key) : NAN;
            if (isnan(differences[end])) break;
            // The octave shouldn't change within a note
            if (end > first && fabsf(differences[end] - differences[end - 1]) > 8) differences[end] += differences[end] < differences[end - 1] ? 12 : -12;
            sum += differences[end] - middle;
        }
        if (end == first) continue;
        // The one that fits most of it. Who starts far below the note is closer to the octave above it for a moment.
        float octave = 12 * roundf(sum / (end - first) / 12);
        for (int i = first; i < end && octave != 0; i++) differences[i] -= octave;
    }
}

// Marks the values that are right, and returns how many
static int findRight(YTMUKTVNote note, Tolerance tolerance, const float *differences, const float *smooth, int length, uint8_t *isRight) {
    memset(isRight, 0, length);
    for (int i = 0, run = 0; i < length; i++) {
        bool fits = (differences[i] >= tolerance.lowest && differences[i] <= tolerance.highest) || (smooth[i] >= tolerance.lowest && smooth[i] <= tolerance.highest);
        if (i < note.slide) fits |= differences[i] >= fminf(0, note.slideFrom) - kTolerance && differences[i] <= fmaxf(0, note.slideFrom) + kTolerance;
        run = fits ? run + 1 : 0;
        if (run < 3) continue;
        // All of the three, and what is next to them
        for (int j = i - 2 - kBeforeRight < 0 ? 0 : i - 2 - kBeforeRight; j <= i + kAfterRight && j < length; j++) isRight[j] = 1;
    }
    int right = 0;
    for (int i = 0; i < length; i++) right += isRight[i];
    return right;
}

static void judgeNote(const YTMUKTVNote *notes, size_t noteCount, size_t index, float key, const float *pitches, const float *loudness, int count, uint8_t *isRight, YTMUKTVNoteResult *result) {
    YTMUKTVNote note = notes[index];
    *result = (YTMUKTVNoteResult){.difference = NAN, .unsteadiness = NAN, .delay = NAN};
    int start = note.start, length = (note.end < count ? note.end : count) - start;
    if (length <= 0) return;
    float *differences = malloc(3 * length * sizeof(float)), *smooth = differences + length, *sorted = smooth + length;
    if (!differences) return;

    // The time that fits best, if it is short
    Tolerance tolerance = toleranceOf(notes, noteCount, index);
    int later = 0;
    float most = 0;
    for (int i = 0; i <= 2 * tolerance.latest; i++) {
        int shift = i % 2 ? (i + 1) / 2 : -i / 2;
        getDifferences(note, key, pitches, count, shift, length, differences);
        for (int j = 0; j < length; j++) smooth[j] = smoothed(differences, length, j, kVibrato);
        float right = findRight(note, tolerance, differences, smooth, length, isRight + start) - kLateCost * abs(shift);
        if (right <= most) continue;
        most = right;
        later = shift;
        if (i == 0 && right >= length) break;
    }
    getDifferences(note, key, pitches, count, later, length, differences);
    for (int i = 0; i < length; i++) smooth[i] = smoothed(differences, length, i, kVibrato);
    int right = findRight(note, tolerance, differences, smooth, length, isRight + start);
    // How to get to the note is up to the singer
    int sliding = 0;
    for (int i = 0; i < note.slide && i < length; i++) sliding += !isRight[start + i];
    result->share = fmaxf(0, right - kLateCost * abs(later)) / (note.end - note.start - sliding);

    int voiced = 0;
    for (int i = 0; i < length; i++) {
        if (isnan(differences[i])) continue;
        sorted[voiced++] = differences[i];
        if (start + i + later < count) result->loudness += loudness[start + i + later];
    }
    if (voiced > 0) {
        result->loudness /= voiced;
        qsort(sorted, voiced, sizeof(float), compare);
        result->difference = sorted[voiced / 2];
    }

    if (length >= 30 && voiced >= length * 2 / 3) {
        // The way to the note and away from it doesn't count
        float sum = 0, squares = 0;
        int values = 0;
        for (int i = note.slide > 8 ? note.slide : 8; i < length - 5; i++) {
            if (isnan(smooth[i])) continue;
            sum += smooth[i];
            squares += smooth[i] * smooth[i];
            values++;
        }
        if (values > 0) result->unsteadiness = sqrtf(fmaxf(0, squares / values - sum / values * sum / values));
        result->hasVibrato = hasVibrato(differences, smooth, length);
        if (!result->hasVibrato) result->hasTurn = hasTurn(differences, length, result->difference);
    }

    bool isAfterBreak = index == 0 || start - notes[index - 1].end >= kBreak;
    int first = start; // Where the voice starts
    if (isAfterBreak) {
        int voice = 0;
        for (int i = start - kEarly < 0 ? 0 : start - kEarly; i < start + kLate && i < count; i++) {
            voice = isnan(pitches[i]) ? 0 : voice + 1;
            if (voice < 5) continue;
            first = i - 4;
            // Somebody who already sang before that isn't early
            if (first > start - kEarly) result->delay = first - start;
            break;
        }
    }
    // From below into the note, but not from a lower one
    if (length >= 15 && voiced >= length / 2 && (isAfterBreak || notes[index - 1].pitch >= note.pitch)) {
        int begin = isAfterBreak ? first : start;
        float low = 0;
        for (int i = begin < 0 ? 0 : begin; i < begin + 12 && i < count; i++) {
            float difference = YTMUKTVPitchDifference(pitches[i], note.pitch + key) - result->difference;
            if (!isnan(difference)) low = fminf(low, difference);
        }
        result->hasScoop = low <= -0.6f && low >= -4 && fabsf(result->difference) < 1;
    }
    free(differences);
}

void YTMUKTVJudge(const YTMUKTVNote *notes, size_t noteCount, size_t first, float key, const float *pitches, const float *loudness, size_t count, uint8_t *isRight, YTMUKTVNoteResult *results) {
    if (first >= noteCount) return;
    size_t start = notes[first].start;
    if (start < count) memset(isRight + start, 0, count - start);
    for (size_t i = first; i < noteCount; i++) judgeNote(notes, noteCount, i, key, pitches, loudness, (int)count, isRight, results + i);
}

int YTMUKTVFindNoteDelay(const YTMUKTVNote *notes, size_t noteCount, float key, const float *pitches, size_t count) {
    enum { kMost = 25 }; // Wireless headphones may be much later than iOS says
    int best = 0, bestRight = 0, rightWithout = 0, total = 0;
    for (int delay = -kMost; delay <= kMost; delay++) {
        int right = 0;
        total = 0;
        for (size_t i = 0; i < noteCount; i++) {
            for (int j = notes[i].start; j < notes[i].end; j++, total++) {
                if (j + delay < 0 || j + delay >= (int)count) continue;
                right += fabsf(YTMUKTVPitchDifference(pitches[j + delay], notes[i].pitch + key)) <= kTolerance; // Never with NAN
            }
        }
        if (delay == 0) rightWithout = right;
        if (right > bestRight) {
            bestRight = right;
            best = delay;
        }
    }
    return bestRight > 0.3 * total && bestRight - rightWithout > 0.03 * total ? best : 0;
}

#pragma mark - Rating

static float limited(float value) {
    return fmaxf(0, fminf(1, value));
}

// Passing by isn't singing a note, and the way to it doesn't have to be right
float YTMUKTVShareOf(YTMUKTVNoteResult result) {
    return limited((result.share - 0.25f) / 0.5f);
}

size_t YTMUKTVFindPhrases(const YTMUKTVNote *notes, size_t noteCount, YTMUKTVPhrase *phrases) {
    size_t found = 0;
    for (size_t i = 0; i < noteCount; i++) {
        YTMUKTVPhrase *phrase = found > 0 ? phrases + found - 1 : NULL;
        if (phrase) {
            int length = notes[i - 1].end - notes[phrase->first].start, gap = notes[i].start - notes[i - 1].end;
            bool isShort = length < 100 || i - phrase->first < 4;
            bool ends = gap >= 100 || (gap >= 25 && !isShort) || (gap >= 8 && length >= 250) || length >= 500;
            if (!ends) {
                phrase->last = (int32_t)i;
                continue;
            }
        }
        phrases[found++] = (YTMUKTVPhrase){(int32_t)i, (int32_t)i};
    }
    return found;
}

size_t YTMUKTVFindLineStart(const YTMUKTVNote *notes, size_t noteCount, double value, double count) {
    const double before = 40, after = 40, longest = 60;
    size_t result = 0;
    while (result < noteCount && notes[result].start < value) result++;
    double best = -INFINITY;
    for (size_t i = 0; i <= noteCount; i++) {
        double start = i < noteCount ? notes[i].start : count, distance = start - value;
        if (distance < -before || distance > after) continue;
        double gap = start - (i > 0 ? notes[i - 1].end : 0);
        double score = fmin(longest, gap) - (distance < 0 ? -distance : 0.5 * distance);
        if (score <= best) continue;
        best = score;
        result = i;
    }
    return result;
}

int YTMUKTVMeasuresOfPage(double beat) {
    const double shortest = 550;
    int measures = 1;
    while (measures < 16 && 4 * beat * measures < shortest) measures *= 2;
    return measures;
}

double YTMUKTVFindFirstPage(const YTMUKTVNote *notes, size_t noteCount, double beat, double firstBeat) {
    const double enough = 40; // Values of silence at the start of a page
    int beats = 4 * YTMUKTVMeasuresOfPage(beat);
    double length = beats * beat, best = -INFINITY, result = firstBeat;
    for (int i = 0; i < beats && noteCount > 0; i++) {
        double first = firstBeat + i * beat, sum = 0;
        first -= ceil((first - notes[0].start) / length) * length; // Not after the first note
        size_t note = 0;
        for (double start = first + length; start < notes[noteCount - 1].end; start += length) {
            while (note + 1 < noteCount && notes[note].end <= start) note++;
            // The page before it still shows a note that nearly ended, and one may start a bit too early
            if (notes[note].start >= start) sum += fmin(enough, notes[note].start - (note > 0 ? notes[note - 1].end : 0));
            else sum -= fmin(enough, fmin(start - notes[note].start, notes[note].end - start));
        }
        if (sum <= best) continue;
        best = sum;
        result = first;
    }
    return result;
}

YTMUKTVGrade YTMUKTVGradeOf(YTMUKTVPhrase phrase, const YTMUKTVNote *notes, const YTMUKTVNoteResult *results) {
    float length = 0, right = 0;
    for (int32_t i = phrase.first; i <= phrase.last; i++) {
        float duration = notes[i].end - notes[i].start;
        length += duration;
        right += duration * YTMUKTVShareOf(results[i]);
    }
    float share = length > 0 ? right / length : 0;
    return share >= 0.9f ? YTMUKTVGradePerfect : share >= 0.75f ? YTMUKTVGradeGreat : share >= 0.55f ? YTMUKTVGradeGood : YTMUKTVGradeNone;
}

// From the quiet notes to the loud ones, in decibels. Sorts them.
static float rangeOf(float *levels, size_t count) {
    if (count < 5) return NAN;
    qsort(levels, count, sizeof(float), compare);
    return levels[(count - 1) * 9 / 10] - levels[(count - 1) / 10];
}

float YTMUKTVFindRange(const YTMUKTVNote *notes, size_t noteCount, const float *loudness, size_t count) {
    float *levels = malloc((noteCount + 1) * sizeof(float));
    if (!levels) return NAN;
    size_t found = 0;
    for (size_t i = 0; i < noteCount; i++) {
        float sum = 0;
        int32_t end = notes[i].end < (int32_t)count ? notes[i].end : (int32_t)count, start = notes[i].start;
        for (int32_t j = start; j < end; j++) sum += loudness[j];
        if (sum > 0) levels[found++] = 20 * log10f(sum / (end - start));
    }
    float range = rangeOf(levels, found);
    free(levels);
    return range;
}

YTMUKTVRating YTMUKTVRate(const YTMUKTVNote *notes, const YTMUKTVNoteResult *results, size_t noteCount, float originalRange) {
    static const float kLeastRange = 5, kMostRange = 14; // Decibels
    YTMUKTVRating rating = {.longNotes = NAN};
    float length = 0, right = 0, steady = 0, steadyLength = 0, rhythm = 0, longLength = 0, longRight = 0;
    int starts = 0, sung = 0;
    float *levels = malloc((noteCount + 1) * sizeof(float));
    if (!levels) return rating;
    for (size_t i = 0; i < noteCount; i++) {
        YTMUKTVNoteResult result = results[i];
        float duration = notes[i].end - notes[i].start;
        float share = YTMUKTVShareOf(result);
        length += duration;
        right += duration * share;
        rating.vibratos += result.hasVibrato;
        rating.scoops += result.hasScoop;
        rating.turns += result.hasTurn;
        float steadiness = isnan(result.unsteadiness) ? NAN : limited(1 - (result.unsteadiness - 0.1f) / 0.7f);
        if (!isnan(steadiness)) {
            steady += duration * steadiness;
            steadyLength += duration;
        }
        if (duration >= kLong) {
            longLength += duration;
            longRight += isnan(steadiness) ? 0 : duration * share * steadiness;
        }
        if (!isnan(result.delay)) {
            rhythm += limited(1 - (fabsf(result.delay) - 5) / 30);
            starts++;
        }
        if (!isnan(result.difference) && result.loudness > 0) levels[sung++] = 20 * log10f(result.loudness);
    }
    if (length > 0) rating.pitch = 100 * right / length;
    float sungShare = noteCount > 0 ? (float)sung / noteCount : 0;
    if (steadyLength > 0) rating.steadiness = 100 * steady / steadyLength;
    if (starts > 0) rating.rhythm = 100 * rhythm / starts;
    if (longLength > 0) rating.longNotes = 100 * longRight / longLength;
    float range = rangeOf(levels, sung), enough = isnan(originalRange) ? kMostRange : fmaxf(kLeastRange, fminf(kMostRange, originalRange));
    if (!isnan(range)) rating.dynamics = 100 * limited(range / enough);
    free(levels);

    // Not singing isn't steady
    rating.steadiness *= sungShare;
    rating.rhythm *= sungShare;
    rating.dynamics *= sungShare;
    float longNotes = isnan(rating.longNotes) ? rating.steadiness : rating.longNotes;
    float extra = fminf(3, 30.0f * (rating.vibratos + 0.6f * rating.scoops + 0.8f * rating.turns) / fmaxf(1, noteCount)) * rating.pitch / 100;
    rating.total = fminf(100, 0.72f * rating.pitch + 0.08f * rating.steadiness + 0.08f * rating.rhythm + 0.06f * rating.dynamics + 0.06f * longNotes + extra);
    return rating;
}
