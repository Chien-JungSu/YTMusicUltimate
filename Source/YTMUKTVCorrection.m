#import "YTMUKTVCorrection.h"
#import "YTMUKTVModel.h"
#import <math.h>
#import <stdlib.h>
#import <string.h>
#import <sys/param.h>

enum {
    kStep = YTMUKTVEnvelopeStep,
    kCompared = 768, kMaxPeriod = 512, // Samples at half the rate
    kFilter = 7, // Samples on each side
    kLegato = 3, // Values between two notes without a break
    kPause = 8 // Before the first note of a line
};

// What is sung without a break
typedef struct {
    int count; // Values
    float *pitches;
    bool *isGap; // Nothing clear, the pitch is only in between
    float *centers; // Of the vibrato, NAN if there is none
    int *swings; // How many there were until here, count + 1
} Stretch;

static int compare(const void *a, const void *b) {
    float x = *(const float *)a, y = *(const float *)b;
    return (x > y) - (x < y);
}

// Of what isn't NAN. Space for count.
static float medianOf(const float *values, int count, float *space) {
    int found = 0;
    for (int i = 0; i < count; i++) if (!isnan(values[i])) space[found++] = values[i];
    if (found == 0) return NAN;
    qsort(space, found, sizeof(float), compare);
    return (space[(found - 1) / 2] + space[found / 2]) / 2;
}

#pragma mark - Pitch

static const float kClear = 0.55;

static float productOf(const float *a, const float *b) {
    // Eight at once, the compiler isn't allowed to do that by itself
    float sums[8] = {0}, sum = 0;
    for (int i = 0; i < kCompared; i += 8) for (int j = 0; j < 8; j++) sums[j] += a[i + j] * b[i + j];
    for (int j = 0; j < 8; j++) sum += sums[j];
    return sum;
}

// The pitch at one value close to that of the note, so other octaves don't matter. NAN if it isn't clear, which is up to 1.
static float pitchNear(float note, float range, float clear, const float *samples, size_t count, size_t value) {
    static const float kRate = YTMUKTVSampleRate / 2;
    int shortest = kRate / (440 * exp2f((note + range - 69) / 12)) - 1, longest = ceilf(kRate / (440 * exp2f((note - range - 69) / 12))) + 2;
    if (shortest < 1 || longest >= kMaxPeriod) return NAN;
    long start = (long)((value + 0.5) * kStep / 2) - (kCompared + longest) / 2;
    if (start < 0 || start + kCompared + longest + 1 > (long)count) return NAN;
    const float *first = samples + start;
    float likeness[kMaxPeriod], energy = productOf(first, first), later = productOf(first + shortest, first + shortest);
    int best = 0;
    for (int period = shortest; period <= longest; period++) {
        likeness[period] = productOf(first, first + period) / sqrtf(energy * fmaxf(0, later) + 1e-12f);
        later += first[period + kCompared] * first[period + kCompared] - first[period] * first[period];
        if (period > shortest && period < longest && (best == 0 || likeness[period] > likeness[best])) best = period;
    }
    float before = likeness[best - 1], value2 = likeness[best], after = likeness[best + 1], curve = before - 2 * value2 + after;
    if (value2 < clear || value2 < before || value2 < after) return NAN;
    float offset = curve < 0 ? 0.5f * (before - after) / curve : 0;
    return 69 + 12 * log2f(kRate / (best + offset) / 440);
}

// Fills the gaps, and makes it smoother. Returns if there is anything.
static bool smooth(Stretch *stretch, float *space) {
    int count = stretch->count, found = 0, last = -1;
    for (int i = 0; i < count; i++) {
        stretch->isGap[i] = isnan(stretch->pitches[i]);
        if (stretch->isGap[i]) continue;
        for (int j = last + 1; j < i; j++) stretch->pitches[j] = last < 0 ? stretch->pitches[i] : stretch->pitches[last] + (stretch->pitches[i] - stretch->pitches[last]) * (j - last) / (i - last);
        last = i;
        found++;
    }
    if (found <= 10) return false;
    for (int i = last + 1; i < count; i++) stretch->pitches[i] = stretch->pitches[last];
    memcpy(space, stretch->pitches, count * sizeof(float));
    static const float kWeights[3] = {0.4, 0.2, 0.1};
    for (int i = 0; i < count; i++) {
        float sum = kWeights[0] * space[i];
        for (int j = 1; j < 3; j++) sum += kWeights[j] * (space[MAX(0, i - j)] + space[MIN(count - 1, i + j)]);
        stretch->pitches[i] = sum;
    }
    return true;
}

#pragma mark - Vibrato

typedef struct {
    int value;
    float pitch;
} Turn;

// Where it goes up and down regularly, and what is in the middle of that. Space for twice the count.
static void findVibrato(Stretch *stretch, float *space) {
    static const float kDepth = 0.5, kMaxDepth = 3.2;
    static const int kShortest = 4, kLongest = 20; // From one turn to the next, 12 to 2.5 Hz
    int count = stretch->count, turns = 0, high = 0, low = 0, direction = 0;
    const float *pitches = stretch->pitches;
    Turn *turn = (Turn *)space;
    for (int i = 0; i < count; i++) stretch->centers[i] = NAN;
    memset(stretch->swings, 0, (count + 1) * sizeof(int));
    for (int i = 1; i < count; i++) {
        if (direction >= 0 && pitches[i] > pitches[high]) high = i;
        if (direction <= 0 && pitches[i] < pitches[low]) low = i;
        if (direction >= 0 && pitches[i] < pitches[high] - kDepth) {
            turn[turns++] = (Turn){high, pitches[high]};
            direction = -1;
            low = i;
        } else if (direction <= 0 && pitches[i] > pitches[low] + kDepth) {
            turn[turns++] = (Turn){low, pitches[low]};
            direction = 1;
            high = i;
        }
    }
    for (int first = 0, end; first + 1 < turns; first = end + 1) {
        for (end = first; end + 1 < turns; end++) {
            Turn from = turn[end], to = turn[end + 1];
            int length = to.value - from.value, gaps = 0;
            for (int i = from.value; i < to.value; i++) gaps += stretch->isGap[i];
            if (length < kShortest || length > kLongest || fabsf(to.pitch - from.pitch) > kMaxDepth || 2 * gaps >= length) break;
        }
        int swings = end - first;
        if (swings > 0) end--; // The next ones can start with the turn that ended these
        if (swings < 3) continue;
        float lastTime = 0, lastCenter = 0;
        int filled = MAX(0, turn[first].value - 4), last = MIN(count, turn[first + swings].value + 5);
        for (int i = 0; i < swings; i++) {
            float time = (turn[first + i].value + turn[first + i + 1].value) / 2.0f, center = 0;
            int near = 0;
            for (int j = MAX(0, i - 1); j <= MIN(swings - 1, i + 1); j++, near++) center += (turn[first + j].pitch + turn[first + j + 1].pitch) / 2;
            center /= near;
            for (; filled < last && filled <= time; filled++) stretch->centers[filled] = i == 0 ? center : lastCenter + (center - lastCenter) * (filled - lastTime) / (time - lastTime);
            lastTime = time;
            lastCenter = center;
            stretch->swings[(int)time + 1]++;
        }
        for (; filled < last; filled++) stretch->centers[filled] = lastCenter;
    }
    for (int i = 0; i < count; i++) stretch->swings[i + 1] += stretch->swings[i];
}

// If the pitch really stays where the note is for a while
static bool isHeld(const float *pitches, const bool *isGap, int count, float pitch) {
    static const float kNear = 0.4, kRange = 0.3;
    static const int kLeast = 12;
    for (int i = 0, start = 0; i < count; i++) {
        if (isGap[i] || fabsf(pitches[i] - pitch) > kNear) {
            start = i + 1;
            continue;
        }
        for (;; start++) {
            float low = pitches[i], high = low;
            for (int j = start; j < i; j++) {
                low = fminf(low, pitches[j]);
                high = fmaxf(high, pitches[j]);
            }
            if (high - low <= kRange) break;
        }
        if (i - start + 1 >= kLeast) return true;
    }
    return false;
}

static float rounded(float pitch, float tuning) {
    return roundf(pitch - tuning) + tuning;
}

// If it is another one, but too long to be a part of the vibrato
static bool isOther(YTMUKTVNote note, float pitch) {
    static const int kLong = 26; // Values
    return note.end - note.start > kLong && fabsf(note.pitch - pitch) > 0.5f;
}

// Joins the parts of a vibrato that became notes. Notes start at the values of the stretch. Returns how many are left.
static int joinVibrato(const Stretch *stretch, YTMUKTVNote *notes, int count, float tuning, float *space) {
    static const float kNear = 0.7;
    float *centers = malloc(count * sizeof(float));
    if (!centers) return count;
    for (int i = 0; i < count; i++) {
        int start = notes[i].start, length = notes[i].end - start, vibrato = 0;
        for (int j = 0; j < length; j++) vibrato += !isnan(stretch->centers[start + j]);
        centers[i] = length > 0 && 2 * vibrato >= length ? medianOf(stretch->centers + start, length, space) : NAN;
        float difference = fabsf(notes[i].pitch - centers[i]);
        if (difference > 2.4f || (difference >= 0.6f && isHeld(stretch->pitches + start, stretch->isGap + start, length, notes[i].pitch))) centers[i] = NAN;
    }
    int result = 0;
    for (int first = 0, last; first < count; first = last + 1) {
        last = first;
        if (isnan(centers[first])) {
            notes[result++] = notes[first];
            continue;
        }
        float low = centers[first], high = low;
        while (last + 1 < count && !isnan(centers[last + 1])) {
            low = fminf(low, centers[last + 1]);
            high = fmaxf(high, centers[last + 1]);
            if (high - low > kNear) break;
            last++;
        }
        int start = notes[first].start, length = notes[last].end - start, skipped = length / 5;
        float pitch = rounded(medianOf(stretch->centers + start + skipped, length - skipped, space), tuning);
        for (int i = first, end; i <= last; i = end + 1) {
            end = i;
            if (isOther(notes[i], pitch)) {
                notes[result++] = notes[i];
                continue;
            }
            bool isUpAndDown = false;
            while (end + 1 <= last && fabsf(notes[end + 1].pitch - notes[end].pitch) > 0.5f && !isOther(notes[end + 1], pitch)) {
                end++;
                if (end - i >= 2 && (notes[end].pitch > notes[end - 1].pitch) != (notes[end - 1].pitch > notes[end - 2].pitch)) isUpAndDown = true;
            }
            int swings = stretch->swings[notes[end].end] - stretch->swings[notes[i].start];
            // A single step can be a real one
            if (end > i && swings >= (isUpAndDown ? 2 : 5)) {
                notes[result++] = (YTMUKTVNote){notes[i].start, notes[end].end, pitch};
            } else {
                for (int j = i; j <= end; j++) notes[result++] = notes[j];
            }
        }
    }
    free(centers);
    return result;
}

#pragma mark - Passing notes

// How many values in a row are close to the note at most
static int longestNear(const float *pitches, const bool *isGap, int count, int direction, float pitch) {
    int longest = 0;
    for (int i = 0, near = 0; i < count; i++) {
        near = !isGap[i * direction] && fabsf(pitches[i * direction] - pitch) < 0.45f ? near + 1 : 0;
        longest = MAX(longest, near);
    }
    return longest;
}

static float levelOf(const float *samples, int first, YTMUKTVNote note) {
    float sum = 0;
    int start = (first + note.start) * kStep, end = (first + note.end) * kStep;
    for (int i = start; i < end; i++) sum += samples[i] * samples[i];
    return end > start ? sqrtf(sum / (end - start)) : 0;
}

// The network also makes notes of the way from one to another, of a voice that breaks for a moment between two
// vowels, and of what is left of the noise after a word. Nobody can sing them. Returns how many are left.
static int removePassing(const float *samples, int first, const Stretch *stretch, YTMUKTVNote *notes, int count) {
    static const int kLongest = 17, kLongestStep = 10, kLeastHeld = 6; // Values
    static const float kQuiet = 0.3, kNear = 2.5, kFar = 5; // Of the notes around it, semitones
    int result = 0;
    for (int i = 0; i < count; i++) {
        YTMUKTVNote note = notes[i], *last = result > 0 ? notes + result - 1 : NULL, *next = i + 1 < count ? notes + i + 1 : NULL;
        int length = note.end - note.start, clear = 0;
        for (int j = note.start; j < note.end; j++) clear += !stretch->isGap[j];
        float before = last ? note.pitch - last->pitch : 0, after = next ? note.pitch - next->pitch : 0;
        if (length > kLongest || length <= 0 || (!last && !next)) {
            notes[result++] = note;
            continue;
        }
        if (clear < 0.3f * length) {
            float level = levelOf(samples, first, note), around = fmaxf(last ? levelOf(samples, first, *last) : 0, next ? levelOf(samples, first, *next) : 0);
            if (level >= kQuiet * around) notes[result++] = note;
            continue;
        }
        // Up and down, or a quick step in one direction. The first one after a break is a short syllable.
        // Between two with the same pitch it may be a consonant that isn't clear, and stays a note.
        bool isStep = !next || before * after < 0, isTurn = last && next && fabsf(last->pitch - next->pitch) < 0.5f && fabsf(before) < kNear;
        bool isPassing = last && fabsf(before) > 0.5f && (!next || fabsf(after) > 0.5f) && length <= (isStep ? kLongestStep : kLongest) && clear >= (isTurn ? 0.3f : 0.85f) * length;
        if (isPassing) isPassing = longestNear(stretch->pitches + note.start, stretch->isGap + note.start, length, 1, note.pitch) < fminf(kLeastHeld, 0.6f * length);
        if (!isPassing) {
            notes[result++] = note;
            continue;
        }
        if (isTurn) {
            note.pitch = last->pitch;
            notes[result++] = note;
        } else if (next && fabsf(after) < kFar) {
            next->slide = next->start - note.start;
            next->slideFrom = after;
            next->start = note.start;
        } else if (next) {
            notes[result++] = note;
        }
    }
    return result;
}

#pragma mark - Slides

enum { kWindow = 1024, kBands = 23, kMostSlide = 25, kMostFall = 12 }; // Samples, and values

// How loud each band is at one value compared with the others, which is different for each vowel and consonant
static void getSound(const float *samples, size_t count, long value, const float *window, const float *edges, float *memory, float *bands) {
    float *real = memory, *imaginary = memory + kWindow, sum = 0;
    long start = value * kStep + kStep / 2 - kWindow / 2;
    for (int i = 0; i < kWindow; i++) real[i] = start + i >= 0 && start + i < (long)count ? window[i] * samples[start + i] : 0;
    memset(imaginary, 0, kWindow * sizeof(float));
    YTMUKTVModelTransform(real, imaginary, kWindow);
    for (int band = 0; band < kBands; band++) {
        float low = edges[band], center = edges[band + 1], high = edges[band + 2], energy = 0;
        for (int bin = ceilf(low); bin < high && bin <= kWindow / 2; bin++) energy += fminf((bin - low) / (center - low), (high - bin) / (high - center)) * (real[bin] * real[bin] + imaginary[bin] * imaginary[bin]);
        bands[band] = 10 * log10f(energy + 1e-7f);
        sum += bands[band];
    }
    for (int band = 0; band < kBands; band++) bands[band] -= sum / kBands;
}

// Joins short notes with the one after it if the sound stays the same, so if it is the same syllable. Most of them
// start lower. First is the value where the stretch starts. Returns how many are left.
static int joinSlides(const float *samples, size_t values, int first, YTMUKTVNote *notes, int count) {
    static const float kMostChange = 6, kMostChangeAtStart = 6.5, kLeastStep = 0.5, kMostStep = 3.5; // Decibels, semitones
    enum { kBefore = 6, kAfter = 4, kDistance = 3, kLooks = kBefore + kAfter + kDistance }; // Values
    float *memory = malloc((3 * kWindow + kLooks * kBands) * sizeof(float)), edges[kBands + 2];
    if (!memory) return count;
    float *window = memory + 2 * kWindow, (*sounds)[kBands] = (float (*)[kBands])(window + kWindow);
    for (int i = 0; i < kWindow; i++) window[i] = 0.5f - 0.5f * cosf(2 * (float)M_PI * i / (kWindow - 1));
    float lowest = log10f(1 + 200 / 700.0f), highest = log10f(1 + 9000 / 700.0f);
    for (int i = 0; i < kBands + 2; i++) edges[i] = 700 * (powf(10, lowest + (highest - lowest) * i / (kBands + 1)) - 1) * kWindow / YTMUKTVSampleRate;
    int result = 0;
    for (int i = 0; i < count; i++) {
        YTMUKTVNote note = notes[i], *last = notes + result - 1;
        float step = i > 0 ? note.pitch - last->pitch : 0;
        int before = i > 0 ? last->end - last->start : 0;
        bool isSlide = fabsf(step) > kLeastStep && fabsf(step) < kMostStep && before <= (step > 0 ? kMostSlide : kMostFall) && note.end - note.start >= before && note.start - last->end < kLegato;
        if (isSlide) {
            int start = MAX(last->start, note.start - kBefore), end = MIN(note.end, note.start + kAfter + kDistance);
            float most = i == 1 && before <= kMostFall ? kMostChangeAtStart : kMostChange; // The voice still sets in
            for (int j = start; j < end; j++) getSound(samples, values * kStep, first + j, window, edges, memory, sounds[j - start]);
            for (int j = 0; j + kDistance < end - start && isSlide; j++) {
                float sum = 0;
                for (int band = 0; band < kBands; band++) sum += (sounds[j + kDistance][band] - sounds[j][band]) * (sounds[j + kDistance][band] - sounds[j][band]);
                isSlide = sqrtf(sum / kBands) < most;
            }
        }
        if (isSlide) *last = (YTMUKTVNote){last->start, note.end, note.pitch, note.start + note.slide - last->start, fabsf(note.slideFrom) > fabsf(step) ? note.slideFrom : -step};
        else notes[result++] = note;
    }
    free(memory);
    return result;
}

#pragma mark - Steps

// How many values from the start (or from the end, if the direction is -1) stay at another pitch before the one of
// the note, 0 if it is there at once
static int lengthOfStep(const float *pitches, const bool *isGap, int count, int direction, float note, float *pitch, float *space) {
    static const float kRange = 0.6, kSmallest = 1.3, kLargest = 5;
    static const int kFlat = 9, kShortest = 12;
    int end = 0, longest = 0;
    // The first values can still be on the way
    for (int offset = 0; offset < 5 && offset < count; offset++) {
        float low = INFINITY, high = -INFINITY;
        int length = 0, found = 0;
        for (int i = 0; offset + i < count; i++) {
            int index = (offset + i) * direction;
            if (isGap[index]) {
                if (i < 4 && low > high) continue;
                break;
            }
            low = fminf(low, pitches[index]);
            high = fmaxf(high, pitches[index]);
            if (high - low > kRange) break;
            space[found++] = pitches[index];
            length = i + 1;
        }
        if (length <= longest) continue;
        longest = length;
        end = offset + length;
        qsort(space, found, sizeof(float), compare);
        *pitch = (space[(found - 1) / 2] + space[found / 2]) / 2;
    }
    if (longest < kFlat || fabsf(*pitch - note) < kSmallest || fabsf(*pitch - note) > kLargest) return 0;
    if (longestNear(pitches + end * direction, isGap + end * direction, count - end, direction, note) < kFlat) return 0;
    while (end < count && fabsf(pitches[end * direction] - note) > fabsf(pitches[end * direction] - *pitch)) end++;
    return end >= kShortest && count - end >= kShortest ? end : 0;
}

// How much of the time would be right for the original singer, with the average of a vibrato like in YTMUKTVJudge
static float shareNear(const float *pitches, const bool *isGap, int count, float note) {
    static const int kVibrato = 9, kFirst = 3;
    int right = 0, clear = 0;
    for (int i = kFirst; i < count; i++) {
        if (isGap[i]) continue;
        float sum = 0;
        int first = MAX(0, i - kVibrato), end = MIN(count, i + kVibrato + 1);
        for (int j = first; j < end; j++) sum += pitches[j];
        right += fabsf(sum / (end - first) - note) <= 0.5f;
        clear++;
    }
    return clear > 0 ? (float)right / clear : 0;
}

// Where nobody sings the note as it is, but another one next to it
static float closest(const float *pitches, const bool *isGap, int count, float note) {
    int clear = 0;
    for (int i = 0; i < count; i++) clear += !isGap[i];
    if (count < 25 || clear < 0.6f * count || longestNear(pitches, isGap, count, 1, note) >= 9) return note;
    float lower = shareNear(pitches, isGap, count, note - 1), same = shareNear(pitches, isGap, count, note), higher = shareNear(pitches, isGap, count, note + 1);
    if (fmaxf(lower, higher) <= same + 0.5f) return note;
    return lower >= higher ? note - 1 : note + 1;
}

#pragma mark - Starts

typedef struct {
    const float *samples, *slow; // At half the rate
    size_t values;
    float tuning;
} Voice;

static float levelAt(const Voice *voice, int start, int end) {
    return levelOf(voice->samples, 0, (YTMUKTVNote){start, end});
}

// A whispered syllable goes on until the note, but there always is a moment of silence after a breath
static bool isWhispered(const Voice *voice, int start, int end, float level) {
    static const float kQuiet = 0.15;
    enum { kLook = 3 };
    for (int i = start; i + kLook <= end; i++) if (levelAt(voice, i, i + kLook) < kQuiet * level) return false;
    return true;
}

// A loud syllable with a break after it, if the network didn't find it. Earliest is where it can start.
static bool findSyllable(const Voice *voice, YTMUKTVNote note, int earliest, YTMUKTVNote *syllable) {
    enum { kMost = 45, kShortest = 8 };
    static const float kQuiet = 0.5, kClearest = 0.8, kLower = 3.5, kRange = 9.5, kFast = 0.8, kHeld = 1.5;
    float pitches[kMost], space[kMost], last = NAN, low = 0, high = 0, level = levelAt(voice, note.start, MIN(note.start + 15, (int)voice->values)); // Also after a short note
    int first = MAX(earliest, note.start - kMost), found = 0;
    for (int i = first; i <= note.start; i++) {
        float pitch = i == note.start || levelAt(voice, i, i + 1) < kQuiet * level ? NAN : pitchNear(note.pitch - kLower, kRange, kClearest, voice->slow, voice->values * kStep / 2, i);
        if (found > 0 && !(fabsf(pitch - last) < kFast)) {
            if (found >= kShortest && high - low < kHeld) {
                *syllable = (YTMUKTVNote){i - found, i, rounded(medianOf(pitches, found, space), voice->tuning)};
                return true;
            }
            found = 0;
        }
        if (isnan(pitch)) continue;
        low = found > 0 ? fminf(low, pitch) : pitch;
        high = found > 0 ? fmaxf(high, pitch) : pitch;
        pitches[found++] = last = pitch;
    }
    return false;
}

// How many values the voice stays at a pitch from the start on
static int lengthOfHold(const Voice *voice, int start, int end, float pitch) {
    static const float kNear = 0.7, kRange = 2, kClearest = 0.8;
    enum { kGap = 2 };
    int length = 0;
    for (int i = start, missing = 0; i < end && missing <= kGap; i++) {
        missing = fabsf(pitchNear(pitch, kRange, kClearest, voice->slow, voice->values * kStep / 2, i) - pitch) < kNear ? 0 : missing + 1;
        if (missing == 0) length = i + 1 - start;
    }
    return length;
}

// The voice often starts lower and a bit before the first note of a line, and the network leaves that out. Adds it to
// the slide of the note, or returns true for a syllable of its own. The network may have a doubtful note there, which
// is a syllable whose pitch it can't tell, or a breath. Earliest is where the note before it ends. Pitches are those of
// the note.
static bool addStart(const Voice *voice, YTMUKTVNote *note, int earliest, const float *pitches, const bool *isGap, const YTMUKTVNote *doubtful, YTMUKTVNote *syllable) {
    enum { kMost = 30, kGap = 2, kFirst = 3, kHeld = 6, kLeastHeld = 10 };
    static const float kQuiet = 0.15, kLower = 1.5, kRange = 5.9, kFast = 1.5, kNear = 0.6, kSmallest = 0.7, kLowest = -7, kHighest = 1.5, kWhispered = -5, kMostSlidden = 3.5;
    int length = note->end - note->start, before = 0, inside = note->slide;
    float path[kMost], level = levelAt(voice, note->start, note->start + MIN(15, length)), last = NAN;
    for (int i = 0; i < length && i < 6 && isnan(last); i++) if (!isGap[i]) last = pitches[i];
    for (int i = 1, missing = 0; i <= kMost && note->start - i > earliest + 1; i++) {
        int value = note->start - i;
        float pitch = levelAt(voice, value, value + 1) < kQuiet * level ? NAN : pitchNear(note->pitch - kLower, kRange, kClear, voice->slow, voice->values * kStep / 2, value);
        if (!isnan(last) && fabsf(pitch - last) > (missing > 0 ? kRange : kFast)) pitch = NAN;
        path[i - 1] = pitch;
        missing = isnan(pitch) ? missing + 1 : 0;
        if (missing > kGap) break;
        if (missing > 0) continue;
        last = pitch;
        before = i;
    }
    if (before < kFirst || note->start - before <= earliest + kPause / 2) before = 0; // The end of the note before it
    // Where it gets to the note
    for (int i = 0, near = 0; i < length / 2 && i < kMostSlide && note->slide == 0; i++) {
        near = !isGap[i] && fabsf(pitches[i] - note->pitch) < kNear ? near + 1 : 0;
        if (near < kFirst) continue;
        inside = i + 1 - kFirst;
        break;
    }
    if (length < kFirst) return false;
    float space[kMost], first[kFirst];
    for (int i = 0; i < kFirst; i++) first[i] = i < before ? path[before - 1 - i] : isGap[i - before] ? NAN : pitches[i - before];
    float from = medianOf(first, kFirst, space) - note->pitch;
    if (doubtful && doubtful->end > note->start - kLegato && isWhispered(voice, doubtful->start, note->start, level)) {
        // It has no pitch, only the way from there to the note
        note->slideFrom = from < -1 ? fminf(from, kWhispered) : 0;
        note->slide = note->start - doubtful->start + inside;
        note->start = doubtful->start;
        return false;
    }
    if (before == 0 && inside < 5) return findSyllable(voice, *note, earliest + kPause, syllable);
    if (before > 0 && (isnan(from) || from < kLowest || from > kHighest)) return false; // Not the same voice
    if (before > kFirst && from < -1 && doubtful && doubtful->start < note->start - before && doubtful->end > note->start - before) {
        float low = INFINITY, high = -INFINITY;
        for (int i = 0; i < kHeld && i < before; i++) {
            low = fminf(low, path[before - 1 - i]);
            high = fmaxf(high, path[before - 1 - i]);
        }
        if (high - low < kSmallest && before >= kHeld) {
            *syllable = (YTMUKTVNote){doubtful->start, note->start, rounded(medianOf(path, (before + 1) / 2, space), voice->tuning)}; // It starts creaky
            return true;
        }
        before = note->start - doubtful->start; // All of it is on the way
    }
    if (isnan(from) || (before == 0 && fabsf(from) < 1)) return false;
    note->start -= before;
    if (fabsf(from) > kMostSlidden || (before >= kLeastHeld && fabsf(from) > 1)) {
        int held = lengthOfHold(voice, note->start, note->end, note->pitch + from);
        if (held >= kLeastHeld && note->end - note->start - held >= kLeastHeld) {
            // A syllable that the network didn't find. Nobody stays there on the way to a note.
            *syllable = (YTMUKTVNote){note->start, note->start + held, rounded(note->pitch + from, voice->tuning)};
            note->start += held;
            note->slide = 0;
            note->slideFrom = 0;
            return true;
        }
    }
    if (fabsf(from) < kSmallest) {
        if (note->slide > 0) note->slide += before;
        return false;
    }
    if (note->slide == 0 || fabsf(from) > fabsf(note->slideFrom)) note->slideFrom = from;
    note->slide = before + inside;
    return false;
}

#pragma mark - Breaths

// How much of the sound of one value is as low as the lowest overtones of a note
static float lowShareAt(const Voice *voice, float pitch, int value, float *memory) {
    static const float kLowest = 100, kHighest = 900; // Hz
    float highest = fmaxf(kHighest, 1.5f * 440 * exp2f((pitch - 69) / 12));
    float *real = memory, *imaginary = memory + kWindow, low = 0, sum = 1e-9f;
    long start = (long)value * kStep + kStep / 2 - kWindow / 2;
    for (int i = 0; i < kWindow; i++) real[i] = start + i >= 0 && start + i < (long)(voice->values * kStep) ? (0.5f - 0.5f * cosf(2 * (float)M_PI * i / (kWindow - 1))) * voice->samples[start + i] : 0;
    memset(imaginary, 0, kWindow * sizeof(float));
    YTMUKTVModelTransform(real, imaginary, kWindow);
    for (int bin = ceilf(kLowest * kWindow / YTMUKTVSampleRate); bin <= kWindow / 2; bin++) {
        float energy = real[bin] * real[bin] + imaginary[bin] * imaginary[bin];
        sum += energy;
        if (bin * YTMUKTVSampleRate < highest * kWindow) low += energy;
    }
    return low / sum;
}

// A loud breath before a line is also a note for the network. It has no pitch, nearly everything in it is high, and
// there is a moment of silence on both sides. Returns where that ends, or the start of the note if there is no breath.
static int endOfBreath(const Voice *voice, YTMUKTVNote note, float *memory) {
    enum { kLongest = 60, kShortest = 8, kHeld = 8, kAround = 12, kMostVoiced = 3 };
    static const float kClearest = 0.7, kSteady = 0.5, kQuiet = 0.2, kLoud = 0.5, kMostLow = 0.1, kVoiced = 0.3;
    int last = MIN(MIN(note.end + kAround, note.start + kLongest), (int)voice->values), end = note.start, loudest = end, loud = 0;
    float level = 0, sum = 0;
    for (float now = 1; end < last && (now = levelAt(voice, end, end + 1)) >= kQuiet * level; end++) {
        if (now <= level) continue;
        level = now;
        loudest = end;
    }
    end = MIN(end, note.end);
    if (end - note.start < kShortest) return note.start;
    bool isSilentBefore = false;
    for (int i = loudest - 1, voiced = 0; i >= 0 && i >= note.start - kAround && !isSilentBefore; i--) {
        isSilentBefore = levelAt(voice, i, i + 1) < kQuiet * level;
        voiced += !isSilentBefore && lowShareAt(voice, note.pitch, i, memory) > kVoiced;
        if (voiced > kMostVoiced) return note.start;
    }
    if (!isSilentBefore) return note.start;
    for (int i = note.start; i < end; i++) {
        if (levelAt(voice, i, i + 1) < kLoud * level) continue;
        sum += lowShareAt(voice, note.pitch, i, memory);
        loud++;
    }
    if (sum >= kMostLow * loud) return note.start;
    // A note that is high and sung loudly doesn't have much there either
    float former = NAN;
    for (int i = note.start, held = 0; i < end; i++) {
        float pitch = pitchNear(note.pitch, 3, kClearest, voice->slow, voice->values * kStep / 2, i);
        held = isnan(pitch) ? 0 : fabsf(pitch - former) < kSteady ? held + 1 : 1;
        former = pitch;
        if (held >= MIN(kHeld, (end - note.start + 2) / 3)) return note.start;
    }
    return end;
}

// Returns how many notes are left
static size_t removeBreaths(const Voice *voice, YTMUKTVNote *notes, size_t count) {
    enum { kShortest = 12 };
    float *memory = malloc(2 * kWindow * sizeof(float));
    size_t result = 0;
    for (size_t i = 0; i < count; i++) {
        YTMUKTVNote note = notes[i];
        int end = memory ? endOfBreath(voice, note, memory) : note.start;
        if (end > note.start && note.end - end < kShortest) continue;
        note.start = end;
        notes[result++] = note;
    }
    free(memory);
    return result;
}

#pragma mark - Ends

// A tiny note at the end of a line with about the same pitch is the end of the one before it
static size_t joinEnds(YTMUKTVNote *notes, size_t count) {
    static const float kSame = 1.5;
    enum { kLongest = 11 };
    size_t result = 0;
    for (size_t i = 0; i < count; i++) {
        YTMUKTVNote note = notes[i], *last = result > 0 ? notes + result - 1 : NULL;
        bool isLast = i + 1 == count || notes[i + 1].start - note.end >= kLegato;
        if (isLast && last && note.end - note.start <= kLongest && note.start - last->end < kLegato && fabsf(note.pitch - last->pitch) < kSame) last->end = note.end;
        else notes[result++] = note;
    }
    return result;
}

#pragma mark - Shouts

enum { kAround = 24, kSpeedSide = 4 }; // Values that are looked at next to a note, and on each side for the speed

// Follows the voice from inside of the note to both sides, NAN where it isn't clear anymore. The octave may be another one.
static void followVoice(const Voice *voice, YTMUKTVNote note, int first, int count, float *path) {
    static const float kLower = 5, kRange = 9.5, kClearest = 0.8, kClearer = 0.7, kLeastClear = 0.3, kFast = 2.5;
    enum { kGap = 2 };
    size_t half = voice->values * kStep / 2;
    int length = note.end - note.start, seed = -1;
    for (int i = 0; i < count; i++) path[i] = NAN;
    for (int i = 0; i < 2 * length && seed < 0; i++) {
        // From the middle, first where it is very clear
        int offset = i % length, value = note.start + length / 2 + (offset % 2 ? (offset + 1) / 2 : -offset / 2);
        if (value < note.start || value >= note.end) continue;
        float pitch = pitchNear(note.pitch - kLower, kRange, i < length ? kClearest : kClearer, voice->slow, half, value);
        if (isnan(pitch)) continue;
        seed = value - first;
        path[seed] = pitch;
    }
    if (seed < 0) return;
    for (int direction = -1; direction <= 1; direction += 2) {
        float last = path[seed];
        for (int i = seed + direction, missing = 0; i >= 0 && i < count && missing <= kGap; i += direction) {
            float pitch = first + i < 0 ? NAN : pitchNear(last, kFast, kLeastClear, voice->slow, half, first + i);
            missing = isnan(pitch) ? missing + 1 : 0;
            if (missing > 0) continue;
            for (int j = i - direction; isnan(path[j]); j -= direction) path[j] = (last + pitch) / 2;
            path[i] = last = pitch;
        }
    }
}

// How many values in a row stay about the same at most
static int longestStay(const float *path, int count, float range) {
    int longest = 0;
    for (int first = 0; first < count; first++) {
        float low = path[first], high = low;
        int i = first;
        while (i < count && high - low < range) {
            if (++i >= count) break;
            low = fminf(low, path[i]);
            high = fmaxf(high, path[i]);
        }
        longest = MAX(longest, i - first);
    }
    return longest;
}

// Where it goes up or down a long way without staying anywhere, and what is left between that and going back
static void findGlides(const float *path, int count, bool *isGlide) {
    static const float kSlowest = 2, kLeast = 5, kStay = 0.8; // Semitones on both sides together, and in total
    enum { kMostStay = 4, kTurn = 16, kNoJump = 8 };
    memset(isGlide, 0, count * sizeof(bool));
    int lastEnd = -1, lastDirection = 0;
    bool wasSlow = false;
    for (int i = kSpeedSide; i + kSpeedSide < count; i++) {
        float change = path[i + kSpeedSide] - path[i - kSpeedSide];
        if (!(fabsf(change) >= kSlowest)) continue;
        int direction = change > 0 ? 1 : -1, end = i;
        while (end + 1 + kSpeedSide < count && direction * (path[end + 1 + kSpeedSide] - path[end + 1 - kSpeedSide]) >= kSlowest) end++;
        if (fabsf(path[end + kSpeedSide] - path[i - kSpeedSide]) >= kLeast) {
            // Without what stays at the pitches where it starts and ends
            int start = i - kSpeedSide, last = end + kSpeedSide;
            for (float from = path[start]; fabsf(path[start + 1] - from) < kStay; start++);
            for (float to = path[last]; fabsf(path[last - 1] - to) < kStay; last--);
            i = end;
            if (longestStay(path + start, last - start + 1, kStay) > kMostStay) continue;
            bool isSlow = last - start >= kNoJump;
            if (lastEnd >= 0 && lastDirection != direction && start - lastEnd <= kTurn && isSlow && wasSlow) start = lastEnd;
            wasSlow = isSlow;
            for (int j = start; j <= last; j++) isGlide[j] = true;
            lastEnd = last;
            lastDirection = direction;
        }
        i = end;
    }
}

// A shout goes up and down, and a word that is shouted falls a long way. The network makes notes of that, but nobody
// sings a melody there. A syllable that stays at a pitch first is left. Returns how many are left.
static size_t removeShouts(const Voice *voice, YTMUKTVNote *notes, size_t count) {
    static const float kMost = 0.6; // Of a note
    enum { kLongest = 50, kLeast = 4, kShortest = 6, kUsual = 25 };
    float path[kLongest + 2 * kAround];
    bool isGlide[kLongest + 2 * kAround];
    size_t result = 0;
    for (size_t i = 0; i < count; i++) {
        YTMUKTVNote note = notes[i];
        int length = note.end - note.start, glide = 0, held = 0;
        if (length <= kLongest) {
            followVoice(voice, note, note.start - kAround, length + 2 * kAround, path);
            findGlides(path, length + 2 * kAround, isGlide);
            for (int j = 0; j < length; j++) glide += isGlide[kAround + j];
            while (held < length && !isGlide[kAround + held]) held++;
        }
        if (glide < kMost * length || length <= 0) {
            notes[result++] = note;
            continue;
        }
        if (held < kLeast) continue;
        if (length > kUsual) note.end = note.start + MAX(held, kShortest);
        notes[result++] = note;
    }
    return result;
}

#pragma mark -

size_t YTMUKTVCorrectNotes(const float *samples, size_t values, const YTMUKTVNote *notes, size_t count, YTMUKTVNote *corrected) {
    static const float kFilterWeights[kFilter + 1] = {0.5, 0.3075, 0, -0.077, 0, 0.0235, 0, -0.004};
    YTMUKTVNote *all = malloc((count + 1) * sizeof(YTMUKTVNote));
    if (!all) return 0;
    // The doubtful ones after the others
    size_t doubts = 0, doubt = 0;
    for (size_t i = 0; i < count; i++) doubts += notes[i].isDoubtful;
    count -= doubts;
    for (size_t i = 0, sure = 0, other = count; i < count + doubts; i++) all[notes[i].isDoubtful ? other++ : sure++] = notes[i];
    const YTMUKTVNote *doubtful = all + count;
    notes = all;
    size_t longest = 0, half = values * kStep / 2, result = 0;
    for (size_t first = 0, last; first < count; first = last + 1) {
        for (last = first; last + 1 < count && notes[last + 1].start - notes[last].end < kLegato; last++);
        longest = MAX(longest, (size_t)(notes[last].end - notes[first].start));
    }
    float *slow = malloc(half * sizeof(float)), *space = malloc((2 * longest + 2) * sizeof(float));
    Stretch stretch = {0, malloc((longest + 1) * sizeof(float)), malloc((longest + 1) * sizeof(bool)), malloc((longest + 1) * sizeof(float)), malloc((longest + 2) * sizeof(int))};
    YTMUKTVNote *local = malloc(count * sizeof(YTMUKTVNote));
    if (count > 0 && slow && space && stretch.pitches && stretch.isGap && stretch.centers && stretch.swings && local) {
        for (size_t i = 0; i < half; i++) {
            const float *center = samples + 2 * i;
            if (2 * i < kFilter || 2 * i + kFilter >= values * kStep) {
                slow[i] = 0;
                continue;
            }
            float sum = kFilterWeights[0] * center[0];
            for (int j = 1; j <= kFilter; j += 2) sum += kFilterWeights[j] * (center[-j] + center[j]);
            slow[i] = sum;
        }
        float tuning = notes[0].pitch - floorf(notes[0].pitch); // The same for all of them
        Voice voice = {samples, slow, values, tuning};
        count = removeBreaths(&voice, all, count);
        for (size_t first = 0, last; first < count; first = last + 1) {
            for (last = first; last + 1 < count && notes[last + 1].start - notes[last].end < kLegato; last++);
            int start = notes[first].start, found = (int)(last - first + 1);
            size_t before = result;
            stretch.count = MIN(notes[last].end, (int)values) - start;
            for (int i = 0; i < stretch.count; i++) stretch.pitches[i] = NAN;
            for (int i = 0; i < found; i++) {
                YTMUKTVNote note = notes[first + i];
                for (int j = note.start; j < note.end && j < (int)values; j++) stretch.pitches[j - start] = pitchNear(note.pitch, 3, kClear, slow, half, j);
                local[i] = (YTMUKTVNote){note.start - start, MIN(note.end - start, stretch.count), note.pitch};
            }
            if (stretch.count <= 0 || !smooth(&stretch, space)) {
                for (int i = 0; i < found; i++) corrected[result++] = notes[first + i];
                continue;
            }
            findVibrato(&stretch, space);
            found = joinVibrato(&stretch, local, found, tuning, space);
            found = removePassing(samples, start, &stretch, local, found);
            found = joinSlides(samples, values, start, local, found);
            for (int i = 0; i < found; i++) {
                YTMUKTVNote note = local[i], end = note;
                const float *pitches = stretch.pitches;
                const bool *isGap = stretch.isGap;
                float pitch = 0;
                int length = note.slide > 0 ? 0 : lengthOfStep(pitches + note.start, isGap + note.start, note.end - note.start, 1, note.pitch, &pitch, space);
                if (length > 0 && length <= kMostSlide && 2 * length <= note.end - note.start) {
                    note.slide = length;
                    note.slideFrom = rounded(pitch, tuning) - note.pitch;
                } else if (length > 0) {
                    corrected[result++] = (YTMUKTVNote){start + note.start, start + note.start + length, rounded(pitch, tuning)};
                    note.start += length;
                }
                length = lengthOfStep(pitches + note.end - 1, isGap + note.end - 1, note.end - note.start, -1, note.pitch, &pitch, space);
                if (length > 0) {
                    end = (YTMUKTVNote){start + note.end - length, start + note.end, rounded(pitch, tuning)};
                    note.end -= length;
                }
                float better = closest(pitches + note.start + note.slide, isGap + note.start + note.slide, note.end - note.start - note.slide, note.pitch);
                if (note.slide > 0) note.slideFrom += note.pitch - better;
                note.pitch = better;
                note.start += start;
                note.end += start;
                corrected[result++] = note;
                if (length > 0) corrected[result++] = end;
            }
            int earliest = before > 0 ? corrected[before - 1].end : 0;
            if (result == before || start - earliest < kPause) continue;
            YTMUKTVNote *line = corrected + before, syllable;
            int offset = line->start - start;
            while (doubt < doubts && doubtful[doubt].end < start - kPause) doubt++;
            bool isBefore = doubt < doubts && doubtful[doubt].start < start && doubtful[doubt].start > earliest;
            if (!addStart(&voice, line, earliest, stretch.pitches + offset, stretch.isGap + offset, isBefore ? doubtful + doubt : NULL, &syllable)) continue;
            memmove(line + 1, line, (result++ - before) * sizeof(YTMUKTVNote));
            *line = syllable;
        }
        result = joinEnds(corrected, removeShouts(&voice, corrected, result));
    }
    free(slow);
    free(space);
    free(stretch.pitches);
    free(stretch.isGap);
    free(stretch.centers);
    free(stretch.swings);
    free(local);
    free(all);
    return result;
}
