// The model of notes is the one of pYIN, which the note tool Tony uses for voices:
//
//   pYIN - A fundamental frequency estimator for monophonic audio
//   Copyright 2012-2020 Matthias Mauch and Queen Mary, University of London.
//   https://github.com/c4dm/pyin (MonoNoteHMM.cpp, MonoNoteParameters.cpp, PYinVamp.cpp)
//
//   This program is free software; you can redistribute it and/or modify it under the terms of the
//   GNU General Public License as published by the Free Software Foundation; either version 2 of the
//   License, or (at your option) any later version.
//
// Changed in December 2026 for YTMusicUltimate: rewritten in C with logarithms, for 100 values per second,
// notes stay whole where the pitch is missing, and are cut where the loudness shows another syllable.

#import "YTMUKTVPitch.h"
#import <math.h>
#import <stdlib.h>

// Each pitch has an attack, where the voice may still be far from it, a stable part, and silence after it
enum { kAttack, kStable, kSilent, kStates };
enum {
    kSteps = 3, kPitches = 69 * kSteps, // Per semitone, and all
    kFarthest = 13 * kSteps - 1, kStays = UINT8_MAX,
    kShortestNote = 9
};
_Static_assert(kPitches < kStays, "Origins have to fit");
static const float kLowestPitch = 35;
static const float kAttackStays = 0.83, kStableStays = 0.983, kSilentStays = 0.9998;
static const float kAttackWidth = 5, kStableWidth = 0.8, kJumpWidth = 0.7; // Semitones
static const float kIsPitched = 0.8, kMayBePitched = 0.35; // With and without a pitch

enum { kDipSide = 12, kDipWidth = 3 };
static const float kDip = 0.3; // Of the loudness on both sides, for a consonant

// Not all songs are tuned to 440 Hz
static float tuningOf(const float *pitches, size_t count) {
    double x = 0, y = 0, steady = 0;
    for (size_t i = 1; i < count; i++) {
        if (isnan(pitches[i]) || isnan(pitches[i - 1]) || fabsf(pitches[i] - pitches[i - 1]) > 0.1f) continue;
        x += cos(2 * M_PI * pitches[i]);
        y += sin(2 * M_PI * pitches[i]);
        steady++;
    }
    return steady > 200 && hypot(x, y) > 0.1 * steady ? atan2(y, x) / (2 * M_PI) : 0;
}

static int compare(const void *first, const void *second) {
    float a = *(const float *)first, b = *(const float *)second;
    return a < b ? -1 : a > b;
}

// Whether each value is part of a note, and whether one starts there. NO if there isn't enough memory.
static bool follow(const float *pitches, size_t count, bool *isNote, bool *isStart) {
    uint8_t (*origins)[kStates][kPitches] = malloc(count * sizeof(*origins));
    float (*jumps)[kPitches] = malloc(kPitches * sizeof(*jumps));
    if (!origins || !jumps) {
        free(origins);
        free(jumps);
        return false;
    }
    float costs[kStates][kPitches], next[kStates][kPitches];
    for (int from = 0; from < kPitches; from++) {
        float sum = 0;
        for (int to = 0; to < kPitches; to++) {
            int steps = abs(to - from);
            float distance = steps / (float)kSteps;
            // To the same note again or to another one, but not to one that is just a bit out of tune
            bool isPossible = steps == 0 || (steps > kSteps / 2 && steps <= kFarthest);
            jumps[from][to] = isPossible ? distance * distance / (2 * kJumpWidth * kJumpWidth) : INFINITY;
            if (isPossible) sum += expf(-jumps[from][to]);
        }
        for (int to = 0; to < kPitches; to++) jumps[from][to] += logf(sum) - logf(1 - kSilentStays);
        costs[kAttack][from] = costs[kStable][from] = INFINITY;
        costs[kSilent][from] = 0;
    }

    const float stays[kStates] = {-logf(kAttackStays), -logf(kStableStays), -logf(kSilentStays)};
    const float goes[kStates] = {-logf(1 - kAttackStays), -logf(1 - kStableStays), 0};
    // Both kinds of pitched states add up to one, together
    const float all = 2 * kSteps * sqrtf(2 * (float)M_PI);
    const float attack = -logf(kIsPitched / (all * kAttackWidth)), stable = -logf(kIsPitched / (all * kStableWidth)), silent = -logf((1 - kIsPitched) / kPitches);
    const float unknown = -logf(kMayBePitched / (2 * kPitches)), unknownSilent = -logf((1 - kMayBePitched) / kPitches);
    for (size_t i = 0; i < count; i++) {
        bool hasPitch = !isnan(pitches[i]);
        float lowest = INFINITY;
        for (int pitch = 0; pitch < kPitches; pitch++) {
            float best = costs[kAttack][pitch] + stays[kAttack];
            int origin = kStays;
            int last = pitch + kFarthest < kPitches ? pitch + kFarthest : kPitches - 1;
            for (int from = pitch > kFarthest ? pitch - kFarthest : 0; from <= last; from++) {
                float cost = costs[kSilent][from] + jumps[from][pitch];
                if (cost >= best) continue;
                best = cost;
                origin = from;
            }
            float distance = hasPitch ? kLowestPitch + pitch / (float)kSteps - pitches[i] : 0;
            next[kAttack][pitch] = best + (hasPitch ? attack + distance * distance / (2 * kAttackWidth * kAttackWidth) : unknown);
            origins[i][kAttack][pitch] = origin;

            float stay = costs[kStable][pitch] + stays[kStable], change = costs[kAttack][pitch] + goes[kAttack];
            next[kStable][pitch] = fminf(stay, change) + (hasPitch ? stable + distance * distance / (2 * kStableWidth * kStableWidth) : unknown);
            origins[i][kStable][pitch] = change < stay;

            stay = costs[kSilent][pitch] + stays[kSilent];
            change = costs[kStable][pitch] + goes[kStable];
            next[kSilent][pitch] = fminf(stay, change) + (hasPitch ? silent : unknownSilent);
            origins[i][kSilent][pitch] = change < stay;
            for (int state = 0; state < kStates; state++) lowest = fminf(lowest, next[state][pitch]);
        }
        for (int state = 0; state < kStates; state++) for (int pitch = 0; pitch < kPitches; pitch++) costs[state][pitch] = next[state][pitch] - lowest;
    }

    int state = kSilent, pitch = 0;
    for (int i = 0; i < kStates; i++) {
        for (int j = 0; j < kPitches; j++) {
            if (costs[i][j] >= costs[state][pitch]) continue;
            state = i;
            pitch = j;
        }
    }
    for (size_t i = count; i-- > 0;) {
        isNote[i] = state != kSilent;
        isStart[i] = false;
        int origin = origins[i][state][pitch];
        if (state != kAttack) {
            if (origin) state--;
        } else if (origin != kStays) {
            isStart[i] = true;
            state = kSilent;
            pitch = origin;
        }
    }
    free(origins);
    free(jumps);
    return true;
}

// The same note again, with a consonant between them
static bool isDip(const float *loudness, size_t count, size_t index) {
    if (index < kDipSide || index + kDipSide >= count) return false;
    float before = 0, after = 0;
    for (int i = 1; i <= kDipSide; i++) {
        before = fmaxf(before, loudness[index - i]);
        after = fmaxf(after, loudness[index + i]);
        if (i <= kDipWidth && (loudness[index - i] < loudness[index] || loudness[index + i] < loudness[index])) return false;
    }
    return loudness[index] < kDip * fminf(before, after);
}

size_t YTMUKTVFindNotes(const float *pitches, const float *loudness, size_t count, YTMUKTVNote *notes) {
    if (count == 0) return 0;
    float tuning = tuningOf(pitches, count), quiet = 0.14f * YTMUKTVTypicalLoudness(loudness, count);
    bool *isNote = malloc(count * sizeof(bool)), *isStart = malloc(count * sizeof(bool));
    float *sorted = malloc(count * sizeof(float));
    size_t found = 0;
    if (isNote && isStart && sorted && follow(pitches, count, isNote, isStart)) {
        for (size_t i = 0; i < count; i++) isStart[i] |= isDip(loudness, count, i);
        for (size_t start = 0; start < count;) {
            if (!isNote[start]) {
                start++;
                continue;
            }
            size_t end = start + 1;
            while (end < count && isNote[end] && !isStart[end]) end++;
            // Only where there is a voice
            size_t first = start, last = end;
            while (first < last && isnan(pitches[first])) first++;
            while (last > first && isnan(pitches[last - 1])) last--;
            size_t values = 0;
            float sum = 0;
            for (size_t i = first; i < last; i++) {
                if (!isnan(pitches[i])) sorted[values++] = pitches[i];
                sum += loudness[i];
            }
            // Without what is left of instruments
            if (values >= kShortestNote && sum >= quiet * (last - first)) {
                qsort(sorted, values, sizeof(float), compare);
                notes[found++] = (YTMUKTVNote){(int32_t)first, (int32_t)last, roundf(sorted[values / 2] - tuning) + tuning};
            }
            start = end;
        }
    }
    free(isNote);
    free(isStart);
    free(sorted);
    return found;
}
