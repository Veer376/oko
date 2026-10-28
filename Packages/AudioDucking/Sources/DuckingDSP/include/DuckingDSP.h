#ifndef DUCKING_DSP_H
#define DUCKING_DSP_H
#include <CoreAudio/CoreAudio.h>
#include <stdbool.h>
#include <stdint.h>

#pragma clang assume_nonnull begin

typedef struct DuckDSP DuckDSP;
typedef struct {
    uint64_t callbacks;
    uint64_t frames;
    uint32_t fault; // 1: unsupported buffers, 2: physical input enabled, 3: invalid samples
    float gain;
    float input_peak;
    float output_peak;
} DuckDSPStats;

// Creation/destruction and stream-usage configuration belong to the control queue.
DuckDSP * _Nullable DuckDSPCreate(double sample_rate, uint32_t physical_input_channels);
void DuckDSPDestroy(DuckDSP *processor);
void DuckDSPSetGain(DuckDSP *processor, float gain, double seconds);
void DuckDSPSilence(DuckDSP *processor);
DuckDSPStats DuckDSPReadStats(const DuckDSP *processor);
OSStatus DuckDSPProcess(DuckDSP *processor, const AudioBufferList * _Nullable input, AudioBufferList * _Nullable output);
OSStatus DuckDSPIOProc(AudioObjectID device, const AudioTimeStamp * _Nonnull now,
                      const AudioBufferList * _Nonnull input, const AudioTimeStamp * _Nonnull input_time,
                      AudioBufferList * _Nonnull output, const AudioTimeStamp * _Nonnull output_time,
                      void * _Nullable context);
// Enables only the final (tap) input stream, with readback. Never enable physical input.
OSStatus DuckDSPConfigureInputStreams(AudioObjectID device, AudioDeviceIOProcID proc,
                                     uint32_t stream_count);
#pragma clang assume_nonnull end
#endif
