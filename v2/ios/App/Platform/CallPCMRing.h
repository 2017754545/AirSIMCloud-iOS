#pragma once
#include <stdatomic.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>

// One producer and one consumer per ring. Positions wrap as unsigned
// integers; the power-of-two capacity also divides the position range.
enum { CallPCMCapacity = 2048, CallPCMFrame = 160 };
typedef struct {
    _Atomic uint32_t written, read;
    int16_t samples[CallPCMCapacity];
} CallPCMRing;

static inline uint32_t CallPCMReady(const CallPCMRing *r) {
    uint32_t read = atomic_load_explicit(&r->read, memory_order_relaxed);
    return atomic_load_explicit(&r->written, memory_order_acquire) - read;
}

static inline int CallPCMPut(CallPCMRing *r, const int16_t *src, uint32_t n) {
    uint32_t pos = atomic_load_explicit(&r->written, memory_order_relaxed);
    uint32_t used = pos - atomic_load_explicit(&r->read, memory_order_acquire);
    if (n > CallPCMCapacity - used) return 0;
    uint32_t offset = pos % CallPCMCapacity;
    uint32_t first = n < CallPCMCapacity - offset ? n : CallPCMCapacity - offset;
    memcpy(r->samples + offset, src, first * sizeof(*src));
    memcpy(r->samples, src + first, (n - first) * sizeof(*src));
    atomic_store_explicit(&r->written, pos + n, memory_order_release);
    return 1;
}

static inline uint32_t CallPCMGet(CallPCMRing *r, int16_t *dst, uint32_t n) {
    uint32_t ready = CallPCMReady(r);
    if (n > ready) n = ready;
    uint32_t pos = atomic_load_explicit(&r->read, memory_order_relaxed);
    uint32_t offset = pos % CallPCMCapacity;
    uint32_t first = n < CallPCMCapacity - offset ? n : CallPCMCapacity - offset;
    memcpy(dst, r->samples + offset, first * sizeof(*dst));
    memcpy(dst + first, r->samples, (n - first) * sizeof(*dst));
    atomic_store_explicit(&r->read, pos + n, memory_order_release);
    return n;
}

static inline uint32_t CallPCMRender(CallPCMRing *r, int16_t *dst, uint32_t n) {
    uint32_t actual = CallPCMGet(r, dst, n);
    memset(dst + actual, 0, (n - actual) * sizeof(*dst));
    return actual;
}

// Three wire frames absorb ordinary packet arrival jitter before the hardware consumes PCM.
// A completely starved output re-primes rather than alternating tiny fragments with silence.
static inline uint32_t CallPCMRenderBuffered(CallPCMRing *r, int16_t *dst, uint32_t n, bool *primed) {
    if (!*primed) {
        if (CallPCMReady(r) < 3 * CallPCMFrame) { memset(dst, 0, n * sizeof(*dst)); return 0; }
        *primed = true;
    }
    uint32_t actual = CallPCMRender(r, dst, n);
    if (!actual) *primed = false;
    return actual;
}
