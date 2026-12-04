#ifndef DOOM_RD32I_SYS_TYPES_H
#define DOOM_RD32I_SYS_TYPES_H

// The engine includes sys/types.h for basic types. LLVM libc's full POSIX
// header also pulls in pthread types that have no definition for bare metal.
#include <stddef.h>

#include <llvm-libc-types/mode_t.h>
#include <llvm-libc-types/off_t.h>
#include <llvm-libc-types/ssize_t.h>

#endif
