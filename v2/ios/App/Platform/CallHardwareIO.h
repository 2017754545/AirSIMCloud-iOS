#pragma once
#include <stdint.h>
#include <stdbool.h>

typedef struct CallHardwareIO CallHardwareIO;
// The caller owns the handle after a successful start. All public functions
// run serially on the main actor. Only Core Audio accesses the other ring ends.
int32_t CallIOStart(bool capture, bool voiceProcessing, CallHardwareIO **result);
void CallIOStop(CallHardwareIO *io);
bool CallIOEnqueue(CallHardwareIO *io, const void *pcm);
bool CallIOReadMicrophone(CallHardwareIO *io, void *pcm);
uint32_t CallIOCapturedSamples(CallHardwareIO *io);
uint32_t CallIORenderedSamples(CallHardwareIO *io);
int32_t CallIOLastInputError(CallHardwareIO *io);
int32_t CallIOTakeInputPeak(CallHardwareIO *io);
int32_t CallIOTakeOutputPeak(CallHardwareIO *io);

uint32_t CallIODroppedInputSamples(CallHardwareIO *io);
uint32_t CallIOOutputMissingSamples(CallHardwareIO *io);
