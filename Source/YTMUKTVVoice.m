#import "YTMUKTVVoice.h"
#import <math.h>
#import <stdint.h>
#import <stdlib.h>
#import <string.h>
#import <sys/param.h>

// Like SWIPE' by Arturo Camacho: a pitch is as strong as the peaks of the spectrum at its first and prime harmonics
// are above the valleys between them, each with a window that fits the pitch
enum {
    kWindows = 5, // Each half as long as the one before it
    kLongest = YTMUKTVVoiceWindow,
    kPitches = 500,
    kBands = 320, // A multiple of 8
    kHarmonicWindow = 1 // Which one of them
};
static const float kLowest = 38, kStep = 0.1; // Semitones
static const float kPi = 3.14159265358979f;
static const float kLowestBand = 40, kBandStep = 0.1; // Hz, ERB
static const float kWeakest = 0.05; // Of a candidate
static const float kMusic = 0.12; // Of its energy, that may be left in the voice
static const float kSides = 1.5, kLeastMiddle = 0.1, kNarrow = 0.5, kWide = 0.7;
enum { kLowestSide = 80, kHighestSide = 5000 }; // Hz
static const float kLowestVowel = 500, kHighestVowel = 8000; // Hz
enum { kBandWindow = 3 }; // Which one of them
static const float kPeriodWeight = 0.5, kMostPeriodCost = 0.3;

static const float kQuiet = 0.05; // Of the typical loudness, a single shout doesn't matter
static const float kEcho = 0.12; // Of the loudest one shortly before it
static const float kSlide = 1.2, kReached = 1; // Semitones
enum { kEchoValues = 60, kShortNote = 15, kTouching = 3 };
static const float kRise = 1.2, kSyllableFloor = 0.02;
enum { kRiseValues = 4, kSyllableValues = 8 };
static const float kClearCost = 0.3, kSameNote = 0.7, kArrived = 0.7;
enum { kMostTooEarly = 25, kShortestLeft = 8, kAttack = 3 };
static const float kSilenceStrength = 0.2, kLoudStrength = 0.12; // As strong as silence, less if it is loud
static const float kSwitchCost = 0.2, kJumpCost = 0.08, kMaxJumpCost = 0.8;

#pragma mark - Strengths

struct YTMUKTVVoice {
    float kernels[kPitches][kBands];
    float weights[kWindows][kPitches];
    float bands[kBands]; // Hz
    float windows[kWindows][kLongest];
    float cosines[kLongest / 2], sines[kLongest / 2];
};

static float frequencyOf(float pitch) {
    return 440 * powf(2, (pitch - 69) / 12);
}

static float bandOf(float frequency) {
    return 6.44f * (log2f(229 + frequency) - 7.84f);
}

YTMUKTVVoice *YTMUKTVVoiceCreate(void) {
    static const int harmonics[] = {1, 2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31};
    YTMUKTVVoice *voice = calloc(1, sizeof(YTMUKTVVoice));
    if (!voice) return NULL;
    for (int i = 0; i < kBands; i++) voice->bands[i] = powf(2, (bandOf(kLowestBand) + i * kBandStep) / 6.44f + 7.84f) - 229;
    for (int i = 0; i < kLongest / 2; i++) {
        voice->cosines[i] = cosf(2 * kPi * i / kLongest);
        voice->sines[i] = -sinf(2 * kPi * i / kLongest);
    }
    for (int window = 0; window < kWindows; window++) {
        int length = kLongest >> window;
        for (int i = 0; i < length; i++) voice->windows[window][i] = 0.5f - 0.5f * cosf(2 * kPi * i / length);
    }
    for (int i = 0; i < kPitches; i++) {
        float frequency = frequencyOf(kLowest + i * kStep), *kernel = voice->kernels[i], sum = 0;
        for (size_t j = 0; j < sizeof(harmonics) / sizeof(*harmonics); j++) {
            int harmonic = harmonics[j];
            if (harmonic > (int)(voice->bands[kBands - 1] / frequency - 0.75f)) break;
            for (int band = 0; band < kBands; band++) {
                float position = voice->bands[band] / frequency, distance = fabsf(position - harmonic);
                if (distance < 0.25f) kernel[band] = cosf(2 * kPi * position);
                else if (distance < 0.75f) kernel[band] += cosf(2 * kPi * position) / 2;
            }
        }
        for (int band = 0; band < kBands; band++) {
            kernel[band] /= sqrtf(voice->bands[band]);
            if (kernel[band] > 0) sum += kernel[band] * kernel[band];
        }
        for (int band = 0; band < kBands; band++) kernel[band] /= sqrtf(sum);
        for (int window = 0; window < kWindows; window++) {
            float distance = log2f(frequency * (kLongest >> window) / (8 * YTMUKTVSampleRate));
            bool isBeyond = (window == 0 && distance < 0) || (window == kWindows - 1 && distance > 0);
            voice->weights[window][i] = isBeyond ? 1 : fmaxf(0, 1 - fabsf(distance));
        }
    }
    return voice;
}

void YTMUKTVVoiceFree(YTMUKTVVoice *voice) {
    free(voice);
}

// How loud each frequency is, up to half the rate. length is a power of two, and so many values are used of samples.
static void getSpectrum(const YTMUKTVVoice *voice, const float *samples, int length, float *spectrum) {
    int half = length / 2, step = kLongest / length;
    float real[kLongest / 2], imaginary[kLongest / 2];
    for (int i = 0, reversed = 0; i < half; i++) {
        real[reversed] = samples[2 * i];
        imaginary[reversed] = samples[2 * i + 1];
        int bit = half >> 1;
        while (bit > 0 && (reversed & bit)) {
            reversed ^= bit;
            bit >>= 1;
        }
        reversed |= bit;
    }
    for (int size = 1; size < half; size *= 2) {
        int stride = kLongest / (2 * size);
        for (int start = 0; start < half; start += 2 * size) {
            for (int i = 0; i < size; i++) {
                float cosine = voice->cosines[i * stride], sine = voice->sines[i * stride];
                int first = start + i, second = first + size;
                float a = real[second] * cosine - imaginary[second] * sine, b = real[second] * sine + imaginary[second] * cosine;
                real[second] = real[first] - a;
                imaginary[second] = imaginary[first] - b;
                real[first] += a;
                imaginary[first] += b;
            }
        }
    }
    // Two values were put in each complex one
    for (int i = 0; i < half; i++) {
        int other = (half - i) % half;
        float evenReal = (real[i] + real[other]) / 2, evenImaginary = (imaginary[i] - imaginary[other]) / 2;
        float oddReal = (imaginary[i] + imaginary[other]) / 2, oddImaginary = (real[other] - real[i]) / 2;
        float cosine = voice->cosines[i * step], sine = voice->sines[i * step];
        float a = evenReal + oddReal * cosine - oddImaginary * sine, b = evenImaginary + oddReal * sine + oddImaginary * cosine;
        spectrum[i] = sqrtf(a * a + b * b);
    }
}

static float amplitudeNear(const float *spectrum, float frequency) {
    float position = frequency * kLongest / YTMUKTVSampleRate, range = fmaxf(4, 0.03f * position), loudest = 1e-5f;
    int last = MIN(kLongest / 2 - 1, (int)(position + range));
    for (int i = MAX(0, (int)(position - range)); i <= last; i++) loudest = fmaxf(loudest, spectrum[i]);
    return loudest;
}

// Without the first harmonic, which is often much louder or quieter
static float oddOf(const float *spectrum, float pitch, bool isSure) {
    float amplitudes[8], values[3], odd = 0, even = 0, frequency = frequencyOf(pitch);
    for (int i = 0; i < 8; i++) amplitudes[i] = amplitudeNear(spectrum, (i + 2) * frequency);
    for (int i = 0; i < 3; i++) {
        float near = sqrtf(amplitudes[2 * i] * amplitudes[2 * i + 2]);
        values[i] = amplitudes[2 * i + 1] / near;
        odd += amplitudes[2 * i + 1];
        even += near;
    }
    float middle = fmaxf(fminf(values[0], values[1]), fminf(fmaxf(values[0], values[1]), values[2]));
    return 20 * log10f(isSure ? fminf(middle, odd / even) : middle);
}

// Of the frames in the middle, as many as that window has. More are only a finer spectrum.
static void getSpectrumOf(const YTMUKTVVoice *voice, const float *frames, int index, int length, float *spectrum) {
    float samples[kLongest] = {0};
    int size = kLongest >> index;
    for (int i = 0; i < size; i++) samples[i] = frames[(kLongest - size) / 2 + i] * voice->windows[index][i];
    getSpectrum(voice, samples, length, spectrum);
}

// Without what is left of the music, and what isn't in the middle, such as other voices that sing with the singer
static void clean(const YTMUKTVVoice *voice, const YTMUKTVVoiceWindows *windows, int index, int length, float *spectrum) {
    float others[kLongest / 2];
    if (windows->music) {
        getSpectrumOf(voice, windows->music, index, length, others);
        for (int i = 0; i < length / 2; i++) {
            float energy = spectrum[i] * spectrum[i];
            spectrum[i] *= energy / (energy + kMusic * others[i] * others[i] + 1e-20f);
        }
    }
    if (!windows->side) return;
    getSpectrumOf(voice, windows->side, index, length, others);
    // Some singers are recorded wide themselves
    float middle = 1e-12f, side = 0;
    for (int i = kLowestSide * length / YTMUKTVSampleRate; i < kHighestSide * length / YTMUKTVSampleRate; i++) {
        middle += spectrum[i] * spectrum[i];
        side += others[i] * others[i];
    }
    float share = kSides * fmaxf(0, fminf(1, (kWide - sqrtf(side / middle)) / (kWide - kNarrow)));
    for (int i = 0; i < length / 2; i++) spectrum[i] = fmaxf(kLeastMiddle * spectrum[i], spectrum[i] - share * others[i]);
}

static void getBands(const float *spectrum, int length, float *bands) {
    float edges[YTMUKTVVoiceBands + 2], first = log2f(229 + kLowestVowel), last = log2f(229 + kHighestVowel);
    for (int i = 0; i < YTMUKTVVoiceBands + 2; i++) edges[i] = (powf(2, first + (last - first) * i / (YTMUKTVVoiceBands + 1)) - 229) * length / YTMUKTVSampleRate;
    for (int band = 0; band < YTMUKTVVoiceBands; band++) {
        for (int i = (int)edges[band] + 1; i < edges[band + 2]; i++) {
            float weight = i < edges[band + 1] ? (i - edges[band]) / (edges[band + 1] - edges[band]) : (edges[band + 2] - i) / (edges[band + 2] - edges[band + 1]);
            bands[band] += weight * spectrum[i] * spectrum[i];
        }
    }
}

void YTMUKTVVoiceGet(const YTMUKTVVoice *voice, const YTMUKTVVoiceWindows *windows, YTMUKTVVoiceFrame *frame) {
    YTMUKTVPitchFrame periods;
    YTMUKTVGetPitch(windows->middle + (kLongest - YTMUKTVPitchWindow) / 2, &periods);
    *frame = (YTMUKTVVoiceFrame){.loudness = periods.loudness, .periods = periods};
    if (periods.loudness < 0.0001f) return;

    float spectrum[kLongest / 2], bands[kBands], strengths[kPitches] = {0};
    for (int index = 0; index < kWindows; index++) {
        int length = kLongest >> index;
        getSpectrumOf(voice, windows->middle, index, length, spectrum);
        if (index == kBandWindow) getBands(spectrum, length, frame->bands);
        clean(voice, windows, index, length, spectrum);
        float sum = 0;
        for (int i = 0; i < kBands; i++) {
            float position = voice->bands[i] * length / YTMUKTVSampleRate;
            int below = (int)position;
            float value = spectrum[below] + (spectrum[MIN(length / 2 - 1, below + 1)] - spectrum[below]) * (position - below);
            sum += value;
            bands[i] = sqrtf(value);
        }
        float scale = 1 / (sqrtf(sum) + 1e-9f);
        for (int pitch = 0; pitch < kPitches; pitch++) {
            float weight = voice->weights[index][pitch] * scale;
            if (weight <= 0) continue;
            // Eight at once, the compiler isn't allowed to do that by itself
            float sums[8] = {0}, strength = 0;
            const float *kernel = voice->kernels[pitch];
            for (int i = 0; i < kBands; i += 8) for (int j = 0; j < 8; j++) sums[j] += kernel[i + j] * bands[i + j];
            for (int j = 0; j < 8; j++) strength += sums[j];
            strengths[pitch] += weight * strength;
        }
    }

    for (int i = 1; i < kPitches - 1; i++) {
        float before = strengths[i - 1], value = strengths[i], after = strengths[i + 1];
        if (value <= before || value < after || value <= kWeakest) continue;
        int index = frame->count;
        if (index == YTMUKTVVoiceCandidates) {
            index = 0;
            for (int j = 1; j < YTMUKTVVoiceCandidates; j++) if (frame->strengths[j] < frame->strengths[index]) index = j;
            if (frame->strengths[index] >= value) continue;
        } else {
            frame->count++;
        }
        float curve = before - 2 * value + after, offset = curve < 0 ? 0.5f * (before - after) / curve : 0;
        frame->pitches[index] = kLowest + (i + offset) * kStep;
        frame->strengths[index] = value;
    }
    if (frame->count == 0) return;

    // Strong harmonics seem to be pitches too, but the sound isn't the same again after such a short period
    float costs[YTMUKTVVoiceCandidates], lowest = INFINITY;
    for (int i = 0; i < frame->count; i++) {
        costs[i] = 0.5f;
        for (int j = 0; j < periods.count; j++) if (fabsf(periods.pitches[j] - frame->pitches[i]) < 0.6f) costs[i] = fminf(costs[i], periods.costs[j]);
        if (frame->strengths[i] > 2 * kWeakest) lowest = fminf(lowest, costs[i]);
    }
    getSpectrumOf(voice, windows->middle, kHarmonicWindow, kLongest, spectrum);
    clean(voice, windows, kHarmonicWindow, kLongest, spectrum);
    for (int i = 0; i < frame->count; i++) {
        if (lowest < INFINITY) frame->strengths[i] = fmaxf(kWeakest, frame->strengths[i] - kPeriodWeight * fminf(kMostPeriodCost, fmaxf(0, costs[i] - lowest)));
        frame->odd[i] = oddOf(spectrum, frame->pitches[i], false);
        frame->oddBelow[i] = oddOf(spectrum, frame->pitches[i] - 12, true);
    }
}

#pragma mark - Notes

enum { kNearNotes = 100, kOctaves = 3, kMiddleOctave = 1 };

static const float kUsualJump = 7, kLargestJump = 6, kNoteJumpCost = 0.25; // Per semitone after the usual ones
static const float kOctaveCost = 0.08, kOtherOctave = 0.2; // Per value, and a part of it for another one than was found
static const float kMostNoteValues = 60; // More don't tell more
static const float kNatural = -6, kDoubled = -16, kNaturalBelow = -2, kDoubledBelow = -10; // Like odd

static int compare(const void *first, const void *second) {
    float a = *(const float *)first, b = *(const float *)second;
    return a < b ? -1 : a > b;
}

// The most likely way through all of them. chosen has the index of each frame, or -1.
static void findPitches(const YTMUKTVVoiceFrame *frames, size_t count, float *pitches, int8_t *chosen) {
    enum { kSilence = YTMUKTVVoiceCandidates, kStates };
    int8_t (*origins)[kStates] = malloc(MAX(count, 1) * sizeof(*origins));
    float *levels = malloc(MAX(count, 1) * sizeof(float)), costs[kStates] = {0};
    int states = 0; // Of the last frame, without silence
    for (size_t i = 0; i < count; i++) {
        pitches[i] = NAN;
        chosen[i] = -1;
        if (levels) levels[i] = frames[i].loudness;
    }
    float typical = levels ? fmaxf(YTMUKTVTypicalLoudness(levels, count), 1e-6f) : 0;
    for (size_t i = 0; origins && levels && i < count; i++) {
        const YTMUKTVVoiceFrame *frame = frames + i;
        float before = 0;
        for (size_t j = i > kEchoValues ? i - kEchoValues : 0; j < i; j++) before = fmaxf(before, levels[j]);
        int candidates = frame->loudness >= fmaxf(kQuiet * typical, kEcho * before) ? frame->count : 0;
        float next[kStates], lowestCost = INFINITY;
        for (int state = 0; state <= candidates; state++) {
            bool isSilence = state == candidates;
            float lowest = INFINITY;
            int origin = kSilence;
            for (int last = 0; last <= states; last++) {
                bool wasSilence = last == states;
                int index = wasSilence ? kSilence : last;
                float change = isSilence != wasSilence ? kSwitchCost : isSilence ? 0 : fminf(kMaxJumpCost, kJumpCost * fabsf(frame->pitches[state] - frames[i - 1].pitches[last]));
                if (costs[index] + change >= lowest) continue;
                lowest = costs[index] + change;
                origin = index;
            }
            int index = isSilence ? kSilence : state;
            float silence = candidates == 0 ? 0.5f : kSilenceStrength - kLoudStrength * fminf(1, fmaxf(0, frame->loudness / typical - 0.2f) / 0.4f);
            next[index] = lowest - (isSilence ? silence : frame->strengths[state]);
            lowestCost = fminf(lowestCost, next[index]);
            origins[i][index] = origin;
        }
        for (int state = 0; state < candidates; state++) costs[state] = next[state] - lowestCost;
        costs[kSilence] = next[kSilence] - lowestCost;
        states = candidates;
    }
    int state = kSilence;
    for (int i = 0; i < states; i++) if (costs[i] < costs[state]) state = i;
    for (size_t i = count; origins && levels && i-- > 0;) {
        if (state != kSilence) {
            pitches[i] = frames[i].pitches[state];
            chosen[i] = state;
        }
        state = origins[i][state];
    }
    free(origins);
    free(levels);
}

// The most likely octaves of all notes together. When the same is sung twice an octave apart, the melody is usually
// the higher one, but a note alone often can't tell whether that is so. Others near it can.
static void correctOctaves(const YTMUKTVVoiceFrame *frames, const int8_t *chosen, float *pitches, const YTMUKTVNote *notes, size_t noteCount) {
    int8_t (*origins)[kOctaves] = malloc(MAX(noteCount, 1) * sizeof(*origins));
    float costs[kOctaves] = {0};
    for (size_t i = 0; origins && i < noteCount; i++) {
        enum { kMost = 200 };
        YTMUKTVNote note = notes[i];
        float next[kOctaves], odd[kMost], below[kMost];
        int values = 0;
        for (int j = note.start; j < note.end && values < kMost; j++) {
            if (chosen[j] < 0) continue;
            odd[values] = frames[j].odd[chosen[j]];
            below[values++] = frames[j].oddBelow[chosen[j]];
        }
        if (values > 0) {
            qsort(odd, values, sizeof(float), compare);
            qsort(below, values, sizeof(float), compare);
        }
        float isAbove = values > 0 ? fmaxf(0, fminf(1, (kNatural - odd[values / 2]) / (kNatural - kDoubled))) : 0;
        float isHere = values > 0 ? fmaxf(0, fminf(1, (kNaturalBelow - below[values / 2]) / (kNaturalBelow - kDoubledBelow))) : 1;
        float length = fminf(kMostNoteValues, note.end - note.start) * kOctaveCost;
        float own[kOctaves] = {length * (kOtherOctave + 2 * isHere), length * (isAbove > 0.5f ? 2 * isAbove - 1 : 0), length * (kOtherOctave + 2 * fmaxf(0, 1 - 2 * isAbove))};
        for (int octave = 0; octave < kOctaves; octave++) {
            float lowest = INFINITY;
            for (int last = 0; last < kOctaves; last++) {
                float jump = 0;
                if (i > 0 && note.start - notes[i - 1].end <= kNearNotes) jump = note.pitch - notes[i - 1].pitch + 12 * (octave - last);
                float change = costs[last] + kNoteJumpCost * fminf(kLargestJump, fmaxf(0, fabsf(jump) - kUsualJump));
                if (change >= lowest) continue;
                lowest = change;
                origins[i][octave] = last;
            }
            next[octave] = lowest + own[octave];
        }
        memcpy(costs, next, sizeof(costs));
    }
    int octave = kMiddleOctave;
    for (int i = 0; i < kOctaves; i++) if (costs[i] < costs[octave]) octave = i;
    for (size_t i = noteCount; origins && i-- > 0;) {
        for (int j = notes[i].start; j < notes[i].end; j++) pitches[j] += 12 * (octave - kMiddleOctave);
        octave = origins[i][octave];
    }
    free(origins);
}

// Where syllables start: at a vowel, much of the spectrum gets louder at once
static void findSyllables(const YTMUKTVVoiceFrame *frames, size_t count, bool *starts) {
    float *levels = malloc(MAX(count, 1) * sizeof(float)), *rises = calloc(MAX(count, 1), sizeof(float));
    for (size_t i = 0; levels && i < count; i++) {
        float sum = 0;
        for (int band = 0; band < YTMUKTVVoiceBands; band++) sum += frames[i].bands[band];
        levels[i] = sqrtf(sum);
    }
    if (levels && rises) {
        float quiet = kSyllableFloor * YTMUKTVTypicalLoudness(levels, count);
        quiet = quiet * quiet / YTMUKTVVoiceBands + 1e-12f;
        for (size_t i = kRiseValues + 1; i + kRiseValues + 1 < count; i++) {
            for (int band = 0; band < YTMUKTVVoiceBands; band++) {
                float before = 0, after = 0;
                for (int j = 1; j <= kRiseValues; j++) {
                    before += logf(frames[i - 1 - j].bands[band] + quiet);
                    after += logf(frames[i + j].bands[band] + quiet);
                }
                rises[i] += fmaxf(0, after - before) / (kRiseValues * YTMUKTVVoiceBands);
            }
        }
    }
    for (size_t i = 0; i < count; i++) {
        starts[i] = levels && rises && rises[i] >= kRise;
        for (size_t j = i > kSyllableValues ? i - kSyllableValues : 0; starts[i] && j < MIN(count, i + kSyllableValues + 1); j++) {
            if (rises[j] > rises[i] || (rises[j] == rises[i] && j < i)) starts[i] = false;
        }
    }
    free(levels);
    free(rises);
}

static bool isNearStart(const bool *starts, size_t count, int value) {
    for (int i = MAX(0, value - kTouching); i <= value + kTouching && i < (int)count; i++) if (starts[i]) return true;
    return false;
}

// What only slides to the next note isn't one itself. Returns how many are left.
static size_t withoutSlides(const float *pitches, const bool *starts, size_t count, YTMUKTVNote *notes, size_t noteCount) {
    size_t left = 0;
    for (size_t i = 0; i < noteCount; i++) {
        YTMUKTVNote note = notes[i];
        int length = note.end - note.start;
        bool hasNext = i + 1 < noteCount && notes[i + 1].start - note.end <= kTouching;
        bool hasLast = left > 0 && note.start - notes[left - 1].end <= kTouching;
        // Another syllable, which is a note even if it slides
        bool isSyllable = isNearStart(starts, count, note.start) && (!hasNext || isNearStart(starts, count, notes[i + 1].start));
        if (length < kShortNote && !isSyllable && (hasNext || hasLast)) {
            int first = note.start + length / 5, last = note.end - 1 - length / 5;
            while (first < last && isnan(pitches[first])) first++;
            while (first < last && isnan(pitches[last])) last--;
            if (first < last && fabsf(pitches[last] - pitches[first]) >= kSlide) {
                if (hasNext) {
                    int start = note.end;
                    while (start > note.start && fabsf(pitches[start - 1] - notes[i + 1].pitch) < kReached) start--;
                    notes[i + 1].start = start;
                } else {
                    int end = note.start;
                    while (end < note.end && fabsf(pitches[end] - notes[left - 1].pitch) < kReached) end++;
                    notes[left - 1].end = end;
                }
                continue;
            }
        }
        notes[left++] = note;
    }
    return left;
}

static bool hasPitch(const YTMUKTVVoiceFrame *frame, float pitch) {
    for (int i = 0; i < frame->periods.count; i++) {
        float difference = YTMUKTVPitchDifference(frame->periods.pitches[i], pitch);
        if (frame->periods.costs[i] < kClearCost && fabsf(difference) < kArrived) return true;
    }
    return false;
}

// The way up to a note, or what the long windows already see of it, isn't the note yet
static void correctStarts(const YTMUKTVVoiceFrame *frames, YTMUKTVNote *notes, size_t noteCount) {
    for (size_t i = 0; i < noteCount; i++) {
        YTMUKTVNote *note = notes + i;
        bool isTouching = i > 0 && note->start - notes[i - 1].end <= kTouching;
        // The same note again starts with a consonant
        if (isTouching && fabsf(YTMUKTVPitchDifference(note->pitch, notes[i - 1].pitch)) < kSameNote) continue;
        int last = MIN(note->start + kMostTooEarly, note->end - kShortestLeft);
        for (int start = note->start; start <= last; start++) {
            int found = 0;
            for (int j = 0; j < 4; j++) found += hasPitch(frames + start + j, note->pitch);
            if (found < 3 || !hasPitch(frames + start, note->pitch)) continue;
            start = MAX(note->start, start - kAttack);
            if (isTouching) notes[i - 1].end += start - note->start;
            note->start = start;
            break;
        }
    }
}

size_t YTMUKTVVoiceFindNotes(const YTMUKTVVoiceFrame *frames, size_t count, float *pitches, YTMUKTVNote *notes) {
    int8_t *chosen = malloc(MAX(count, 1));
    float *loudness = malloc(MAX(count, 1) * sizeof(float));
    bool *starts = malloc(MAX(count, 1) * sizeof(bool));
    size_t noteCount = 0;
    if (chosen && loudness && starts) {
        for (size_t i = 0; i < count; i++) loudness[i] = frames[i].loudness;
        findPitches(frames, count, pitches, chosen);
        findSyllables(frames, count, starts);
        noteCount = YTMUKTVFindNotes(pitches, loudness, starts, count, notes);
        correctOctaves(frames, chosen, pitches, notes, noteCount);
        noteCount = YTMUKTVFindNotes(pitches, loudness, starts, count, notes); // They may belong together now
        noteCount = withoutSlides(pitches, starts, count, notes, noteCount);
        correctStarts(frames, notes, noteCount);
    }
    free(chosen);
    free(loudness);
    free(starts);
    return noteCount;
}
