// WARNING: real-time code. No allocation, locks, logging, or calls into Swift or
// Objective-C in GainKernelProcess and GainKernelIOProc. Only arithmetic and atomics.

#include "GainKernel.h"

#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

// Where the bands of the level meter meet, in Hz.
static const double kBandEdges[GainKernelBandCount - 1] = {250, 1000, 4000};

// Long enough to hide clicks, short enough to feel instant.
static const double kRampSeconds = 0.025;

static const double kDefaultFadeSeconds = 0.008;

struct GainKernel {
    uint32_t tapChannelCount;
    float maxStepPerFrame;
    double sampleRate;

    // Written by the app, read by the audio thread.
    _Atomic float targetGain;
    _Atomic bool outputEnabled;
    _Atomic float fadeStepPerFrame;

    // Audio thread only.
    float currentGain;
    /// Fades our whole output: 0 is silent, 1 is fully present.
    float presence;

    // Written by the audio thread, read by the app.
    _Atomic uint64_t callbackCount;
    _Atomic uint32_t framesPerCallback;
    _Atomic uint64_t signalCallbackCount;
    _Atomic uint64_t minLatencyTicks;
    _Atomic uint64_t maxLatencyTicks;
    _Atomic float bandPeaks[GainKernelBandCount];

    // Audio thread only. One-pole low-pass filters that split the sound into bands.
    float bandCoefficients[GainKernelBandCount - 1];
    float lowPassed[GainKernelBandCount - 1];
};

// One channel inside a buffer list, whether the channels are interleaved or not.
typedef struct {
    float *samples;
    uint32_t stride;
    uint32_t frameCount;
} Channel;

GainKernel *GainKernelCreate(double sampleRate, uint32_t tapChannelCount) {
    GainKernel *kernel = calloc(1, sizeof(GainKernel));
    if (kernel == NULL) { return NULL; }
    kernel->tapChannelCount = tapChannelCount;
    kernel->maxStepPerFrame = (float)(1.0 / (kRampSeconds * sampleRate));
    kernel->sampleRate = sampleRate;
    for (int i = 0; i < GainKernelBandCount - 1; i++) {
        kernel->bandCoefficients[i] = (float)(1.0 - exp(-2.0 * M_PI * kBandEdges[i] / sampleRate));
    }
    GainKernelSetFadeSeconds(kernel, kDefaultFadeSeconds);
    // Start at full volume: the app was playing at 100% until we took over.
    kernel->currentGain = 1.0f;
    atomic_init(&kernel->targetGain, 1.0f);
    return kernel;
}

void GainKernelDestroy(GainKernel *kernel) {
    free(kernel);
}

void GainKernelSetTargetGain(GainKernel *kernel, float gain) {
    // Written so that NaN becomes 0. Boost above 100% is out of scope for 1.0.
    float clamped = gain > 0.0f ? (gain < 1.0f ? gain : 1.0f) : 0.0f;
    atomic_store_explicit(&kernel->targetGain, clamped, memory_order_relaxed);
}

void GainKernelSetOutputEnabled(GainKernel *kernel, bool enabled) {
    atomic_store_explicit(&kernel->outputEnabled, enabled, memory_order_relaxed);
}

void GainKernelSetFadeSeconds(GainKernel *kernel, double seconds) {
    float step = seconds > 0 ? (float)(1.0 / (seconds * kernel->sampleRate)) : 1.0f;
    atomic_store_explicit(&kernel->fadeStepPerFrame, step, memory_order_relaxed);
}

// One switch for every app: the window shows all of them or none.
static _Atomic bool gMeasuringBands = false;

void GainKernelSetMeasuringBands(bool measuring) {
    atomic_store_explicit(&gMeasuringBands, measuring, memory_order_relaxed);
}

void GainKernelTakeBands(GainKernel *kernel, float bands[GainKernelBandCount]) {
    for (int i = 0; i < GainKernelBandCount; i++) {
        bands[i] = atomic_exchange_explicit(&kernel->bandPeaks[i], 0.0f, memory_order_relaxed);
    }
}

// Between our load and store the app may take the peak, and then this peak counts for the next
// time. That is fine for a meter, and the audio thread never waits.
static void RaisePeak(_Atomic float *stored, float value) {
    if (value > atomic_load_explicit(stored, memory_order_relaxed)) {
        atomic_store_explicit(stored, value, memory_order_relaxed);
    }
}

// Splits the sound into bands: each low-pass keeps less, and a band is the difference of two.
static void MeasureBands(GainKernel *kernel, Channel left, Channel right, uint32_t frames) {
    float peaks[GainKernelBandCount] = {0};
    float low[GainKernelBandCount - 1];
    for (int i = 0; i < GainKernelBandCount - 1; i++) { low[i] = kernel->lowPassed[i]; }
    for (uint32_t f = 0; f < frames; f++) {
        float mono = 0.5f * (left.samples[f * left.stride] + right.samples[f * right.stride]);
        float below = 0.0f;
        for (int i = 0; i < GainKernelBandCount - 1; i++) {
            low[i] += kernel->bandCoefficients[i] * (mono - low[i]);
            peaks[i] = fmaxf(peaks[i], fabsf(low[i] - below));
            below = low[i];
        }
        peaks[GainKernelBandCount - 1] = fmaxf(peaks[GainKernelBandCount - 1], fabsf(mono - below));
    }
    for (int i = 0; i < GainKernelBandCount - 1; i++) {
        // Silence after loud sound would leave tiny numbers that are slow to compute.
        kernel->lowPassed[i] = fabsf(low[i]) < 1e-15f ? 0.0f : low[i];
    }
    for (int i = 0; i < GainKernelBandCount; i++) { RaisePeak(&kernel->bandPeaks[i], peaks[i]); }
}

GainKernelStats GainKernelGetStats(const GainKernel *kernel) {
    return (GainKernelStats){
        .callbackCount = atomic_load_explicit(&kernel->callbackCount, memory_order_relaxed),
        .framesPerCallback = atomic_load_explicit(&kernel->framesPerCallback, memory_order_relaxed),
        .signalCallbackCount = atomic_load_explicit(&kernel->signalCallbackCount, memory_order_relaxed),
        .minLatencyTicks = atomic_load_explicit(&kernel->minLatencyTicks, memory_order_relaxed),
        .maxLatencyTicks = atomic_load_explicit(&kernel->maxLatencyTicks, memory_order_relaxed),
    };
}

static uint32_t TotalChannels(const AudioBufferList *list) {
    uint32_t total = 0;
    for (uint32_t i = 0; i < list->mNumberBuffers; i++) {
        total += list->mBuffers[i].mNumberChannels;
    }
    return total;
}

// Moves `value` towards `target` by at most `step`, so nothing ever jumps.
static float Approach(float value, float target, float step) {
    float difference = target - value;
    return fabsf(difference) <= step ? target : value + copysignf(step, difference);
}

static Channel FindChannel(const AudioBufferList *list, uint32_t index) {
    for (uint32_t i = 0; i < list->mNumberBuffers; i++) {
        const AudioBuffer *buffer = &list->mBuffers[i];
        if (index < buffer->mNumberChannels) {
            if (buffer->mData == NULL) { break; }
            return (Channel){
                .samples = (float *)buffer->mData + index,
                .stride = buffer->mNumberChannels,
                .frameCount = buffer->mDataByteSize / (uint32_t)(sizeof(float) * buffer->mNumberChannels),
            };
        }
        index -= buffer->mNumberChannels;
    }
    return (Channel){0};
}

void GainKernelProcess(GainKernel *kernel, const AudioBufferList *input, AudioBufferList *output) {
    if (output != NULL) {
        for (uint32_t i = 0; i < output->mNumberBuffers; i++) {
            if (output->mBuffers[i].mData != NULL) {
                memset(output->mBuffers[i].mData, 0, output->mBuffers[i].mDataByteSize);
            }
        }
    }
    if (input == NULL) { return; }

    // In an aggregate device the tap's channels come after the inputs of the real device.
    uint32_t inputChannels = TotalChannels(input);
    if (kernel->tapChannelCount == 0 || inputChannels < kernel->tapChannelCount) { return; }
    uint32_t firstTapChannel = inputChannels - kernel->tapChannelCount;
    Channel inLeft = FindChannel(input, firstTapChannel);
    Channel inRight = kernel->tapChannelCount > 1 ? FindChannel(input, firstTapChannel + 1) : inLeft;
    if (inLeft.samples == NULL || inRight.samples == NULL) { return; }
    uint32_t frames = inLeft.frameCount < inRight.frameCount ? inLeft.frameCount : inRight.frameCount;

    bool hasSignal = false;
    for (uint32_t f = 0; f < frames; f++) {
        if (inLeft.samples[f * inLeft.stride] != 0.0f || inRight.samples[f * inRight.stride] != 0.0f) {
            atomic_fetch_add_explicit(&kernel->signalCallbackCount, 1, memory_order_relaxed);
            hasSignal = true;
            break;
        }
    }
    if (atomic_load_explicit(&gMeasuringBands, memory_order_relaxed)) {
        MeasureBands(kernel, inLeft, inRight, frames);
    }

    const bool enabled = atomic_load_explicit(&kernel->outputEnabled, memory_order_relaxed);
    // A new tap is silent at first. The fade-in waits for the sound, otherwise it would be over
    // by then, and the sound would burst in at full volume.
    if (output == NULL || (kernel->presence == 0.0f && (!enabled || !hasSignal))) { return; }

    uint32_t outputChannels = TotalChannels(output);
    Channel outLeft = FindChannel(output, 0);
    Channel outRight = outputChannels > 1 ? FindChannel(output, 1) : (Channel){0};
    if (outLeft.samples == NULL) { return; }
    if (outLeft.frameCount < frames) { frames = outLeft.frameCount; }
    if (outRight.samples != NULL && outRight.frameCount < frames) { frames = outRight.frameCount; }

    const float target = atomic_load_explicit(&kernel->targetGain, memory_order_relaxed);
    const float step = kernel->maxStepPerFrame;
    const float fadeStep = atomic_load_explicit(&kernel->fadeStepPerFrame, memory_order_relaxed);
    const float presenceTarget = enabled ? 1.0f : 0.0f;
    float gain = kernel->currentGain;
    float presence = kernel->presence;
    for (uint32_t f = 0; f < frames; f++) {
        gain = Approach(gain, target, step);
        presence = Approach(presence, presenceTarget, fadeStep);

        float left = inLeft.samples[f * inLeft.stride] * gain * presence;
        float right = inRight.samples[f * inRight.stride] * gain * presence;
        if (outRight.samples != NULL) {
            outLeft.samples[f * outLeft.stride] = left;
            outRight.samples[f * outRight.stride] = right;
        } else {
            outLeft.samples[f * outLeft.stride] = (left + right) * 0.5f;
        }
    }
    kernel->currentGain = gain;
    kernel->presence = presence;
}

static void RecordTiming(GainKernel *kernel,
                         const AudioBufferList *output,
                         const AudioTimeStamp *inputTime,
                         const AudioTimeStamp *outputTime) {
    atomic_fetch_add_explicit(&kernel->callbackCount, 1, memory_order_relaxed);
    atomic_store_explicit(&kernel->framesPerCallback, FindChannel(output, 0).frameCount, memory_order_relaxed);

    bool bothValid = (inputTime->mFlags & kAudioTimeStampHostTimeValid) != 0
        && (outputTime->mFlags & kAudioTimeStampHostTimeValid) != 0;
    if (!bothValid || outputTime->mHostTime <= inputTime->mHostTime) { return; }

    // Only this thread writes these, so a plain load and store is enough.
    uint64_t latency = outputTime->mHostTime - inputTime->mHostTime;
    uint64_t lowest = atomic_load_explicit(&kernel->minLatencyTicks, memory_order_relaxed);
    if (lowest == 0 || latency < lowest) {
        atomic_store_explicit(&kernel->minLatencyTicks, latency, memory_order_relaxed);
    }
    if (latency > atomic_load_explicit(&kernel->maxLatencyTicks, memory_order_relaxed)) {
        atomic_store_explicit(&kernel->maxLatencyTicks, latency, memory_order_relaxed);
    }
}

OSStatus GainKernelIOProc(AudioObjectID device,
                          const AudioTimeStamp *now,
                          const AudioBufferList *inputData,
                          const AudioTimeStamp *inputTime,
                          AudioBufferList *outputData,
                          const AudioTimeStamp *outputTime,
                          void *clientData) {
    (void)device;
    (void)now;
    GainKernel *kernel = clientData;
    if (kernel == NULL) { return noErr; }
    GainKernelProcess(kernel, inputData, outputData);
    RecordTiming(kernel, outputData, inputTime, outputTime);
    return noErr;
}
