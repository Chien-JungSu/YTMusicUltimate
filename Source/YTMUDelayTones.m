#import "YTMUDelayTones.h"
#import <math.h>
#import <stdlib.h>
#import <string.h>

// The pauses are all different, so that one can't be taken for another
static const double kTimes[] = {2.0, 2.62, 3.41, 4.36, 5.48};
enum {
    kTones = sizeof(kTimes) / sizeof(kTimes[0]),
    kFilterLength = 31
};
static const double kLength = 0.15;
static const double kLowest = 800, kHighest = 5000; // Every speaker and microphone has these
static const double kVolume = 0.35;
static const double kEarliest = -0.4, kLatest = 2.5;
static const double kRate = 15000; // Enough to find them, at least
static const double kTolerance = 0.004;
static const double kEchoTime = 0.03; // An echo can be louder than the sound itself

double YTMUTonesEnd(void) {
    return kTimes[kTones - 1] + kLength + kLatest + 0.1;
}

double YTMUTonesDuration(void) {
    return YTMUTonesEnd() + 1;
}

size_t YTMUTonesCount(double rate) {
    return (size_t)ceil(YTMUTonesDuration() * rate);
}

// The phase is 0 or a quarter later
static double toneAt(double time, double phase) {
    if (time < 0 || time > kLength) return 0;
    double edge = fmin(1, fmin(time, kLength - time) / 0.015);
    double window = 0.5 - 0.5 * cos(M_PI * edge);
    return window * sin(2 * M_PI * (kLowest * time + (kHighest - kLowest) * time * time / (2 * kLength)) + phase);
}

void YTMUTonesMake(float *samples, double rate) {
    size_t count = YTMUTonesCount(rate);
    memset(samples, 0, count * sizeof(float));
    for (int tone = 0; tone < kTones; tone++) {
        size_t first = (size_t)floor(kTimes[tone] * rate), last = (size_t)ceil((kTimes[tone] + kLength) * rate);
        for (size_t i = first; i <= last && i < count; i++) samples[i] = kVolume * toneAt(i / rate - kTimes[tone], 0);
    }
}

// Fewer samples, without what is too high for them
static float *reduce(const float *input, size_t count, int factor, size_t *newCount) {
    float filter[kFilterLength], sum = 0;
    for (int i = 0; i < kFilterLength; i++) {
        double x = i - (kFilterLength - 1) / 2.0, cutoff = 0.45 / factor;
        double value = x == 0 ? 2 * cutoff : sin(2 * M_PI * cutoff * x) / (M_PI * x);
        filter[i] = value * (0.54 - 0.46 * cos(2 * M_PI * i / (kFilterLength - 1)));
        sum += filter[i];
    }
    *newCount = count / factor;
    float *output = calloc(*newCount + 1, sizeof(float));
    if (!output) return NULL;
    for (size_t i = 0; i < *newCount; i++) {
        float value = 0;
        for (int j = 0; j < kFilterLength; j++) {
            ptrdiff_t position = (ptrdiff_t)(i * factor) + j - (kFilterLength - 1) / 2;
            if (position >= 0 && position < (ptrdiff_t)count) value += filter[j] * input[position];
        }
        output[i] = value / sum;
    }
    return output;
}

// How much the recording is like the tone from each sample on, 1 if it is the same
static float *compare(const float *input, size_t count, double rate, size_t *newCount) {
    size_t length = (size_t)ceil(kLength * rate);
    if (count <= length) return NULL;
    float *tone = malloc(2 * length * sizeof(float));
    float *result = calloc(count - length, sizeof(float));
    if (!tone || !result) {
        free(tone);
        free(result);
        return NULL;
    }
    double toneEnergy = 0, energy = 0;
    for (size_t i = 0; i < length; i++) {
        tone[i] = toneAt(i / rate, 0);
        tone[length + i] = toneAt(i / rate, M_PI_2);
        toneEnergy += tone[i] * tone[i];
        energy += input[i] * input[i];
    }
    *newCount = count - length;
    for (size_t i = 0; i < *newCount; i++) {
        float first = 0, second = 0;
        for (size_t j = 0; j < length; j++) {
            first += input[i + j] * tone[j];
            second += input[i + j] * tone[length + j];
        }
        result[i] = hypotf(first, second) / sqrt(toneEnergy * fmax(energy, 1e-9));
        energy += input[i + length] * input[i + length] - input[i] * input[i];
    }
    free(tone);
    return result;
}

static float valueAt(const float *values, size_t count, ptrdiff_t position) {
    return position >= 0 && position < (ptrdiff_t)count ? values[position] : 0;
}

static float highestAround(const float *values, size_t count, ptrdiff_t position, ptrdiff_t distance) {
    float highest = 0;
    for (ptrdiff_t i = position - distance; i <= position + distance; i++) highest = fmaxf(highest, valueAt(values, count, i));
    return highest;
}

bool YTMUTonesFind(const float *recording, size_t count, double rate, double start, double *delay) {
    int factor = (int)fmax(1, floor(rate / kRate));
    double newRate = rate / factor;
    size_t reducedCount, likenessCount = 0;
    float *reduced = reduce(recording, count, factor, &reducedCount);
    float *likeness = reduced ? compare(reduced, reducedCount, newRate, &likenessCount) : NULL;
    free(reduced);
    if (!likeness) return false;

    ptrdiff_t first = (ptrdiff_t)floor(kEarliest * newRate), steps = (ptrdiff_t)ceil((kLatest - kEarliest) * newRate);
    float *sums = calloc(steps, sizeof(float));
    ptrdiff_t positions[kTones];
    ptrdiff_t best = 0;
    for (int tone = 0; tone < kTones; tone++) positions[tone] = (ptrdiff_t)llround((start + kTimes[tone]) * newRate) + first;
    for (ptrdiff_t i = 0; sums && i < steps; i++) {
        for (int tone = 0; tone < kTones; tone++) sums[i] += valueAt(likeness, likenessCount, positions[tone] + i) / kTones;
        if (sums[i] > sums[best]) best = i;
    }

    bool isFound = false;
    if (sums && sums[best] > 0.12) {
        // At least three of them have to be heard there better than anywhere else
        ptrdiff_t tolerance = (ptrdiff_t)ceil(kTolerance * newRate), echo = (ptrdiff_t)(kEchoTime * newRate);
        int matches = 0;
        for (int tone = 0; tone < kTones; tone++) {
            float here = highestAround(likeness, likenessCount, positions[tone] + best, tolerance), elsewhere = 0;
            for (ptrdiff_t i = 0; i < steps; i++) {
                if (labs(i - best) <= 4 * echo) continue;
                // Another tone may be there
                bool isOther = false;
                for (int other = 0; other < kTones; other++) isOther |= other != tone && labs(positions[tone] + i - positions[other] - best) <= 4 * echo;
                if (!isOther) elsewhere = fmaxf(elsewhere, valueAt(likeness, likenessCount, positions[tone] + i));
            }
            if (here > 1.5 * elsewhere) matches++;
        }
        isFound = matches >= 3;
        for (ptrdiff_t i = fmax(0, best - echo); i < best; i++) {
            if (sums[i] < 0.6 * sums[best] || sums[i] < sums[i + 1]) continue;
            best = i;
            break;
        }
        *delay = (best + first) / newRate;
    }
    free(sums);
    free(likeness);
    return isFound;
}
