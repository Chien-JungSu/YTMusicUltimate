#import "YTMUKTVAnalysis.h"
#import <math.h>
#import <stdlib.h>

static const double kMinTempo = 60, kMaxTempo = 200;

void YTMUKTVGetOnsets(const int16_t *samples, size_t frames, float *onsets) {
    // Three bands, otherwise loud voices would cover the drums
    enum { kBands = 3 };
    const float lowFactor = 1 - expf(-2 * (float)M_PI * 180 / YTMUKTVSampleRate), highFactor = 1 - expf(-2 * (float)M_PI * 4000 / YTMUKTVSampleRate);
    float low = 0, middle = 0, previous[kBands] = {0};
    size_t count = frames / YTMUKTVEnvelopeStep;
    for (size_t i = 0; i < count; i++) {
        float energy[kBands] = {0};
        for (size_t frame = i * YTMUKTVEnvelopeStep; frame < (i + 1) * YTMUKTVEnvelopeStep; frame++) {
            float sample = (samples[2 * frame] + samples[2 * frame + 1]) / 65536.0f;
            low += lowFactor * (sample - low);
            middle += highFactor * (sample - middle);
            float bands[kBands] = {low, middle - low, sample - middle};
            for (int band = 0; band < kBands; band++) energy[band] += bands[band] * bands[band];
        }
        float onset = 0;
        for (int band = 0; band < kBands; band++) {
            float value = log1pf(1000 * sqrtf(energy[band] / YTMUKTVEnvelopeStep));
            if (i > 0) onset += fmaxf(0, value - previous[band]);
            previous[band] = value;
        }
        onsets[i] = onset;
    }
}

void YTMUKTVGetLoudness(const int16_t *samples, const int16_t *without, unsigned channels, size_t frames, float *loudness) {
    size_t count = frames / YTMUKTVEnvelopeStep;
    for (size_t i = 0; i < count; i++) {
        float energy = 0;
        for (size_t j = i * YTMUKTVEnvelopeStep * channels; j < (i + 1) * YTMUKTVEnvelopeStep * channels; j++) {
            float sample = (samples[j] - (without ? without[j] : 0)) / 32768.0f;
            energy += sample * sample;
        }
        loudness[i] = sqrtf(energy / (YTMUKTVEnvelopeStep * channels));
    }
}

static int compare(const void *first, const void *second) {
    float a = *(const float *)first, b = *(const float *)second;
    return a < b ? -1 : a > b;
}

float YTMUKTVTypicalLoudness(const float *loudness, size_t count) {
    float *sorted = count > 0 ? malloc(count * sizeof(float)) : NULL;
    if (!sorted) return 0;
    for (size_t i = 0; i < count; i++) sorted[i] = loudness[i];
    qsort(sorted, count, sizeof(float), compare);
    float sum = 0;
    size_t first = count * 7 / 10, last = count - count / 50; // Not claps on the microphone
    for (size_t i = first; i < last; i++) sum += sorted[i];
    free(sorted);
    return last > first ? sum / (last - first) : 0;
}

#pragma mark - Beats

static double valueAt(const float *values, size_t count, double position) {
    if (position < 0 || position + 1 >= count) return 0;
    size_t i = (size_t)position;
    return values[i] + (values[i + 1] - values[i]) * (position - i);
}

// The mean of what is at the beats
static double strengthOfBeats(const float *onsets, size_t count, double interval, double phase) {
    double sum = 0;
    size_t beats = 0;
    for (double position = phase; position + 1 < count; position += interval, beats++) {
        sum += valueAt(onsets, count, position) + 0.5 * (valueAt(onsets, count, position - 1) + valueAt(onsets, count, position + 1));
    }
    return beats > 0 ? sum / beats : 0;
}

static double bestPhase(const float *onsets, size_t count, double interval, double *strength) {
    double best = 0;
    *strength = -1;
    for (double phase = 0; phase < interval; phase += 0.5) {
        double value = strengthOfBeats(onsets, count, interval, phase);
        if (value <= *strength) continue;
        *strength = value;
        best = phase;
    }
    return best;
}

double YTMUKTVFindTempo(const float *onsets, size_t count) {
    float *values = count > 4 * YTMUKTVEnvelopeRate ? malloc(count * sizeof(float)) : NULL;
    if (!values) return 0;
    // Without what is there all the time
    double mean = 0, energy = 0;
    for (size_t i = 0; i < count; i++) mean += onsets[i] / count;
    for (size_t i = 0; i < count; i++) {
        values[i] = onsets[i] - mean;
        energy += values[i] * values[i];
    }
    if (energy <= 1e-6) {
        free(values);
        return 0;
    }

    // How similar it is to itself some beats later
    size_t lags = (size_t)(4 * 60.0 / kMinTempo * YTMUKTVEnvelopeRate) + 2;
    if (lags > count / 2) lags = count / 2;
    float *similarity = calloc(lags, sizeof(float));
    for (size_t lag = 1; similarity && lag < lags; lag++) {
        double sum = 0;
        for (size_t i = 0; i + lag < count; i++) sum += values[i] * values[i + lag];
        similarity[lag] = sum / energy * count / (count - lag);
    }
    double tempo = 0, best = -INFINITY;
    for (double candidate = kMinTempo; similarity && candidate <= kMaxTempo; candidate += 0.5) {
        double interval = 60 * YTMUKTVEnvelopeRate / candidate, sum = 0;
        for (int beats = 1; beats <= 4; beats++) sum += valueAt(similarity, lags, beats * interval) * (beats == 4 ? 1.5 : 1);
        // Twice or half the tempo fits nearly as well, the usual one is meant
        double distance = log2(candidate / 120);
        sum *= exp(-0.5 * distance * distance / (0.7 * 0.7));
        if (sum <= best) continue;
        best = sum;
        tempo = candidate;
    }

    // Exact enough for the beats of a whole minute
    if (tempo > 0) {
        double middle = tempo;
        best = -1;
        for (double candidate = middle - 2; candidate <= middle + 2; candidate += 0.1) {
            double strength;
            bestPhase(values, count, 60 * YTMUKTVEnvelopeRate / candidate, &strength);
            if (strength <= best) continue;
            best = strength;
            tempo = candidate;
        }
        if (fabs(tempo - round(tempo)) < 0.25) tempo = round(tempo);
        tempo = round(tempo * 10) / 10;
    }
    free(similarity);
    free(values);
    return tempo;
}

double YTMUKTVFindBeat(const float *onsets, size_t count, double tempo) {
    if (tempo <= 0) return 0;
    double strength;
    return bestPhase(onsets, count, 60 * YTMUKTVEnvelopeRate / tempo, &strength) / YTMUKTVEnvelopeRate;
}

#pragma mark - Delay

double YTMUKTVFindDelay(const float *first, const float *second, size_t count, double limit) {
    long range = lround(limit * YTMUKTVEnvelopeRate);
    if ((long)count < 4 * range) return NAN;
    // As ratios, the voices don't have to be equally loud
    float *values[2] = {malloc(count * sizeof(float)), malloc(count * sizeof(float))};
    double result = NAN;
    if (values[0] && values[1]) {
        const float *inputs[2] = {first, second};
        double energy[2] = {0};
        for (int voice = 0; voice < 2; voice++) {
            float typical = fmaxf(YTMUKTVTypicalLoudness(inputs[voice], count), 1e-5f);
            double mean = 0;
            for (size_t i = 0; i < count; i++) {
                values[voice][i] = log1pf(8 * fminf(inputs[voice][i] / typical, 2));
                mean += values[voice][i] / count;
            }
            for (size_t i = 0; i < count; i++) {
                values[voice][i] -= mean;
                energy[voice] += values[voice][i] * values[voice][i];
            }
        }
        double best = 0;
        for (long delay = -range; delay <= range; delay++) {
            double sum = 0;
            for (long i = delay < 0 ? -delay : 0; i < (long)count && i + delay < (long)count; i++) sum += values[0][i] * values[1][i + delay];
            sum /= sqrt(energy[0] * energy[1]) + 1e-9;
            if (sum <= best) continue;
            best = sum;
            result = (double)delay / YTMUKTVEnvelopeRate;
        }
        if (best < 0.25) result = NAN; // Something else was sung
    }
    free(values[0]);
    free(values[1]);
    return result;
}

#pragma mark - Latency

void YTMUKTVGetBursts(float *samples, size_t count) {
    static const double times[] = {0.25, 0.39, 0.62, 0.74, 1.03}; // Not even, so that only one delay fits
    for (size_t i = 0; i < count; i++) samples[i] = 0;
    uint32_t random = 1;
    for (size_t burst = 0; burst < sizeof(times) / sizeof(times[0]); burst++) {
        size_t start = (size_t)(times[burst] * YTMUKTVSampleRate);
        for (size_t i = 0; i < YTMUKTVSampleRate / 20 && start + i < count; i++) {
            random = random * 1664525 + 1013904223;
            samples[start + i] = 0.6f * ((random >> 8) / 8388608.0f - 1) * expf(-(float)i / (0.008f * YTMUKTVSampleRate));
        }
    }
}

enum { kBurstStep = 16, kBurstWindow = 14 }; // Frames, and steps

static float *envelopeOf(const float *samples, size_t count) {
    float *envelope = calloc(count + 1, sizeof(float));
    if (!envelope) return NULL;
    for (size_t i = 0; i < count; i++) {
        float energy = 0;
        size_t first = i >= kBurstWindow / 2 ? i - kBurstWindow / 2 : 0, last = i + kBurstWindow / 2 < count ? i + kBurstWindow / 2 : count;
        for (size_t frame = first * kBurstStep; frame < last * kBurstStep; frame++) energy += samples[frame] * samples[frame];
        envelope[i] = sqrtf(energy);
    }
    return envelope;
}

double YTMUKTVFindBursts(const float *samples, size_t count) {
    size_t steps = count / kBurstStep;
    long lowest = -YTMUKTVSampleRate / 5 / kBurstStep, highest = YTMUKTVSampleRate / 2 / kBurstStep;
    float *bursts = malloc((count + 1) * sizeof(float));
    double *sums = calloc(highest - lowest + 1, sizeof(double));
    float *first = NULL, *second = envelopeOf(samples, steps);
    if (bursts) {
        YTMUKTVGetBursts(bursts, count);
        first = envelopeOf(bursts, steps);
    }
    double result = NAN;
    if (first && second && sums) {
        double firstEnergy = 0, secondEnergy = 0;
        for (size_t i = 0; i < steps; i++) {
            firstEnergy += first[i] * first[i];
            secondEnergy += second[i] * second[i];
        }
        long best = lowest;
        for (long delay = lowest; delay <= highest; delay++) {
            double sum = 0;
            for (long i = delay < 0 ? -delay : 0; i < (long)steps && i + delay < (long)steps; i++) sum += first[i] * second[i + delay];
            sums[delay - lowest] = sum;
            if (sum > sums[best - lowest]) best = delay;
        }
        double top = sums[best - lowest];
        if (best > lowest && best < highest && top > 0.5 * sqrt(firstEnergy * secondEnergy)) {
            double before = sums[best - lowest - 1], after = sums[best - lowest + 1], curve = before - 2 * top + after;
            result = kBurstStep * (best + (curve < 0 ? 0.5 * (before - after) / curve : 0));
        }
    }
    free(bursts);
    free(sums);
    free(first);
    free(second);
    return result;
}
