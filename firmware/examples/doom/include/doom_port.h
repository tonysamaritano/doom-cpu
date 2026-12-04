#ifndef DOOM_RD32I_PORT_H
#define DOOM_RD32I_PORT_H

#include <assert.h>
/* Match LLVM libc's generated headers for this bare-metal configuration. */
#include <llvm-libc-macros/_LIBC_MODULAR_FORMAT_PRINTF-disable.h>

typedef unsigned int uint;

#define __CONCAT(a, b) a##b
#define __STRING(a) #a
#define __aligned(n) __attribute__((aligned(n)))
#define __packed __attribute__((packed))
#define __noinline __attribute__((noinline))
#define __force_inline inline __attribute__((always_inline))
#define __not_in_flash_func(x) x
#define __fast_mul(a, b) ((a) * (b))

#define hard_assert(condition)                                                 \
    ((condition) ? (void)0 : panic("Doom invariant failed: %s", #condition))
#define panic_unsupported() panic("Unsupported Doom operation")
#define CU_REGISTER_DEBUG_PINS(group)
#define CU_SELECT_DEBUG_PINS(group)
#define DEBUG_PINS_SET(group, mask) ((void)0)
#define DEBUG_PINS_CLR(group, mask) ((void)0)

#ifdef __cplusplus
extern "C"
{
#endif
    __attribute__((noreturn, format(printf, 1, 2))) void
    panic(const char *format, ...);
#ifdef __cplusplus
}
#endif

#endif
