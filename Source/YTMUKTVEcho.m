#import "YTMUKTVEcho.h"
#import <complex.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>

enum { kWindow = YTMUKTVEchoWindow, kStep = YTMUKTVEchoStep, kBins = kWindow / 2 + 1, kTaps = 8, kSolve = 8 };
typedef float complex Value;

static const float kMemory = 0.9985; // For each step, so about 8 seconds
static const float kLeastPower = 0.01; // Of the song, so that no single step counts much more than the others
enum { kMostZeros = 100 };
static const float kLeftover = 2, kLowest = 0.05; // How much more is taken away than what is left of the song, and the most
static const float kRise = 0.02, kFall = 0.06; // For each step, so that it follows the quieter ones

struct YTMUKTVEcho {
    float window[kWindow], overlap[kWindow];
    Value turns[kWindow / 2];
    Value song[kTaps][kBins]; // The last ones, from the newest
    Value matrix[kBins][kTaps][kTaps], vector[kBins][kTaps], filter[kBins][kTaps];
    float power[kBins], echoPower[kBins], leak[kBins];
    size_t count;
};

static void transform(const YTMUKTVEcho *echo, Value *values, bool isInverse) {
    for (size_t i = 1, j = 0; i < kWindow; i++) {
        size_t bit = kWindow / 2;
        for (; j & bit; bit /= 2) j ^= bit;
        j ^= bit;
        if (i >= j) continue;
        Value value = values[i];
        values[i] = values[j];
        values[j] = value;
    }
    for (size_t size = 1; size < kWindow; size *= 2) {
        size_t step = kWindow / 2 / size;
        for (size_t start = 0; start < kWindow; start += 2 * size) {
            for (size_t i = 0; i < size; i++) {
                Value turn = echo->turns[i * step], a = values[start + i], b = values[start + i + size];
                float x = crealf(turn), y = isInverse ? -cimagf(turn) : cimagf(turn), u = crealf(b), v = cimagf(b);
                b = (x * u - y * v) + I * (x * v + y * u);
                values[start + i] = a + b;
                values[start + i + size] = a - b;
            }
        }
    }
}

YTMUKTVEcho *YTMUKTVEchoCreate(void) {
    YTMUKTVEcho *echo = calloc(1, sizeof(YTMUKTVEcho));
    if (!echo) return NULL;
    for (int i = 0; i < kWindow; i++) echo->window[i] = sqrtf(0.5f - 0.5f * cosf(2 * (float)M_PI * i / kWindow));
    for (int i = 0; i < kWindow / 2; i++) echo->turns[i] = cosf(2 * (float)M_PI * i / kWindow) - I * sinf(2 * (float)M_PI * i / kWindow);
    for (int i = 0; i < kBins; i++) echo->leak[i] = 0.1f;
    return echo;
}

void YTMUKTVEchoFree(YTMUKTVEcho *echo) {
    free(echo);
}

void YTMUKTVEchoRestart(YTMUKTVEcho *echo) {
    const float rest = 0.03f;
    memset(echo->song, 0, sizeof(echo->song));
    memset(echo->overlap, 0, sizeof(echo->overlap));
    for (int bin = 0; bin < kBins; bin++) {
        for (int i = 0; i < kTaps; i++) {
            echo->vector[bin][i] *= rest;
            for (int j = 0; j < kTaps; j++) echo->matrix[bin][i][j] *= rest;
        }
    }
}

// The filter that explains most of what was recorded
static void solve(YTMUKTVEcho *echo, int bin) {
    Value lower[kTaps][kTaps], values[kTaps];
    float all = 0;
    for (int i = 0; i < kTaps; i++) all += crealf(echo->matrix[bin][i][i]);
    float more = 1e-3f * all / kTaps + 1e-12f;
    for (int i = 0; i < kTaps; i++) {
        for (int j = 0; j <= i; j++) {
            Value sum = echo->matrix[bin][i][j];
            if (i == j) sum += more;
            for (int k = 0; k < j; k++) sum -= lower[i][k] * conjf(lower[j][k]);
            if (i == j) lower[i][i] = sqrtf(fmaxf(crealf(sum), 1e-3f * more));
            else lower[i][j] = sum / crealf(lower[j][j]);
        }
    }
    for (int i = 0; i < kTaps; i++) {
        Value sum = echo->vector[bin][i];
        for (int k = 0; k < i; k++) sum -= lower[i][k] * values[k];
        values[i] = sum / crealf(lower[i][i]);
    }
    for (int i = kTaps; i-- > 0;) {
        Value sum = values[i];
        for (int k = i + 1; k < kTaps; k++) sum -= conjf(lower[k][i]) * values[k];
        values[i] = sum / crealf(lower[i][i]);
    }
    memcpy(echo->filter[bin], values, sizeof(values));
}

static inline float powerOf(Value value) {
    return crealf(value) * crealf(value) + cimagf(value) * cimagf(value);
}

// Before the recording starts there are only zeros, but every microphone has some noise
static bool isComplete(const float *microphone) {
    int zeros = 0;
    for (int i = 0; i < kWindow; i++) {
        zeros = microphone[i] == 0 ? zeros + 1 : 0;
        if (zeros >= kMostZeros) return false;
    }
    return true;
}

void YTMUKTVEchoRemove(YTMUKTVEcho *echo, const float *microphone, const float *song, float *output) {
    // Both are real, so one transform is enough
    Value values[kWindow], voice[kBins];
    for (int i = 0; i < kWindow; i++) values[i] = echo->window[i] * (microphone[i] + I * song[i]);
    transform(echo, values, false);
    memmove(echo->song[1], echo->song[0], (kTaps - 1) * sizeof(echo->song[0]));
    float power[kBins], echoPower[kBins];
    bool learns = isComplete(microphone); // Otherwise it would learn that nothing is heard, and very surely
    for (int bin = 0; bin < kBins; bin++) {
        Value a = values[bin], b = conjf(values[(kWindow - bin) % kWindow]);
        Value recorded = 0.5f * (a + b);
        echo->song[0][bin] = -0.5f * I * (a - b);

        Value taps[kTaps], heard = 0;
        for (int i = 0; i < kTaps; i++) {
            taps[i] = echo->song[i][bin];
            heard += conjf(echo->filter[bin][i]) * taps[i];
        }
        // At first the filter can be very wrong, but then it isn't quieter without the song
        if (powerOf(recorded - heard) > 2 * powerOf(recorded)) heard = 0;
        voice[bin] = recorded - heard;
        power[bin] = powerOf(voice[bin]);
        echoPower[bin] = powerOf(heard);
        // Where somebody sings, less can be learned about the room
        echo->power[bin] = 0.7f * echo->power[bin] + 0.3f * power[bin];
        float played = 0;
        for (int i = 0; i < kTaps; i++) played += powerOf(taps[i]) / kTaps;
        float weight = 1 / (echo->power[bin] + kLeastPower * played + 1e-6f);
        for (int i = 0; learns && i < kTaps; i++) {
            Value weighted = weight * taps[i];
            echo->vector[bin][i] = kMemory * echo->vector[bin][i] + weighted * conjf(recorded);
            for (int j = 0; j <= i; j++) echo->matrix[bin][i][j] = kMemory * echo->matrix[bin][i][j] + weighted * conjf(taps[j]);
        }
        if (bin % kSolve == echo->count % kSolve) solve(echo, bin);
    }
    echo->count++;

    // Speakers aren't perfect, so a part of the song is still there. How much of it is seen when nobody sings.
    for (int bin = 0; bin < kBins; bin++) {
        float near = 0, heard = 0;
        int values = 0;
        for (int i = bin > 2 ? bin - 2 : 0; i <= bin + 2 && i < kBins; i++) {
            near += power[i];
            heard += echoPower[i];
            values++;
        }
        echo->echoPower[bin] = fmaxf(heard / values, 0.6f * echo->echoPower[bin]);
        float ratio = near / values / (echo->echoPower[bin] + 1e-9f);
        if (echo->echoPower[bin] > 1e-6f) echo->leak[bin] *= ratio < echo->leak[bin] ? 1 - kFall : 1 + kRise;
        echo->leak[bin] = fminf(1, fmaxf(1e-4f, echo->leak[bin]));
        float left = kLeftover * echo->leak[bin] * echo->echoPower[bin];
        voice[bin] *= fmaxf(kLowest, 1 - left / (near / values + 1e-12f));
    }

    for (int i = 0; i < kBins; i++) values[i] = voice[i];
    for (int i = kBins; i < kWindow; i++) values[i] = conjf(voice[kWindow - i]);
    transform(echo, values, true);
    for (int i = 0; i < kWindow; i++) echo->overlap[i] += echo->window[i] * crealf(values[i]) / (2 * kWindow);
    memcpy(output, echo->overlap, kStep * sizeof(float));
    memmove(echo->overlap, echo->overlap + kStep, (kWindow - kStep) * sizeof(float));
    memset(echo->overlap + kWindow - kStep, 0, kStep * sizeof(float));
}
