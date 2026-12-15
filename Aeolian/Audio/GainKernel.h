#ifndef GainKernel_h
#define GainKernel_h

#include <CoreAudio/CoreAudio.h>
#include <stdbool.h>
#include <stdint.h>

// The code that runs on the real-time audio thread: output = input * gain.
//
// It is C on purpose. The real-time thread must not allocate, lock, log or touch Swift's
// reference counting (SPEC 4.3), and C gives us that without relying on the Swift optimizer.

CF_ASSUME_NONNULL_BEGIN

typedef struct GainKernel GainKernel;

typedef struct {
    uint64_t callbackCount;
    uint32_t framesPerCallback;
    /// How many buffers from the tap had at least one non-zero sample.
    uint64_t signalCallbackCount;
    /// Time between a sample's capture and its playback, from the device's own timestamps,
    /// in host ticks. Zero until measured.
    uint64_t minLatencyTicks;
    uint64_t maxLatencyTicks;
} GainKernelStats;

/// Returns NULL when out of memory. `tapChannelCount` is how many channels the tap delivers.
GainKernel *_Nullable GainKernelCreate(double sampleRate, uint32_t tapChannelCount);

/// Call only after the IOProc has been destroyed.
void GainKernelDestroy(GainKernel *kernel);

/// Safe from any thread. The gain glides to the new value, so there is no click.
void GainKernelSetTargetGain(GainKernel *kernel, float gain);

/// Safe from any thread. While disabled, the kernel only watches for a signal. Our sound fades in
/// and out, so taking over from the app and giving back does not add a click of its own.
void GainKernelSetOutputEnabled(GainKernel *kernel, bool enabled);

/// Safe from any thread. How long that fade takes. Short by default, because while we take over
/// from the app or give back, the app may be audible too.
void GainKernelSetFadeSeconds(GainKernel *kernel, double seconds);

/// How many frequency bands the window shows: bass, low middle, high middle, treble.
#define GainKernelBandCount 4

/// Safe from any thread. The loudest sample of the app in each band since the last call, before
/// our gain, from 0 to about 1. Resets them to 0. Shows how the app sounds in the window.
void GainKernelTakeBands(GainKernel *kernel, float bands[_Nonnull GainKernelBandCount]);

/// Safe from any thread, for all kernels at once. Bands are measured only while someone looks
/// at them, so that a closed window costs nothing. Off at start.
void GainKernelSetMeasuringBands(bool measuring);

/// Safe from any thread.
GainKernelStats GainKernelGetStats(const GainKernel *kernel);

/// Processes one buffer. Real-time thread only (and tests).
void GainKernelProcess(GainKernel *kernel,
                       const AudioBufferList *_Nullable input,
                       AudioBufferList *_Nullable output);

/// An AudioDeviceIOProc. Pass the kernel as the client data.
OSStatus GainKernelIOProc(AudioObjectID device,
                          const AudioTimeStamp *now,
                          const AudioBufferList *inputData,
                          const AudioTimeStamp *inputTime,
                          AudioBufferList *outputData,
                          const AudioTimeStamp *outputTime,
                          void *_Nullable clientData);

CF_ASSUME_NONNULL_END

#endif
