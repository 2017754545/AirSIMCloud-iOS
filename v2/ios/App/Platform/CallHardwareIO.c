#include "CallHardwareIO.h"
#include "CallPCMRing.h"
#include <AudioToolbox/AudioToolbox.h>
#include <stdlib.h>

struct CallHardwareIO {
    AudioUnit unit;
    CallPCMRing downlink, microphone;
    int16_t *scratch;
    UInt32 capacity;
    bool initialized, started, primed;
    _Atomic uint32_t captured, rendered, inputDrops, outputMissing;
    _Atomic int32_t inputError;
    _Atomic int32_t inputPeak, outputPeak;
};

static void measurePeak(_Atomic int32_t *peak, const int16_t *samples, UInt32 count) {
    int32_t maximum = 0;
    for (UInt32 i = 0; i < count; ++i) {
        int32_t magnitude = abs((int)samples[i]);
        if (magnitude > maximum) maximum = magnitude;
    }
    int32_t old = atomic_load_explicit(peak, memory_order_relaxed);
    while (maximum > old && !atomic_compare_exchange_weak_explicit(peak, &old, maximum,
            memory_order_relaxed, memory_order_relaxed)) {}
}

static OSStatus renderOutput(void *context, AudioUnitRenderActionFlags *flags,
                             const AudioTimeStamp *time, UInt32 bus, UInt32 count, AudioBufferList *out) {
    CallHardwareIO *io = context;
    if (!out || out->mNumberBuffers != 1 || !out->mBuffers[0].mData ||
        out->mBuffers[0].mDataByteSize / sizeof(int16_t) < count) return kAudio_ParamError;
    bool wasPrimed = io->primed;
    uint32_t actual = CallPCMRenderBuffered(&io->downlink, out->mBuffers[0].mData, count, &io->primed);
    if (wasPrimed && actual < count) atomic_fetch_add_explicit(&io->outputMissing, count - actual, memory_order_relaxed);
    atomic_fetch_add_explicit(&io->rendered, actual, memory_order_relaxed);
    measurePeak(&io->outputPeak, out->mBuffers[0].mData, actual);
    if (!actual) *flags |= kAudioUnitRenderAction_OutputIsSilence;
    return noErr;
}

static OSStatus captureInput(void *context, AudioUnitRenderActionFlags *flags,
                             const AudioTimeStamp *time, UInt32 bus, UInt32 count, AudioBufferList *unused) {
    CallHardwareIO *io = context;
    if (count > io->capacity) {
        atomic_store(&io->inputError, kAudioUnitErr_TooManyFramesToProcess);
        return kAudioUnitErr_TooManyFramesToProcess;
    }
    AudioBufferList input = { .mNumberBuffers = 1,
        .mBuffers = {{ .mNumberChannels = 1, .mDataByteSize = (UInt32)(count * sizeof(int16_t)), .mData = io->scratch }} };
    OSStatus status = AudioUnitRender(io->unit, flags, time, bus, count, &input);
    atomic_store_explicit(&io->inputError, status, memory_order_relaxed);
    if (status == noErr && input.mBuffers[0].mData) {
        UInt32 actual = input.mBuffers[0].mDataByteSize / sizeof(int16_t);
        if (actual > count) actual = count;
        atomic_fetch_add_explicit(&io->captured, actual, memory_order_relaxed);
        const int16_t *samples = input.mBuffers[0].mData;
        measurePeak(&io->inputPeak, samples, actual);
        UInt32 keep = actual > CallPCMCapacity ? CallPCMCapacity : actual;
        if (!CallPCMPut(&io->microphone, samples + actual - keep, keep)) atomic_fetch_add_explicit(&io->inputDrops, actual, memory_order_relaxed);
        else if (actual > keep) atomic_fetch_add_explicit(&io->inputDrops, actual - keep, memory_order_relaxed);
    }
    return status;
}

int32_t CallIOStart(bool capture, bool voiceProcessing, CallHardwareIO **result) {
    *result = NULL;
    AudioComponentDescription desc = { .componentType = kAudioUnitType_Output,
        .componentSubType = voiceProcessing && capture ? kAudioUnitSubType_VoiceProcessingIO : kAudioUnitSubType_RemoteIO,
        .componentManufacturer = kAudioUnitManufacturer_Apple };
    AudioComponent component = AudioComponentFindNext(NULL, &desc);
    if (!component) return kAudio_ParamError;
    CallHardwareIO *io = calloc(1, sizeof(*io));
    if (!io) return kAudioUnitErr_FailedInitialization;
    OSStatus status = AudioComponentInstanceNew(component, &io->unit);
    if (status) goto failed;
    UInt32 enable = capture;
    status = AudioUnitSetProperty(io->unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &enable, sizeof(enable));
    if (status) goto failed;
    enable = 1;
    status = AudioUnitSetProperty(io->unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &enable, sizeof(enable));
    if (status) goto failed;
    AudioStreamBasicDescription wire = { .mSampleRate = 8000, .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        .mBytesPerPacket = 2, .mFramesPerPacket = 1, .mBytesPerFrame = 2, .mChannelsPerFrame = 1, .mBitsPerChannel = 16 };
    status = AudioUnitSetProperty(io->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &wire, sizeof(wire));
    if (status) goto failed;
    AURenderCallbackStruct output = { renderOutput, io };
    status = AudioUnitSetProperty(io->unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &output, sizeof(output));
    if (status) goto failed;
    if (capture) {
        status = AudioUnitSetProperty(io->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &wire, sizeof(wire));
        if (status) goto failed;
        AURenderCallbackStruct input = { captureInput, io };
        status = AudioUnitSetProperty(io->unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 1, &input, sizeof(input));
        if (status) goto failed;
    }
    status = AudioUnitInitialize(io->unit);
    if (status) goto failed;
    io->initialized = true;
    if (capture) {
        UInt32 size = sizeof(io->capacity);
        status = AudioUnitGetProperty(io->unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &io->capacity, &size);
        if (status) goto failed;
        if (!io->capacity || !(io->scratch = calloc(io->capacity, sizeof(int16_t)))) { status = kAudioUnitErr_FailedInitialization; goto failed; }
    }
    status = AudioOutputUnitStart(io->unit);
    if (status) goto failed;
    io->started = true;
    *result = io;
    return noErr;
failed:
    CallIOStop(io);
    return status;
}

void CallIOStop(CallHardwareIO *io) {
    if (!io) return;
    if (io->started) AudioOutputUnitStop(io->unit);
    if (io->initialized) AudioUnitUninitialize(io->unit);
    if (io->unit) AudioComponentInstanceDispose(io->unit);
    free(io->scratch);
    free(io);
}
bool CallIOEnqueue(CallHardwareIO *io, const void *pcm) { return CallPCMPut(&io->downlink, pcm, CallPCMFrame); }
bool CallIOReadMicrophone(CallHardwareIO *io, void *pcm) {
    return CallPCMReady(&io->microphone) >= CallPCMFrame && CallPCMGet(&io->microphone, pcm, CallPCMFrame) == CallPCMFrame;
}
uint32_t CallIOCapturedSamples(CallHardwareIO *io) { return atomic_load_explicit(&io->captured, memory_order_relaxed); }
uint32_t CallIORenderedSamples(CallHardwareIO *io) { return atomic_load_explicit(&io->rendered, memory_order_relaxed); }
int32_t CallIOLastInputError(CallHardwareIO *io) { return atomic_load_explicit(&io->inputError, memory_order_relaxed); }
int32_t CallIOTakeInputPeak(CallHardwareIO *io) { return atomic_exchange(&io->inputPeak, 0); }
int32_t CallIOTakeOutputPeak(CallHardwareIO *io) { return atomic_exchange(&io->outputPeak, 0); }

uint32_t CallIODroppedInputSamples(CallHardwareIO *io) { return atomic_load_explicit(&io->inputDrops, memory_order_relaxed); }
uint32_t CallIOOutputMissingSamples(CallHardwareIO *io) { return atomic_load_explicit(&io->outputMissing, memory_order_relaxed); }
