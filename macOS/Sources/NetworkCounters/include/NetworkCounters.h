#ifndef LIBE_NETWORK_COUNTERS_H
#define LIBE_NETWORK_COUNTERS_H

#include <stdint.h>

// Synchronous callback. The name is valid only for the duration of the call.
typedef void (*NocCounterVisitor)(void *context, const char *name, uint32_t index,
                                 uint64_t received, uint64_t sent, uint64_t bits_per_second);

// Returns zero on success or a POSIX error code. Discard partial results on error.
int noc_read_counters(void *context, NocCounterVisitor visit);

#endif
