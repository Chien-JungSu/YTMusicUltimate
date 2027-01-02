/* The structure is that of GAME (https://github.com/openvpi/GAME), with this license:

   MIT License

   Copyright (c) 2026 Team OpenVPI

   Permission is hereby granted, free of charge, to any person obtaining a copy
   of this software and associated documentation files (the "Software"), to deal
   in the Software without restriction, including without limitation the rights
   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
   copies of the Software, and to permit persons to whom the Software is
   furnished to do so, subject to the following conditions:

   The above copyright notice and this permission notice shall be included in all
   copies or substantial portions of the Software.

   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
   LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
   SOFTWARE.
*/

#import "YTMUKTVModel.h"
#import "YTMUKTVAnalysis.h"
#import <math.h>
#import <stdlib.h>
#import <string.h>
#if __APPLE__
#import <Accelerate/Accelerate.h>
#endif

enum {
    kSize = 128, kHidden = 4 * kSize, kHeads = 4, kHead = 64, kAll = kHeads * kHead,
    kLayers = 4, kSplitLayers = 8, kSteps = 4, // The more steps, the better the starts of the notes
    kBands = 80, kBins = 1025, kWindow = 2048, kPitches = 257, kCycle = 3, kLanguages = 128, kJapanese = 2,
    kBlock = 64 // Rows at the same time, for the caches
};
static const float kStartShare = 0.2, kNoteShare = 0.2;
static const int kStartRadius = 2, kPitchRadius = 3;

const size_t YTMUKTVModelSize = 12395346;

#pragma mark - Structure

typedef struct {
    const float *weights, *bias;
    int stride;
} Linear;

typedef struct {
    const float *norm, *scale;
    Linear in, out;
} Forward;

// Frames or notes, attention and convolution next to each other
typedef struct {
    Forward first, second;
    const float *attentionNorm, *queryNorm, *keyNorm;
    Linear query, key, value, out;
    const float *convolutionNorm, *middleNorm, *scale;
    Linear convolutionIn, middle, convolutionOut, mergeConvolution, merge;
    int kernel, mergeKernel;
} Stream;

typedef struct {
    const float *window, *bands;
    Linear bandsIn, encoderIn;
    Stream encoder[kLayers];
    const float *encoderNorm;
    Linear encoderOut;

    const float *regions, *languages;
    Linear timeIn, timeOut, splitIn;
    Stream split[kSplitLayers];
    const float *splitNorm;
    Linear splitOut;

    const float *noteRegions, *note;
    Linear notesIn;
    Stream frames[kLayers], notes[kLayers];
    const float *notesNorm;
    Linear notesOut;
} Model;

static const float *take(const float **weights, size_t count) {
    const float *result = *weights;
    *weights += count;
    return result;
}

static Linear takeLinear(const float **weights, int in, int out) {
    Linear linear = {.weights = take(weights, in * out), .stride = out};
    linear.bias = take(weights, out);
    return linear;
}

static Forward takeForward(const float **weights) {
    Forward forward = {.norm = take(weights, kSize)};
    forward.in = takeLinear(weights, kSize, 2 * kHidden);
    forward.out = takeLinear(weights, kHidden, kSize);
    forward.scale = take(weights, kSize);
    return forward;
}

static void takeConvolutions(Stream *stream, const float **weights, int kernel, int mergeKernel) {
    stream->kernel = kernel;
    stream->mergeKernel = mergeKernel;
    stream->convolutionNorm = take(weights, kSize);
    stream->convolutionIn = takeLinear(weights, kSize, 2 * kSize);
    stream->middleNorm = take(weights, kSize);
    stream->middle.weights = take(weights, kSize * kernel);
    stream->middle.bias = take(weights, kSize);
    stream->convolutionOut = takeLinear(weights, kSize, kSize);
    stream->mergeConvolution.weights = take(weights, 2 * kSize * mergeKernel);
    stream->mergeConvolution.bias = take(weights, 2 * kSize);
    stream->merge = takeLinear(weights, 2 * kSize, kSize);
    stream->scale = take(weights, kSize);
    stream->second = takeForward(weights);
}

static Stream takeStream(const float **weights) {
    Stream stream = {.first = takeForward(weights)};
    stream.attentionNorm = take(weights, kSize);
    stream.query = takeLinear(weights, kSize, kAll);
    stream.key = takeLinear(weights, kSize, 2 * kAll);
    stream.value = (Linear){stream.key.weights + kAll, stream.key.bias + kAll, stream.key.stride};
    stream.out = takeLinear(weights, kAll, kSize);
    takeConvolutions(&stream, weights, 31, 31);
    return stream;
}

static Stream takeJointStream(const float **weights, int kernel, int mergeKernel, bool isLast) {
    Stream stream = {.first = takeForward(weights)};
    stream.attentionNorm = take(weights, kSize);
    stream.query = takeLinear(weights, kSize, 3 * kAll);
    stream.key = (Linear){stream.query.weights + kAll, stream.query.bias + kAll, stream.query.stride};
    stream.value = (Linear){stream.key.weights + kAll, stream.key.bias + kAll, stream.query.stride};
    stream.queryNorm = take(weights, kHead);
    stream.keyNorm = take(weights, kHead);
    if (isLast) return stream; // Only the notes come out of it
    stream.out = takeLinear(weights, kAll, kSize);
    takeConvolutions(&stream, weights, kernel, mergeKernel);
    return stream;
}

// In the order of YTMUKTVModelOffsets.h
static Model modelWith(const float *weights) {
    Model model = {.window = take(&weights, kWindow)};
    model.bands = take(&weights, kBands * kBins);
    model.bandsIn = takeLinear(&weights, kBands, kSize);
    model.encoderIn = takeLinear(&weights, kSize, kSize);
    for (int i = 0; i < kLayers; i++) model.encoder[i] = takeStream(&weights);
    model.encoderNorm = take(&weights, kSize);
    model.encoderOut = takeLinear(&weights, kSize, 2 * kSize);

    model.regions = take(&weights, kCycle * kSize);
    model.languages = take(&weights, kLanguages * kSize);
    model.timeIn = takeLinear(&weights, 1, kHidden);
    model.timeOut = takeLinear(&weights, kHidden, kSize);
    model.splitIn = takeLinear(&weights, kSize, kSize);
    for (int i = 0; i < kSplitLayers; i++) model.split[i] = takeStream(&weights);
    model.splitNorm = take(&weights, kSize);
    model.splitOut = takeLinear(&weights, kSize, 1);

    model.noteRegions = take(&weights, kCycle * kSize);
    model.note = take(&weights, kSize);
    model.notesIn = takeLinear(&weights, kSize, kSize);
    for (int i = 0; i < kLayers; i++) {
        model.frames[i] = takeJointStream(&weights, 31, 31, i == kLayers - 1);
        model.notes[i] = takeJointStream(&weights, 7, 5, false);
    }
    model.notesNorm = take(&weights, kSize);
    model.notesOut = takeLinear(&weights, kSize, kPitches);
    return model;
}

#pragma mark - Operations

// All matrices have their rows after each other
static void multiply(int rows, int inner, int columns, const float *a, int aStride, const float *b, int bStride, bool isTransposed, float *c, int cStride) {
#if __APPLE__
    cblas_sgemm(CblasRowMajor, CblasNoTrans, isTransposed ? CblasTrans : CblasNoTrans, rows, columns, inner, 1, a, aStride, b, bStride, 0, c, cStride);
#else
    // Only for tests
    #pragma clang fp reassociate(on) contract(fast)
    for (int row = 0; row < rows; row++) {
        float *result = c + row * cStride;
        const float *values = a + row * aStride;
        if (isTransposed) {
            for (int column = 0; column < columns; column++) {
                float sum = 0;
                for (int i = 0; i < inner; i++) sum += values[i] * b[column * bStride + i];
                result[column] = sum;
            }
        } else {
            memset(result, 0, columns * sizeof(float));
            for (int i = 0; i < inner; i++) for (int column = 0; column < columns; column++) result[column] += values[i] * b[i * bStride + column];
        }
    }
#endif
}

static void apply(Linear linear, const float *input, int rows, int in, int out, bool isTransposed, float *output) {
    multiply(rows, in, out, input, in, linear.weights, isTransposed ? in : linear.stride, isTransposed, output, out);
    for (int row = 0; row < rows; row++) for (int i = 0; i < out; i++) output[row * out + i] += linear.bias[i];
}

static void normalize(const float *input, int rows, int size, int stride, const float *weights, float *output) {
    #pragma clang fp reassociate(on)
    for (int row = 0; row < rows; row++) {
        const float *values = input + row * stride;
        float *result = output + row * stride, sum = 0;
        for (int i = 0; i < size; i++) sum += values[i] * values[i];
        float factor = 1 / sqrtf(sum / size + 1e-6f);
        for (int i = 0; i < size; i++) result[i] = values[i] * factor * weights[i];
    }
}

// x * (1 + erf(x / sqrt(2))) / 2 with 7.1.28 of Abramowitz and Stegun, which can be computed for several at once
static void activate(float *values, int count) {
    #pragma clang fp contract(fast)
    for (int i = 0; i < count; i++) {
        float x = values[i], z = fabsf(x) * 0.70710678f;
        float power = 1 + z * (0.0705230784f + z * (0.0422820123f + z * (0.0092705272f + z * (0.0001520143f + z * (0.0002765672f + z * 0.0000430638f)))));
        power *= power;
        power *= power;
        power *= power;
        power *= power;
        float rest = 0.5f / power; // Of the smaller side
        values[i] = x * (x > 0 ? 1 - rest : rest);
    }
}

static float exponential(float x) {
    x = x < -87 ? -87 : x;
    float n = floorf(x * 1.44269504f + 0.5f);
    float r = x - n * 0.693359375f + n * 2.12194440e-4f;
    float value = 1 + r + r * r * (5.0000001201e-1f + r * (1.6666665459e-1f + r * (4.1665795894e-2f + r * (8.3334519073e-3f + r * (1.3981999507e-3f + r * 1.9875691500e-4f)))));
    union { int32_t bits; float value; } scale = {.bits = ((int32_t)n + 127) << 23};
    return value * scale.value;
}

static void softmax(float *values, int count) {
    #pragma clang fp reassociate(on) contract(fast)
    float highest = -INFINITY, sum = 0;
    for (int i = 0; i < count; i++) highest = values[i] > highest ? values[i] : highest;
    for (int i = 0; i < count; i++) {
        values[i] = exponential(values[i] - highest);
        sum += values[i];
    }
    float factor = 1 / sum;
    for (int i = 0; i < count; i++) values[i] *= factor;
}

// Each column by itself, in place
static bool convolve(float *values, int rows, int columns, const float *weights, const float *bias, int kernel, bool adds) {
    #pragma clang fp contract(fast)
    int side = kernel / 2;
    float *padded = calloc((size_t)(rows + 2 * side) * columns, sizeof(float)), *turned = malloc(kernel * columns * sizeof(float));
    if (padded && turned) {
        memcpy(padded + side * columns, values, (size_t)rows * columns * sizeof(float));
        for (int i = 0; i < kernel; i++) for (int column = 0; column < columns; column++) turned[i * columns + column] = weights[column * kernel + i];
        for (int row = 0; row < rows; row++) {
            float *result = values + row * columns;
            if (!adds) memset(result, 0, columns * sizeof(float));
            for (int column = 0; column < columns; column++) result[column] += bias[column];
            for (int i = 0; i < kernel; i++) {
                const float *input = padded + (row + i) * columns, *factors = turned + i * columns;
                for (int column = 0; column < columns; column++) result[column] += input[column] * factors[column];
            }
        }
    }
    bool isOK = padded && turned;
    free(padded);
    free(turned);
    return isOK;
}

#pragma mark - Layers

static bool addForward(const Forward *forward, float factor, float *values, int rows) {
    float *memory = malloc(kBlock * (2 * kSize + 2 * kHidden) * sizeof(float));
    if (!memory) return false;
    float *input = memory, *output = input + kBlock * kSize, *hidden = output + kBlock * kSize;
    for (int first = 0; first < rows; first += kBlock) {
        int count = rows - first < kBlock ? rows - first : kBlock;
        float *block = values + first * kSize;
        normalize(block, count, kSize, kSize, forward->norm, input);
        apply(forward->in, input, count, kSize, 2 * kHidden, false, hidden);
        for (int row = 0; row < count; row++) {
            float *gate = hidden + row * 2 * kHidden, *result = hidden + row * kHidden;
            activate(gate, kHidden);
            for (int i = 0; i < kHidden; i++) result[i] = gate[i] * gate[kHidden + i];
        }
        apply(forward->out, hidden, count, kHidden, kSize, false, output);
        for (int row = 0; row < count; row++) for (int i = 0; i < kSize; i++) block[row * kSize + i] += factor * forward->scale[i] * output[row * kSize + i];
    }
    free(memory);
    return true;
}

// What attention needs, kAll for each row
typedef struct {
    float *memory, *queries, *keys, *values, *output;
} Attention;

static bool startAttention(Attention *attention, const Stream *stream, const float *values, int rows, const float *turns) {
    size_t size = (size_t)rows * kAll;
    attention->memory = malloc((4 * size + (size_t)rows * kSize) * sizeof(float));
    if (!attention->memory) return false;
    attention->queries = attention->memory;
    attention->keys = attention->queries + size;
    attention->values = attention->keys + size;
    attention->output = attention->values + size;
    float *input = attention->output + size;
    normalize(values, rows, kSize, kSize, stream->attentionNorm, input);
    apply(stream->query, input, rows, kSize, kAll, false, attention->queries);
    apply(stream->key, input, rows, kSize, kAll, false, attention->keys);
    apply(stream->value, input, rows, kSize, kAll, false, attention->values);
    for (int head = 0; head < kHeads; head++) {
        if (stream->queryNorm) normalize(attention->queries + head * kHead, rows, kHead, kAll, stream->queryNorm, attention->queries + head * kHead);
        if (stream->keyNorm) normalize(attention->keys + head * kHead, rows, kHead, kAll, stream->keyNorm, attention->keys + head * kHead);
    }
    // Positions turn pairs of values
    float *both[2] = {attention->queries, attention->keys};
    for (int which = 0; which < 2; which++) {
        for (int row = 0; row < rows; row++) {
            const float *cosines = turns + row * kHead, *sines = cosines + kHead / 2;
            for (int head = 0; head < kHeads; head++) {
                float *pairs = both[which] + row * kAll + head * kHead;
                for (int i = 0; i < kHead / 2; i++) {
                    float x = pairs[2 * i], y = pairs[2 * i + 1];
                    pairs[2 * i] = x * cosines[i] - y * sines[i];
                    pairs[2 * i + 1] = x * sines[i] + y * cosines[i];
                }
            }
        }
    }
    return true;
}

static void scale(float *values, int count) {
    const float factor = 0.125f; // 1 / sqrt(kHead)
    for (int i = 0; i < count; i++) values[i] *= factor;
}

// Each row looks at all rows, and at one more: that of its region, if there are any
static bool attend(Attention *attention, int rows, const Attention *others, const int *regions) {
    float *scores = malloc((size_t)kBlock * (rows + 1) * sizeof(float));
    if (!scores) return false;
    for (int head = 0; head < kHeads; head++) {
        const float *queries = attention->queries + head * kHead, *keys = attention->keys + head * kHead, *values = attention->values + head * kHead;
        for (int first = 0; first < rows; first += kBlock) {
            int count = rows - first < kBlock ? rows - first : kBlock;
            float *output = attention->output + first * kAll + head * kHead;
            multiply(count, kHead, rows, queries + first * kAll, kAll, keys, kAll, true, scores, rows + 1);
            for (int row = 0; row < count; row++) {
                float *line = scores + row * (rows + 1);
                if (others) {
                    const float *query = queries + (first + row) * kAll, *key = others->keys + regions[first + row] * kAll + head * kHead;
                    line[rows] = 0;
                    for (int i = 0; i < kHead; i++) line[rows] += query[i] * key[i];
                }
                scale(line, rows + (others != NULL));
                softmax(line, rows + (others != NULL));
            }
            multiply(count, rows, kHead, scores, rows + 1, values, kAll, false, output, kAll);
            for (int row = 0; others && row < count; row++) {
                const float *value = others->values + regions[first + row] * kAll + head * kHead;
                for (int i = 0; i < kHead; i++) output[row * kAll + i] += scores[row * (rows + 1) + rows] * value[i];
            }
        }
    }
    free(scores);
    return true;
}

// Each note looks at all notes, and at its own frames
static bool attendNotes(Attention *notes, int count, const Attention *frames, const int *starts) {
    float *scores = malloc((size_t)(count + starts[count]) * sizeof(float));
    if (!scores) return false;
    for (int head = 0; head < kHeads; head++) {
        for (int note = 0; note < count; note++) {
            const float *query = notes->queries + note * kAll + head * kHead;
            float *output = notes->output + note * kAll + head * kHead, own[kHead];
            int first = starts[note] * kAll + head * kHead, length = starts[note + 1] - starts[note];
            multiply(1, kHead, count, query, kAll, notes->keys + head * kHead, kAll, true, scores, count);
            multiply(1, kHead, length, query, kAll, frames->keys + first, kAll, true, scores + count, length);
            scale(scores, count + length);
            softmax(scores, count + length);
            multiply(1, count, kHead, scores, count, notes->values + head * kHead, kAll, false, output, kAll);
            multiply(1, length, kHead, scores + count, length, frames->values + first, kAll, false, own, kHead);
            for (int i = 0; i < kHead; i++) output[i] += own[i];
        }
    }
    free(scores);
    return true;
}

// With the result of the attention, which is released
static bool addMerged(const Stream *stream, Attention *attention, float *values, int rows) {
    size_t size = (size_t)rows * kSize;
    float *memory = malloc(6 * size * sizeof(float));
    if (!memory) {
        free(attention->memory);
        return false;
    }
    float *input = memory, *merged = memory + size, *wide = merged + 2 * size, *result = wide + 2 * size;
    apply(stream->out, attention->output, rows, kAll, kSize, false, result);
    free(attention->memory);
    for (int row = 0; row < rows; row++) memcpy(merged + row * 2 * kSize, result + row * kSize, kSize * sizeof(float));

    normalize(values, rows, kSize, kSize, stream->convolutionNorm, input);
    apply(stream->convolutionIn, input, rows, kSize, 2 * kSize, true, wide);
    activate(wide, rows * 2 * kSize);
    for (int row = 0; row < rows; row++) memcpy(input + row * kSize, wide + row * 2 * kSize + kSize, kSize * sizeof(float));
    normalize(input, rows, kSize, kSize, stream->middleNorm, input);
    bool isOK = convolve(input, rows, kSize, stream->middle.weights, stream->middle.bias, stream->kernel, false);
    activate(input, rows * kSize);
    for (int row = 0; row < rows; row++) for (int i = 0; i < kSize; i++) input[row * kSize + i] *= wide[row * 2 * kSize + i];
    apply(stream->convolutionOut, input, rows, kSize, kSize, true, result);
    for (int row = 0; row < rows; row++) memcpy(merged + row * 2 * kSize + kSize, result + row * kSize, kSize * sizeof(float));

    isOK = isOK && convolve(merged, rows, 2 * kSize, stream->mergeConvolution.weights, stream->mergeConvolution.bias, stream->mergeKernel, true);
    apply(stream->merge, merged, rows, 2 * kSize, kSize, false, result);
    for (int row = 0; row < rows; row++) for (int i = 0; i < kSize; i++) values[row * kSize + i] += stream->scale[i] * result[row * kSize + i];
    free(memory);
    return isOK;
}

static bool runStream(const Stream *stream, float *values, int rows, const float *turns) {
    Attention attention;
    if (!addForward(&stream->first, 0.5, values, rows) || !startAttention(&attention, stream, values, rows, turns)) return false;
    if (!attend(&attention, rows, NULL, NULL)) {
        free(attention.memory);
        return false;
    }
    return addMerged(stream, &attention, values, rows) && addForward(&stream->second, 0.5, values, rows);
}

static bool runJoint(const Stream *stream, const Stream *noteStream, float *values, int rows, const float *turns, float *notes, int count, const float *noteTurns, const int *regions, const int *starts) {
    if (!addForward(&stream->first, 1, values, rows) || !addForward(&noteStream->first, 1, notes, count)) return false;
    Attention attention = {0}, noteAttention = {0};
    bool isLast = stream->out.weights == NULL;
    bool isOK = startAttention(&attention, stream, values, rows, turns) && startAttention(&noteAttention, noteStream, notes, count, noteTurns);
    isOK = isOK && attendNotes(&noteAttention, count, &attention, starts) && (isLast || attend(&attention, rows, &noteAttention, regions));
    if (!isOK) {
        free(attention.memory);
        free(noteAttention.memory);
        return false;
    }
    if (isLast) free(attention.memory);
    else isOK = addMerged(stream, &attention, values, rows);
    isOK = addMerged(noteStream, &noteAttention, notes, count) && isOK;
    return isOK && (isLast || addForward(&stream->second, 1, values, rows)) && addForward(&noteStream->second, 1, notes, count);
}

#pragma mark - Input

void YTMUKTVModelTransform(float *real, float *imaginary, int size) {
    for (int i = 1, j = 0; i < size; i++) {
        int bit = size / 2;
        for (; j & bit; bit /= 2) j ^= bit;
        j ^= bit;
        if (i >= j) continue;
        float value = real[i];
        real[i] = real[j];
        real[j] = value;
        value = imaginary[i];
        imaginary[i] = imaginary[j];
        imaginary[j] = value;
    }
    for (int length = 2; length <= size; length *= 2) {
        for (int i = 0; i < length / 2; i++) {
            float cosine = cosf(2 * (float)M_PI * i / length), sine = -sinf(2 * (float)M_PI * i / length);
            for (int first = i; first < size; first += length) {
                int second = first + length / 2;
                float x = real[second] * cosine - imaginary[second] * sine, y = real[second] * sine + imaginary[second] * cosine;
                real[second] = real[first] - x;
                imaginary[second] = imaginary[first] - y;
                real[first] += x;
                imaginary[first] += y;
            }
        }
    }
}

// How loud each band is
static bool getBands(const Model *model, const float *samples, int count, float *bands) {
    float *memory = malloc((2 * kWindow + 2 * kBins + 2 * kBands) * sizeof(float));
    if (!memory) return false;
    float *real = memory, *imaginary = real + kWindow, *first = imaginary + kWindow, *second = first + kBins, *result = second + kBins;
    long length = (long)count * YTMUKTVEnvelopeStep;
    // Two at the same time, as the real and the imaginary part
    for (int row = 0; row < count; row += 2) {
        for (int i = 0; i < kWindow; i++) {
            long index = (long)row * YTMUKTVEnvelopeStep - (kWindow - YTMUKTVEnvelopeStep) / 2 + i, next = index + YTMUKTVEnvelopeStep;
            index = labs(index);
            next = labs(next);
            if (index >= length) index = 2 * (length - 1) - index;
            if (next >= length) next = 2 * (length - 1) - next;
            real[i] = samples[index] * model->window[i];
            imaginary[i] = row + 1 < count ? samples[next] * model->window[i] : 0;
        }
        YTMUKTVModelTransform(real, imaginary, kWindow);
        for (int i = 0; i < kBins; i++) {
            int other = (kWindow - i) % kWindow;
            first[i] = 0.5f * hypotf(real[i] + real[other], imaginary[i] - imaginary[other]);
            second[i] = 0.5f * hypotf(imaginary[i] + imaginary[other], real[i] - real[other]);
        }
        multiply(2, kBins, kBands, first, kBins, model->bands, kBins, true, result, kBands);
        for (int i = 0; i < 2 * kBands && (row + i / kBands) < count; i++) bands[row * kBands + i] = logf(fmaxf(result[i], 1e-5f));
    }
    free(memory);
    return true;
}

// Cosines and sines for each row, of one position or two
static void getTurns(const int *positions, const int *others, int rows, float *turns) {
    int half = kHead / 2, count = others ? half / 2 : half;
    float speeds[kHead / 2];
    for (int i = 0; i < count; i++) speeds[i] = powf(10000, -(float)i / count);
    for (int row = 0; row < rows; row++) {
        for (int i = 0; i < half; i++) {
            float angle = (i < count ? positions[row] : others[row]) * speeds[i % count];
            turns[row * kHead + i] = cosf(angle);
            turns[row * kHead + half + i] = sinf(angle);
        }
    }
}

#pragma mark - Notes

static float shareOf(float value) {
    return 1 / (1 + expf(-value));
}

// Where notes start, all of them again and again with some of the ones that were found before
static bool findStarts(const Model *model, const float *input, int rows, const float *turns, bool (^isCancelled)(void), bool *starts) {
    size_t size = (size_t)rows * kSize;
    float *memory = malloc((2 * size + rows + kHidden) * sizeof(float));
    if (!memory) return false;
    float *mixed = memory, *values = mixed + size, *shares = values + size, *hidden = shares + rows;
    uint32_t random = 2463534242;
    bool isOK = true;
    memset(starts, 0, rows * sizeof(bool));
    for (int step = 0; step < kSteps && isOK; step++) {
        float time = (float)step / kSteps, removed = (1 + cosf(time * (float)M_PI)) / 2;
        float timeValues[kSize];
        for (int i = 0; i < kHidden; i++) hidden[i] = time * model->timeIn.weights[i] + model->timeIn.bias[i];
        activate(hidden, kHidden);
        apply(model->timeOut, hidden, 1, kHidden, kSize, false, timeValues);
        for (int row = 0, region = 1; row < rows; row++) {
            if (starts[row]) {
                // The same for the same song
                random ^= random << 13;
                random ^= random >> 17;
                random ^= random << 5;
                if (random / 4294967296.0f <= 1 - removed) region++;
            }
            const float *regionValues = model->regions + region % kCycle * kSize, *language = model->languages + kJapanese * kSize;
            for (int i = 0; i < kSize; i++) mixed[row * kSize + i] = input[row * kSize + i] + regionValues[i] + timeValues[i] + language[i];
        }
        apply(model->splitIn, mixed, rows, kSize, kSize, false, values);
        for (int i = 0; i < kSplitLayers && isOK; i++) isOK = !isCancelled() && runStream(&model->split[i], values, rows, turns);
        normalize(values, rows, kSize, kSize, model->splitNorm, values);
        apply(model->splitOut, values, rows, kSize, 1, false, shares);
        for (int row = 0; row < rows; row++) shares[row] = shareOf(shares[row]);
        for (int row = 0; row < rows; row++) {
            starts[row] = shares[row] >= kStartShare && row >= kStartRadius && row + kStartRadius < rows;
            for (int i = 1; i <= kStartRadius && starts[row]; i++) starts[row] = shares[row - i] < shares[row] && shares[row + i] <= shares[row];
        }
    }
    free(memory);
    return isOK;
}

static float shareAround(const float *shares, float pitch) {
    float result = 0;
    int middle = (int)lroundf(2 * pitch);
    for (int i = middle - 2; i <= middle + 2; i++) if (i >= 0 && i < kPitches) result = fmaxf(result, shares[i]);
    return result;
}

static long findNotes(const Model *model, float *input, int rows, const bool *isStart, bool (^isCancelled)(void), YTMUKTVModelNote *result) {
    int count = 1;
    for (int row = 0; row < rows; row++) count += isStart[row];
    size_t integers = 3 * (size_t)rows + 3 * (size_t)count + 1, floats = (size_t)rows * (kSize + kHead) + (size_t)count * (kSize + kHead + kPitches);
    int *regions = malloc(integers * sizeof(int));
    float *values = malloc(floats * sizeof(float));
    long found = -1;
    if (regions && values) {
        int *positions = regions + rows, *locals = positions + rows, *starts = locals + rows, *notePositions = starts + count + 1, *zeros = notePositions + count;
        float *turns = values + rows * kSize, *notes = turns + rows * kHead, *noteTurns = notes + count * kSize, *shares = noteTurns + count * kHead;
        starts[0] = 0;
        starts[count] = rows;
        for (int row = 0, region = 0; row < rows; row++) {
            if (isStart[row]) starts[++region] = row;
            regions[row] = region;
            positions[row] = row;
            locals[row] = row - starts[region] + 1;
            const float *regionValues = model->noteRegions + (region + 1) % kCycle * kSize;
            for (int i = 0; i < kSize; i++) input[row * kSize + i] += regionValues[i];
        }
        for (int i = 0; i < count; i++) {
            notePositions[i] = i;
            zeros[i] = 0;
            memcpy(notes + i * kSize, model->note, kSize * sizeof(float));
        }
        getTurns(positions, locals, rows, turns);
        getTurns(notePositions, zeros, count, noteTurns);
        apply(model->notesIn, input, rows, kSize, kSize, false, values);
        bool isOK = true;
        for (int i = 0; i < kLayers && isOK; i++) isOK = !isCancelled() && runJoint(&model->frames[i], &model->notes[i], values, rows, turns, notes, count, noteTurns, regions, starts);
        normalize(notes, count, kSize, kSize, model->notesNorm, notes);
        apply(model->notesOut, notes, count, kSize, kPitches, false, shares);
        if (isOK) found = 0;
        for (int note = 0; note < count && isOK; note++) {
            float *line = shares + note * kPitches;
            int best = 0;
            for (int i = 0; i < kPitches; i++) {
                line[i] = shareOf(line[i]);
                if (line[i] > line[best]) best = i;
            }
            if (line[best] < kNoteShare) continue; // Nobody sings
            float sum = 0, weight = 0;
            for (int i = best - kPitchRadius; i <= best + kPitchRadius; i++) {
                if (i < 0 || i >= kPitches) continue;
                sum += line[i] * i / 2;
                weight += line[i];
            }
            float pitch = sum / (weight + 1e-8f);
            result[found++] = (YTMUKTVModelNote){.start = starts[note], .end = starts[note + 1], .pitch = pitch, .shares = {shareAround(line, pitch - 12), line[best], shareAround(line, pitch + 12)}};
        }
    }
    free(regions);
    free(values);
    return found;
}

#pragma mark - Octaves

// The network often thinks that falsetto is an octave lower, and is sure of that. But then every other overtone is missing.
enum { kStep = 4, kSide = 24, kLooked = 1024, kSpectrum = 4096, kOvertones = 7, kMostLooks = 15 };
static const float kHighestDoubtful = 76;

static int compare(const void *first, const void *second) {
    float a = *(const float *)first, b = *(const float *)second;
    return a < b ? -1 : a > b;
}

static float medianOf(float *values, int count) {
    qsort(values, count, sizeof(float), compare);
    return count % 2 ? values[count / 2] : (values[count / 2 - 1] + values[count / 2]) / 2;
}

static float amplitudeAt(const float *spectrum, float bin) {
    int middle = (int)lroundf(bin);
    float highest = 1e-9f;
    for (int i = middle - 3; i <= middle + 3; i++) if (i >= 0 && i < kSpectrum / 2) highest = fmaxf(highest, spectrum[i]);
    return highest;
}

static void findOvertones(YTMUKTVModelNote *found, const float *samples, long length) {
    YTMUKTVModelNote note = *found;
    found->odd = found->lowest = 0;
    if (note.pitch > kHighestDoubtful) return;
    float *memory = malloc(3 * kSpectrum * sizeof(float));
    if (!memory) return;
    float *real = memory, *imaginary = real + kSpectrum, *spectrum = imaginary + kSpectrum;
    float filter[2 * kSide + 1], sum = 0;
    for (int i = -kSide; i <= kSide; i++) {
        float x = (float)M_PI * i / kStep;
        filter[i + kSide] = (i == 0 ? 1 : sinf(x) / x) * (0.5f + 0.5f * cosf((float)M_PI * i / (kSide + 1)));
        sum += filter[i + kSide];
    }
    float first = note.start + 0.2f * (note.end - note.start), last = note.end - 0.15f * (note.end - note.start);
    int looks = (int)ceilf((last - first) / 2);
    looks = looks < 1 ? 1 : looks > kMostLooks ? kMostLooks : looks;
    float levels[3][kMostLooks], above[kMostLooks];
    float lowest = 440 * exp2f((note.pitch - 69) / 12) * kSpectrum * kStep / YTMUKTVSampleRate; // Its frequency as a value of the spectrum
    for (int look = 0; look < looks; look++) {
        long middle = (long)((first + look * (last - first) / looks) * YTMUKTVEnvelopeStep);
        memset(memory, 0, 2 * kSpectrum * sizeof(float));
        for (int i = 0; i < kLooked; i++) {
            long center = middle + (i - kLooked / 2) * kStep;
            if (center < kSide || center + kSide >= length) continue;
            float value = 0;
            for (int j = 0; j <= 2 * kSide; j++) value += filter[j] * samples[center - kSide + j];
            real[i] = value / sum * (0.5f - 0.5f * cosf(2 * (float)M_PI * i / (kLooked - 1)));
        }
        YTMUKTVModelTransform(real, imaginary, kSpectrum);
        for (int i = 0; i < kSpectrum / 2; i++) spectrum[i] = hypotf(real[i], imaginary[i]);
        // As exactly as an octave higher would be
        float base = lowest, loudest = -1;
        for (int i = -10; i <= 10; i++) {
            float bin = lowest * exp2f(i * 0.07f / 12), loudness = 0;
            for (int overtone = 2; overtone <= 6; overtone += 2) loudness += spectrum[(int)lroundf(bin * overtone) % (kSpectrum / 2)];
            if (loudness <= loudest) continue;
            loudest = loudness;
            base = bin;
        }
        float decibels[kOvertones + 1];
        for (int i = 1; i <= kOvertones; i++) decibels[i] = 20 * log10f(amplitudeAt(spectrum, i * base));
        levels[0][look] = decibels[1] - decibels[2];
        levels[1][look] = decibels[3] - (decibels[2] + decibels[4]) / 2;
        levels[2][look] = decibels[5] - (decibels[4] + decibels[6]) / 2;
        above[look] = INFINITY;
        for (int i = 2; i <= kOvertones; i++) above[look] = fminf(above[look], decibels[1] - decibels[i]);
    }
    free(memory);
    found->lowest = medianOf(above, looks);
    // The first one is also quiet for open vowels
    found->odd = 0.25f * fmaxf(medianOf(levels[0], looks), -12) + 0.5f * fmaxf(medianOf(levels[1], looks), -25) + 0.25f * fmaxf(medianOf(levels[2], looks), -20);
}

#pragma mark - Singers in the background

// They are usually heard from both sides, and the one of the melody from the middle
static float widthOf(YTMUKTVModelNote note, const float *samples, const float *sides, long length) {
    enum { kSize = 4096, kHarmonics = 12, kDistance = 2 }; // Frames, and values between the looks
    static const float kNarrowest = -90;
    float *real = malloc(2 * kSize * sizeof(float)), *imaginary = real + kSize;
    if (!real) return kNarrowest;
    float first = note.start + 0.15f * (note.end - note.start), last = note.end - 0.1f * (note.end - note.start);
    float bin = 440 * exp2f((note.pitch - 69) / 12) * kSize / YTMUKTVSampleRate;
    double middle = 0, side = 0;
    for (float value = first; value <= last; value += kDistance) {
        long start = (long)(value * YTMUKTVEnvelopeStep) - kSize / 2;
        for (int i = 0; i < kSize; i++) {
            bool isInside = start + i >= 0 && start + i < length;
            float weight = 0.5f - 0.5f * cosf(2 * (float)M_PI * i / (kSize - 1));
            real[i] = isInside ? weight * samples[start + i] : 0;
            imaginary[i] = isInside ? weight * sides[start + i] : 0;
        }
        YTMUKTVModelTransform(real, imaginary, kSize);
        for (int harmonic = 1, former = 0; harmonic <= kHarmonics; harmonic++) {
            int center = (int)lroundf(harmonic * bin);
            for (int i = center - 1 > former ? center - 1 : former + 1; i <= center + 1 && i < kSize / 2; i++) {
                float a = real[i], b = real[kSize - i], c = imaginary[i], d = imaginary[kSize - i];
                middle += (a + b) * (a + b) + (c - d) * (c - d);
                side += (c + d) * (c + d) + (a - b) * (a - b);
                former = i;
            }
        }
    }
    free(real);
    return middle > 0 ? fmaxf(kNarrowest, 10 * log10f(side / middle + 1e-9f)) : kNarrowest;
}

typedef struct {
    float width, length;
} Width;

static int compareWidths(const void *first, const void *second) {
    float a = ((const Width *)first)->width, b = ((const Width *)second)->width;
    return a < b ? -1 : a > b;
}

// Compared with the notes around it, because all of a song or a chorus can be wide too
static void findBackground(const YTMUKTVModelNote *found, size_t count, bool *isBackground) {
    static const int32_t kAround = 800, kNear = 35; // Values
    static const size_t kLeastOfLine = 3;
    static const float kWider = 7, kWide = -6, kWiderNear = 8, kWideNear = -13; // dB, and less if one next to it is
    Width *widths = malloc(count * sizeof(*widths));
    float *usual = malloc(count * sizeof(float));
    memset(isBackground, 0, count * sizeof(bool));
    for (size_t i = 0; i < count && widths && usual; i++) {
        size_t near = 0;
        float total = 0, sum = 0;
        for (size_t j = 0; j < count; j++) {
            if (abs(found[j].start + found[j].end - found[i].start - found[i].end) > 2 * kAround) continue;
            widths[near++] = (Width){found[j].width, found[j].end - found[j].start};
            total += found[j].end - found[j].start;
        }
        qsort(widths, near, sizeof(*widths), compareWidths);
        size_t middle = 0;
        while (middle + 1 < near && (sum += widths[middle].length) < total / 2) middle++;
        usual[i] = widths[middle].width;
        isBackground[i] = found[i].width > kWide && found[i].width > usual[i] + kWider;
    }
    for (bool hasMore = widths && usual; hasMore;) {
        hasMore = false;
        for (size_t i = 0; i < count; i++) {
            if (isBackground[i] || found[i].width <= kWideNear || found[i].width <= usual[i] + kWiderNear) continue;
            bool isNear = i > 0 && isBackground[i - 1] && found[i].start - found[i - 1].end < kNear;
            isNear |= i + 1 < count && isBackground[i + 1] && found[i + 1].start - found[i].end < kNear;
            isBackground[i] = isNear;
            hasMore |= isNear;
        }
    }
    // Several in a row are a line of their own, that is also in the lyrics
    for (size_t first = 0, end; first < count; first = end) {
        end = first + 1;
        if (!isBackground[first]) continue;
        while (end < count && isBackground[end] && found[end].start - found[end - 1].end < kNear) end++;
        if (end - first >= kLeastOfLine) memset(isBackground + first, 0, (end - first) * sizeof(bool));
    }
    free(widths);
    free(usual);
}

long YTMUKTVModelRun(const float *weights, const float *samples, const float *sides, size_t count, bool (^isCancelled)(void), YTMUKTVModelNote *notes) {
    int rows = (int)count;
    if (rows < 8) return 0;
    Model model = modelWith(weights);
    size_t size = (size_t)rows * kSize;
    float *memory = malloc((5 * size + (size_t)rows * kHead) * sizeof(float));
    int *positions = malloc(rows * sizeof(int));
    bool *starts = malloc(rows * sizeof(bool));
    long result = -1;
    if (memory && positions && starts) {
        // The bands need less space than what they become
        float *values = memory, *both = values + size, *forStarts = both + 2 * size, *forNotes = forStarts + size, *turns = forNotes + size;
        for (int row = 0; row < rows; row++) positions[row] = row;
        getTurns(positions, NULL, rows, turns);
        bool isOK = getBands(&model, samples, rows, both);
        apply(model.bandsIn, both, rows, kBands, kSize, false, forStarts);
        apply(model.encoderIn, forStarts, rows, kSize, kSize, false, values);
        for (int i = 0; i < kLayers && isOK; i++) isOK = !isCancelled() && runStream(&model.encoder[i], values, rows, turns);
        normalize(values, rows, kSize, kSize, model.encoderNorm, values);
        apply(model.encoderOut, values, rows, kSize, 2 * kSize, false, both);
        for (int row = 0; row < rows; row++) {
            memcpy(forStarts + row * kSize, both + 2 * row * kSize, kSize * sizeof(float));
            memcpy(forNotes + row * kSize, both + (2 * row + 1) * kSize, kSize * sizeof(float));
        }
        if (isOK && findStarts(&model, forStarts, rows, turns, isCancelled, starts)) result = findNotes(&model, forNotes, rows, starts, isCancelled, notes);
    }
    free(memory);
    free(positions);
    free(starts);
    for (long i = 0; i < result; i++) {
        findOvertones(notes + i, samples, (long)rows * YTMUKTVEnvelopeStep);
        notes[i].width = widthOf(notes[i], samples, sides, (long)rows * YTMUKTVEnvelopeStep);
    }
    return result;
}

#pragma mark - Song

size_t YTMUKTVModelSplit(const float *loudness, size_t count, size_t *starts) {
    enum { kShortest = 800, kRange = 800, kSide = 15 };
    size_t parts = 0;
    starts[0] = 0;
    while (count - starts[parts] > kShortest + kRange) {
        // Where it is quiet
        size_t best = 0;
        float lowest = INFINITY;
        for (size_t i = starts[parts] + kShortest; i < starts[parts] + kShortest + kRange; i++) {
            float sum = 0;
            for (size_t j = i - kSide; j < i + kSide && j < count; j++) sum += loudness[j] * loudness[j];
            if (sum >= lowest) continue;
            lowest = sum;
            best = i;
        }
        starts[++parts] = best;
    }
    starts[++parts] = count;
    return parts;
}

static float loudnessOf(YTMUKTVNote note, const float *loudness, size_t values) {
    float sum = 0;
    for (int32_t i = note.start; i < note.end && i < (int32_t)values; i++) sum += loudness[i] * loudness[i];
    return sqrtf(sum / (note.end - note.start));
}

// Below which nearly all of it is sung
static float highestOf(const YTMUKTVModelNote *found, size_t count) {
    enum { kPitches = 128 };
    float lengths[kPitches] = {0}, total = 0, sum = 0;
    for (size_t i = 0; i < count; i++) {
        int pitch = (int)lroundf(found[i].pitch);
        if (pitch < 0 || pitch >= kPitches) continue;
        lengths[pitch] += found[i].end - found[i].start;
        total += found[i].end - found[i].start;
    }
    for (int i = 0; i < kPitches; i++) {
        sum += lengths[i];
        if (sum >= 0.97f * total) return i;
    }
    return kPitches;
}

// How unlikely it is that a note is really an octave higher, by its overtones. INFINITY if they don't tell that.
static float costOfHigher(YTMUKTVModelNote note, float highest) {
    static const float kUsualOdd = -7.5, kOddWeight = 0.35, kMostCost = 4, kFalsetto = 5; // dB, per dB, and semitones above the highest
    if (note.pitch > kHighestDoubtful || note.pitch + 12 > highest + kFalsetto) return INFINITY;
    float cost = fmaxf(-kMostCost, fminf(kMostCost, (note.odd - kUsualOdd) * kOddWeight));
    // Less certain for a short note, so that one can follow its neighbors
    cost *= fminf(1.5f, sqrtf((note.end - note.start) / (0.2f * YTMUKTVEnvelopeRate)));
    return cost < 0.99f * kMostCost ? cost : INFINITY;
}

// An octave higher there would be nothing at its lowest overtone, so it is this low if that is the loudest one. But if the
// same pitch goes on next to it without that, two are singing it, and the octave is that of the other notes.
static bool isSurelyLow(const YTMUKTVModelNote *found, size_t count, size_t index) {
    static const float kLoud = 5, kSame = 1.5; // dB, semitones
    static const int32_t kNear = 3; // Values
    YTMUKTVModelNote note = found[index];
    if (note.pitch > kHighestDoubtful || note.lowest < kLoud) return false;
    size_t first = index, last = index;
    while (first > 0 && found[first].start - found[first - 1].end < kNear && fabsf(found[first - 1].pitch - note.pitch) < kSame) first--;
    while (last + 1 < count && found[last + 1].start - found[last].end < kNear && fabsf(found[last + 1].pitch - note.pitch) < kSame) last++;
    for (size_t i = first; i <= last; i++) if (found[i].lowest < 0 && 2 * (found[i].end - found[i].start) >= note.end - note.start) return false;
    return true;
}

// Where the silence after a syllable starts, which makes it look too quiet. The end of the note if there is none.
static int32_t endOfSound(YTMUKTVNote note, const float *loudness, size_t values) {
    static const float kSilent = 0.2; // Of the loudest value
    enum { kShortest = 15, kSilence = 25 };
    float loudest = 0;
    int32_t end = note.end < (int32_t)values ? note.end : (int32_t)values;
    for (int32_t i = note.start; i < end; i++) loudest = fmaxf(loudest, loudness[i]);
    for (int32_t i = note.start + kShortest, quiet = 0; i < end; i++) {
        quiet = loudness[i] < kSilent * loudest ? quiet + 1 : 0;
        if (quiet >= kSilence) return i + 1 - quiet;
    }
    return note.end;
}

size_t YTMUKTVModelJoin(const YTMUKTVModelNote *found, size_t count, const float *loudness, size_t values, YTMUKTVNote *notes) {
    static const float kJump = 0.4, kFreeJump = 2; // The cost of each semitone, and how far is free
    static const float kLeastShare = 0.05, kLowest = 36, kHighest = 90;
    static const float kQuiet = 0.1, kDoubtfulQuiet = 0.4, kDoubtfulShare = 0.7, kBackgroundQuiet = 0.5; // Of the typical loudness, the last one of the notes next to it
    static const int32_t kBreak = 60, kShortest = 6; // Values
    if (count == 0) return 0;
    float (*costs)[3] = malloc(count * sizeof(*costs));
    uint8_t (*from)[3] = malloc(count * sizeof(*from));
    bool *isBackground = malloc(count * sizeof(bool));
    size_t result = 0;
    if (costs && from && isBackground) {
        float highest = highestOf(found, count);
        for (size_t i = 0; i < count; i++) {
            for (int octave = 0; octave < 3; octave++) {
                float pitch = found[i].pitch + 12 * (octave - 1), share = found[i].shares[octave];
                bool isPossible = octave == 1 || (share >= kLeastShare && pitch >= kLowest && pitch <= kHighest);
                float best = i > 0 ? INFINITY : 0;
                from[i][octave] = 1;
                for (int previous = 0; previous < 3 && i > 0; previous++) {
                    float jump = fabsf(pitch - found[i - 1].pitch - 12 * (previous - 1));
                    float cost = costs[i - 1][previous] + (found[i].start - found[i - 1].end < kBreak ? 1 : 0.3f) * kJump * (fminf(jump, 12) - kFreeJump);
                    if (cost >= best) continue;
                    best = cost;
                    from[i][octave] = previous;
                }
                float cost = isPossible ? -logf(share + 1e-6f) : INFINITY;
                if (octave == 2) cost = isSurelyLow(found, count, i) ? INFINITY : fminf(cost, costOfHigher(found[i], highest));
                costs[i][octave] = best + cost;
            }
        }
        int octave = 0;
        for (int i = 1; i < 3; i++) if (costs[count - 1][i] < costs[count - 1][octave]) octave = i;
        // How far the song is from the usual tuning, by the angle of what is left
        double x = 0, y = 0;
        for (size_t i = count; i-- > 0;) {
            notes[i] = (YTMUKTVNote){found[i].start, found[i].end, found[i].pitch + 12 * (octave - 1)};
            octave = from[i][octave];
            x += cos(2 * M_PI * found[i].pitch) * (found[i].end - found[i].start);
            y += sin(2 * M_PI * found[i].pitch) * (found[i].end - found[i].start);
        }
        float tuning = atan2(y, x) / (2 * M_PI), typical = YTMUKTVTypicalLoudness(loudness, values);
        findBackground(found, count, isBackground);
        for (size_t i = 0; i < count; i++) {
            float level = loudnessOf(notes[i], loudness, values);
            if (notes[i].end - notes[i].start < kShortest || level < kQuiet * typical) continue;
            bool isDoubtful = found[i].shares[1] < kDoubtfulShare && level < kDoubtfulQuiet * typical;
            if (isDoubtful) {
                YTMUKTVNote heard = notes[i];
                heard.end = endOfSound(heard, loudness, values);
                isDoubtful = loudnessOf(heard, loudness, values) < kDoubtfulQuiet * typical;
                if (!isDoubtful) notes[i] = heard;
            }
            float around = (loudnessOf(notes[i > 0 ? i - 1 : i], loudness, values) + loudnessOf(notes[i + 1 < count ? i + 1 : i], loudness, values)) / 2;
            if (isBackground[i] && level < kBackgroundQuiet * around) continue;
            notes[result] = notes[i];
            notes[result].isDoubtful = isDoubtful;
            notes[result++].pitch = roundf(notes[i].pitch - tuning) + tuning;
        }
    }
    free(costs);
    free(from);
    free(isBackground);
    return result;
}
