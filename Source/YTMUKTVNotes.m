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
// notes stay whole where the pitch is missing, are cut where the loudness shows another syllable, and are split
// where a voice moves to other notes without a break. Vibrato is told apart from such runs.

#import "YTMUKTVPitch.h"
#import <math.h>
#import <stdlib.h>
#import <string.h>
#import <sys/param.h>

// Each pitch has an attack, where the voice may still be far from it, a stable part, and silence after it
enum { kAttack, kStable, kSilent, kStates };
enum {
    kSteps = 3, kPitches = 69 * kSteps, // Per semitone, and all
    kFarthest = 24 * kSteps, kStays = UINT8_MAX,
    kShortestSyllable = 7, kNearStart = 3, kShortestPart = 6
};
_Static_assert(kPitches < kStays, "Origins have to fit");
static const float kLowestPitch = 35;
static const float kAttackStays = 0.83, kStableStays = 0.983, kSilentStays = 0.9998;
static const float kAttackWidth = 5, kStableWidth = 0.8, kJumpWidth = 0.7; // Semitones
static const float kMaxJumpCost = 18; // Singers do jump by an octave
static const float kIsPitched = 0.8, kMayBePitched = 0.35; // With and without a pitch

enum { kSmooth = 1, kRange = 37 }; // Values on each side, and semitones around the middle of a note
enum { kMinWave = 5, kMaxWave = 14, kWaves = 3 }; // Values from one end of a wave to the other, and how many make a vibrato
static const float kTurn = 0.15, kMaxWaveSize = 1.8, kMaxDrift = 0.4; // Semitones, whole ones are quick notes
static const float kNear = 2.2, kFar = 5; // Semitones
static const float kChangeCost = 5, kSlideCost = 20; // Semitones times values, a singer may also slowly drift away
enum { kStep = 3 }; // Values on each side of a change
static const float kChange = 0.7, kSlide = 0.6; // Semitones
enum { kShortestStable = 10 };

enum { kDipSide = 12, kDipWidth = 3 };
static const float kSyllable = 0.3; // Of the typical loudness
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
            jumps[from][to] = isPossible ? fminf(kMaxJumpCost, distance * distance / (2 * kJumpWidth * kJumpWidth)) : INFINITY;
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

// A vibrato swings evenly around a pitch that stays, unlike a run of short notes. Only its middle is kept.
static void removeVibrato(float *pitches, size_t length) {
    typedef struct { size_t index; float pitch; } End;
    End *ends = malloc((length + 2) * sizeof(End));
    if (!ends) return;
    size_t count = 0;
    int direction = 0;
    End high = {0, -INFINITY}, low = {0, INFINITY};
    for (size_t i = 0; i < length; i++) {
        float pitch = pitches[i];
        if (isnan(pitch)) continue;
        if (pitch > high.pitch) high = (End){i, pitch};
        if (pitch < low.pitch) low = (End){i, pitch};
        if (direction >= 0 && pitch < high.pitch - kTurn) {
            ends[count++] = high;
            direction = -1;
            low = (End){i, pitch};
        } else if (direction <= 0 && pitch > low.pitch + kTurn) {
            ends[count++] = low;
            direction = 1;
            high = (End){i, pitch};
        }
    }
    #define MIDDLE(i) ((ends[i].pitch + ends[(i) + 1].pitch) / 2)
    for (size_t first = 0; first + kWaves < count;) {
        size_t last = first; // The waves are first to last - 1
        while (last + 1 < count) {
            size_t time = ends[last + 1].index - ends[last].index;
            if (time < kMinWave || time > kMaxWave || fabsf(ends[last + 1].pitch - ends[last].pitch) > kMaxWaveSize) break;
            if (last > first && fabsf(MIDDLE(last) - MIDDLE(last - 1)) > kMaxDrift) break;
            last++;
        }
        if (last - first < kWaves) {
            first++;
            continue;
        }
        size_t wave = first;
        for (size_t i = ends[first].index; i <= ends[last].index; i++) {
            if (isnan(pitches[i])) continue;
            // Between the middles of two waves
            while (wave + 1 < last && i * 2 >= ends[wave + 1].index + ends[wave + 2].index) wave++;
            float value = MIDDLE(wave), start = (ends[wave].index + ends[wave + 1].index) / 2.0f;
            if (wave + 1 < last && i > start) {
                float end = (ends[wave + 1].index + ends[wave + 2].index) / 2.0f;
                value += (MIDDLE(wave + 1) - value) * (i - start) / (end - start);
            }
            pitches[i] = value;
        }
        first = last;
    }
    #undef MIDDLE
    free(ends);
}

// A long note may move to others without a break, also by a single semitone. The sorted values are those of the note.
static size_t splitNote(float *pitches, size_t length, const float *sorted, size_t values, float tuning, size_t first, YTMUKTVNote *notes) {
    float lowest = roundf(sorted[values / 2] - tuning) - kRange / 2, costs[kRange] = {0};
    uint8_t (*origins)[kRange] = malloc(length * sizeof(*origins));
    if (!origins) return 0;
    removeVibrato(pitches, length);
    for (size_t i = 0; i < length; i++) {
        // Jumps stay sharp
        int side = MIN(kSmooth, (int)MIN(i, length - 1 - i)), count = 0;
        float sum = 0;
        for (int j = -side; j <= side && !isnan(pitches[i]); j++) {
            float pitch = pitches[i + j];
            if (isnan(pitch) || fabsf(pitch - pitches[i]) > kNear) continue;
            sum += pitch;
            count++;
        }
        int best = 0;
        for (int note = 1; note < kRange; note++) if (costs[note] < costs[best]) best = note;
        size_t before = i > kStep ? i - kStep : 0, after = MIN(length - 1, i + kStep);
        bool isSlide = fabsf(pitches[after] - pitches[before]) < kChange;
        float change = costs[best] + (i == 0 ? 0 : isSlide ? kSlideCost : kChangeCost);
        for (int note = 0; note < kRange; note++) {
            bool changes = change < costs[note];
            origins[i][note] = changes ? best : note;
            if (changes) costs[note] = change;
            if (count > 0) costs[note] += fminf(kFar, fabsf(sum / count - tuning - lowest - note));
        }
    }
    int note = 0;
    for (int i = 1; i < kRange; i++) if (costs[i] < costs[note]) note = i;
    // From the end. Where the voice only slides into a note or away from it, that belongs to the note.
    size_t found = 0, slide = 0;
    for (size_t end = length, i = length; i-- > 0;) {
        int origin = origins[i][note];
        if (i > 0 && origin == note) continue;
        bool isEdge = i == 0 || end == length;
        float low = INFINITY, high = -INFINITY;
        for (size_t j = i; j < end; j++) {
            low = fminf(low, pitches[j]);
            high = fmaxf(high, pitches[j]);
        }
        YTMUKTVNote *next = found > 0 ? notes + found - 1 : NULL;
        if (end - i < kShortestPart || (isEdge && end - i < kShortestStable && high - low > kSlide)) {
            if (next && next->start == (int32_t)(first + end)) next->start = (int32_t)(first + i);
            else slide = end - i;
        } else {
            notes[found++] = (YTMUKTVNote){(int32_t)(first + i), (int32_t)(first + end + slide), lowest + note + tuning};
            slide = 0;
        }
        end = i;
        note = origin;
    }
    // It only slides
    if (found == 0) notes[found++] = (YTMUKTVNote){(int32_t)first, (int32_t)(first + length), roundf(sorted[values / 2] - tuning) + tuning};
    for (size_t i = 0; i < found / 2; i++) {
        YTMUKTVNote other = notes[i];
        notes[i] = notes[found - 1 - i];
        notes[found - 1 - i] = other;
    }
    free(origins);
    return found;
}

// Quick syllables whose pitch moves all the time are notes too
static void addSyllables(const float *pitches, const float *loudness, const bool *starts, float typical, size_t count, bool *isNote, bool *isStart) {
    for (size_t first = 0; first < count;) {
        size_t end = first;
        float sum = 0;
        while (end < count && !isNote[end] && !isnan(pitches[end]) && (end == first || !starts[end])) sum += loudness[end++];
        bool hasStart = false;
        for (size_t i = first > kNearStart ? first - kNearStart : 0; i <= first + kNearStart && i < count; i++) hasStart |= starts[i];
        if (end - first >= kShortestSyllable && hasStart && sum >= kSyllable * typical * (end - first)) {
            for (size_t i = first; i < end; i++) isNote[i] = true;
            isStart[first] = true;
            if (end < count) isStart[end] = true;
        }
        first = MAX(end, first + 1);
    }
}

size_t YTMUKTVFindNotes(const float *pitches, const float *loudness, const bool *starts, size_t count, YTMUKTVNote *notes) {
    if (count == 0) return 0;
    float tuning = tuningOf(pitches, count), typical = YTMUKTVTypicalLoudness(loudness, count), quiet = 0.14f * typical;
    bool *isNote = malloc(count * sizeof(bool)), *isStart = malloc(count * sizeof(bool));
    float *sorted = malloc(count * sizeof(float)), *contour = malloc(count * sizeof(float));
    size_t found = 0;
    if (isNote && isStart && sorted && contour && follow(pitches, count, isNote, isStart)) {
        for (size_t i = 0; i < count; i++) isStart[i] |= isDip(loudness, count, i) || starts[i];
        addSyllables(pitches, loudness, starts, typical, count, isNote, isStart);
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
            if (values >= kShortestSyllable && sum >= quiet * (last - first)) {
                qsort(sorted, values, sizeof(float), compare);
                memcpy(contour, pitches + first, (last - first) * sizeof(float));
                found += splitNote(contour, last - first, sorted, values, tuning, first, notes + found);
            }
            start = end;
        }
    }
    free(isNote);
    free(isStart);
    free(sorted);
    free(contour);
    return found;
}
