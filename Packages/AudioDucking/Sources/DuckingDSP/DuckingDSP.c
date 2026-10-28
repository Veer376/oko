#include "DuckingDSP.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

_Static_assert(ATOMIC_LLONG_LOCK_FREE == 2, "Realtime commands must be lock free");
_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "Realtime telemetry must be lock free");

struct DuckDSP {
    double rate;
    uint32_t physical_channels;
    _Atomic uint64_t command;
    _Atomic bool silenced;
    _Atomic uint64_t callbacks, frames;
    _Atomic uint32_t fault, gain_bits, input_peak_bits, output_peak_bits;
    // Only the IOProc accesses these fields after AudioDeviceStart.
    uint64_t seen_command;
    float gain, target, step;
    uint32_t remaining;
};

static uint32_t bits(float value) { uint32_t result; memcpy(&result, &value, sizeof(result)); return result; }
static float scalar(uint32_t value) { float result; memcpy(&result, &value, sizeof(result)); return result; }

DuckDSP *DuckDSPCreate(double rate, uint32_t physical_channels) {
    if (!isfinite(rate) || rate < 8000 || rate > 192000 || physical_channels > 64) return NULL;
    DuckDSP *p = calloc(1, sizeof(*p));
    if (!p) return NULL;
    p->rate = rate;
    p->physical_channels = physical_channels;
    p->gain = p->target = 1;
    atomic_init(&p->gain_bits, bits(1));
    atomic_init(&p->input_peak_bits, 0);
    atomic_init(&p->output_peak_bits, 0);
    atomic_init(&p->callbacks, 0);
    atomic_init(&p->frames, 0);
    atomic_init(&p->fault, 0);
    atomic_init(&p->silenced, false);
    p->seen_command = (uint64_t)bits(1) << 32;
    atomic_init(&p->command, p->seen_command);
    return p;
}
void DuckDSPDestroy(DuckDSP *p) { free(p); }

void DuckDSPSetGain(DuckDSP *p, float gain, double seconds) {
    if (!p || !isfinite(gain) || gain < 0 || gain > 1 || !isfinite(seconds) || seconds < 0 || seconds > 2) return;
    uint32_t frames = (uint32_t)llround(seconds * p->rate);
    atomic_store_explicit(&p->command, ((uint64_t)bits(gain) << 32) | frames, memory_order_release);
}
void DuckDSPSilence(DuckDSP *p) { atomic_store_explicit(&p->silenced, true, memory_order_release); }
DuckDSPStats DuckDSPReadStats(const DuckDSP *p) {
    return (DuckDSPStats){
        .callbacks = atomic_load_explicit(&p->callbacks, memory_order_relaxed),
        .frames = atomic_load_explicit(&p->frames, memory_order_relaxed),
        .fault = atomic_load_explicit(&p->fault, memory_order_relaxed),
        .gain = scalar(atomic_load_explicit(&p->gain_bits, memory_order_relaxed)),
        .input_peak = scalar(atomic_load_explicit(&p->input_peak_bits, memory_order_relaxed)),
        .output_peak = scalar(atomic_load_explicit(&p->output_peak_bits, memory_order_relaxed))
    };
}

static bool stereo_channels(const AudioBufferList *list, uint32_t skip,
                            float **left, float **right, uint32_t *stride, uint32_t *frames,
                            bool reject_physical_input) {
    if (!list || list->mNumberBuffers == 0 || list->mNumberBuffers > 66) return false;
    uint32_t offset = 0, found = 0;
    *frames = 0;
    for (uint32_t b = 0; b < list->mNumberBuffers; ++b) {
        const AudioBuffer *buffer = &list->mBuffers[b];
        uint32_t channels = buffer->mNumberChannels;
        if (channels == 0 || channels > 64) return false;
        if (offset < skip) {
            if (offset + channels > skip || (reject_physical_input && buffer->mData != NULL)) return false;
            offset += channels;
            continue;
        }
        if (!buffer->mData || channels > 2 || found + channels > 2 ||
            buffer->mDataByteSize % (channels * sizeof(float)) != 0) return false;
        uint32_t count = buffer->mDataByteSize / (channels * sizeof(float));
        if (count == 0 || count > 8192 || (found && count != *frames)) return false;
        if (found == 0) {
            *left = buffer->mData;
            *stride = channels;
            *frames = count;
            if (channels == 2) *right = *left + 1;
        } else {
            if (*stride != 1 || channels != 1) return false;
            *right = buffer->mData;
        }
        found += channels;
        offset += channels;
    }
    return found == 2 && offset == skip + 2;
}

OSStatus DuckDSPProcess(DuckDSP *p, const AudioBufferList *input, AudioBufferList *output) {
    // No allocation, logging, Swift ARC, actor hop, lock, or OS call in this path.
    if (!p || !output) return noErr;
    if (output->mNumberBuffers == 0 || output->mNumberBuffers > 66) {
        atomic_store_explicit(&p->fault, 1, memory_order_relaxed);
        return noErr;
    }
    for (uint32_t b = 0; b < output->mNumberBuffers; ++b) {
        if (output->mBuffers[b].mData) memset(output->mBuffers[b].mData, 0, output->mBuffers[b].mDataByteSize);
    }
    atomic_fetch_add_explicit(&p->callbacks, 1, memory_order_relaxed);
    if (atomic_load_explicit(&p->silenced, memory_order_acquire) ||
        atomic_load_explicit(&p->fault, memory_order_relaxed)) return noErr;
    float *il = NULL, *ir = NULL, *ol = NULL, *or = NULL;
    uint32_t is = 0, os = 0, in_frames = 0, out_frames = 0;
    uint32_t channels = 0;
    if (input && input->mNumberBuffers <= 66) for (uint32_t b = 0; b < input->mNumberBuffers && channels < p->physical_channels; ++b) {
        if (input->mBuffers[b].mData) {
            atomic_store_explicit(&p->fault, 2, memory_order_relaxed);
            return noErr;
        }
        channels += input->mBuffers[b].mNumberChannels;
    }
    if (!stereo_channels(input, p->physical_channels, &il, &ir, &is, &in_frames, true) ||
        !stereo_channels(output, 0, &ol, &or, &os, &out_frames, false) || in_frames != out_frames) {
        atomic_store_explicit(&p->fault, 1, memory_order_relaxed);
        return noErr;
    }
    // Reject invalid audio before writing any output from this callback.
    for (uint32_t f = 0; f < in_frames; ++f) if (!isfinite(il[f * is]) || !isfinite(ir[f * is])) {
        atomic_store_explicit(&p->fault, 3, memory_order_relaxed);
        return noErr;
    }
    uint64_t command = atomic_load_explicit(&p->command, memory_order_acquire);
    if (command != p->seen_command) {
        p->seen_command = command;
        p->target = scalar((uint32_t)(command >> 32));
        p->remaining = (uint32_t)command;
        p->step = p->remaining ? (p->target - p->gain) / p->remaining : 0;
        if (!p->remaining) p->gain = p->target;
    }
    float in_peak = 0, out_peak = 0;
    for (uint32_t f = 0; f < in_frames; ++f) {
        if (p->remaining && --p->remaining == 0) p->gain = p->target;
        else if (p->remaining) p->gain += p->step;
        float l = il[f * is], r = ir[f * is];
        ol[f * os] = fmaxf(-1, fminf(1, l * p->gain));
        or[f * os] = fmaxf(-1, fminf(1, r * p->gain));
        in_peak = fmaxf(in_peak, fmaxf(fabsf(l), fabsf(r)));
        out_peak = fmaxf(out_peak, fmaxf(fabsf(ol[f * os]), fabsf(or[f * os])));
    }
    atomic_store_explicit(&p->gain_bits, bits(p->gain), memory_order_relaxed);
    atomic_store_explicit(&p->input_peak_bits, bits(in_peak), memory_order_relaxed);
    atomic_store_explicit(&p->output_peak_bits, bits(out_peak), memory_order_relaxed);
    atomic_fetch_add_explicit(&p->frames, in_frames, memory_order_relaxed);
    return noErr;
}

OSStatus DuckDSPIOProc(AudioObjectID device, const AudioTimeStamp *now,
                      const AudioBufferList *input, const AudioTimeStamp *input_time,
                      AudioBufferList *output, const AudioTimeStamp *output_time, void *context) {
    return DuckDSPProcess(context, input, output);
}

OSStatus DuckDSPConfigureInputStreams(AudioObjectID device, AudioDeviceIOProcID proc, uint32_t count) {
    if (!count || count > 65) return kAudioHardwareIllegalOperationError;
    size_t size = offsetof(AudioHardwareIOProcStreamUsage, mStreamIsOn) + count * sizeof(UInt32);
    AudioHardwareIOProcStreamUsage *usage = calloc(1, size);
    if (!usage) return kAudioHardwareUnspecifiedError;
    usage->mIOProc = (void *)proc;
    usage->mNumberStreams = count;
    usage->mStreamIsOn[count - 1] = 1;
    AudioObjectPropertyAddress address = {kAudioDevicePropertyIOProcStreamUsage,
        kAudioDevicePropertyScopeInput, kAudioObjectPropertyElementMain};
    OSStatus status = AudioObjectSetPropertyData(device, &address, 0, NULL, (UInt32)size, usage);
    UInt32 read_size = (UInt32)size;
    if (status == noErr) status = AudioObjectGetPropertyData(device, &address, 0, NULL, &read_size, usage);
    if (status == noErr && (read_size != size || usage->mNumberStreams != count)) status = kAudioHardwareIllegalOperationError;
    if (status == noErr) for (uint32_t i = 0; i < count; ++i) {
        if ((usage->mStreamIsOn[i] != 0) != (i == count - 1)) { status = kAudioHardwareIllegalOperationError; break; }
    }
    free(usage);
    return status;
}
