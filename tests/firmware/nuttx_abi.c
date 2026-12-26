#include <inttypes.h>
#include <limits.h>
#include <nuttx/irq.h>
#include <rd32_soc.h>
#include <sys/types.h>

#if !defined(CONFIG_DEBUG_ALERT) || !defined(CONFIG_DEBUG_ASSERTIONS) ||       \
    !defined(CONFIG_ASSERTIONS_FILENAME) ||                                    \
    !defined(CONFIG_DEBUG_ASSERTIONS_FILENAME) ||                              \
    !defined(CONFIG_DEBUG_ASSERTIONS_EXPRESSION) || defined(NDEBUG) ||         \
    defined(CONFIG_NDEBUG)
#error "Boot diagnostics require active assertions and source locations"
#endif
_Static_assert(CONFIG_STACKCHECK_MARGIN == 0, "Check every outgoing SP");

#ifndef CONFIG_ARCH_SIZET_LONG
#error "NuttX must select the compiler's unsigned long size_t"
#endif

#ifndef CONFIG_BOOT_RUNFROMSDRAM
#error "The ROM loader starts NuttX in DDR"
#endif
_Static_assert(CONFIG_RAM_START == ROM0_BASE && CONFIG_RAM_SIZE == ROM0_SIZE,
               "NuttX primary RAM must cover the executable DDR window");

#define CHECK_TYPE(type, target)                                               \
    _Static_assert(__builtin_types_compatible_p(type, target), #type)

CHECK_TYPE(size_t, __SIZE_TYPE__);
CHECK_TYPE(ssize_t, __PTRDIFF_TYPE__);
CHECK_TYPE(ptrdiff_t, __PTRDIFF_TYPE__);
CHECK_TYPE(intptr_t, __INTPTR_TYPE__);
CHECK_TYPE(uintptr_t, __UINTPTR_TYPE__);
CHECK_TYPE(int8_t, __INT8_TYPE__);
CHECK_TYPE(uint8_t, __UINT8_TYPE__);
CHECK_TYPE(int16_t, __INT16_TYPE__);
CHECK_TYPE(uint16_t, __UINT16_TYPE__);
CHECK_TYPE(int32_t, __INT32_TYPE__);
CHECK_TYPE(uint32_t, __UINT32_TYPE__);
CHECK_TYPE(int64_t, __INT64_TYPE__);
CHECK_TYPE(uint64_t, __UINT64_TYPE__);
CHECK_TYPE(intmax_t, __INTMAX_TYPE__);
CHECK_TYPE(uintmax_t, __UINTMAX_TYPE__);
CHECK_TYPE(wchar_t, __WCHAR_TYPE__);
CHECK_TYPE(wint_t, __WINT_TYPE__);
CHECK_TYPE(wctype_t, int);
CHECK_TYPE(irqstate_t, uint32_t);
CHECK_TYPE(intreg_t, int32_t);
CHECK_TYPE(uintreg_t, uint32_t);
CHECK_TYPE(__typeof__(UINT32_C(0)), uint32_t);
CHECK_TYPE(__typeof__(INT64_C(0)), int64_t);
CHECK_TYPE(__typeof__(UINT64_C(0)), uint64_t);

// Match the two-stack simulation in arty_console_switch.S.
_Static_assert(XCPTCONTEXT_SIZE == 144 && STACKFRAME_ALIGN == 16, "trap frame");
_Static_assert(REG_SP == 2 && REG_PC * 4 == 128 && REG_IE * 4 == 132,
               "trap slots");
_Static_assert(NR_IRQS == 4 && (1U << IRQ_TIMER_LINE) == IRQ_TIMER &&
                   (1U << IRQ_UART_RX_LINE) == IRQ_UART_RX &&
                   (1U << IRQ_UART_TX_LINE) == IRQ_UART_TX &&
                   (1U << IRQ_UART_ERROR_LINE) == IRQ_UART_ERROR,
               "IRQ routing");

_Static_assert(CHAR_BIT == 8 && sizeof(void *) == 4, "RD32I data model");
_Static_assert(CHAR_MIN == 0 && CHAR_MAX == 255 && (char)0xff == 255,
               "NuttX must promote every byte without sign extension");
_Static_assert(WCHAR_MIN == -2147483647 - 1 && WCHAR_MAX == 2147483647,
               "wide char");
#define CHECK_RANGE(prefix, max, umax)                                         \
    _Static_assert(prefix##_MIN == -(max) - 1 && prefix##_MAX == (max) &&      \
                       U##prefix##_MAX == (umax),                              \
                   #prefix)
CHECK_RANGE(SHRT, 32767, 65535);
CHECK_RANGE(INT, 2147483647, 4294967295U);
CHECK_RANGE(LONG, 2147483647L, 4294967295UL);
CHECK_RANGE(LLONG, 9223372036854775807LL, 18446744073709551615ULL);
CHECK_RANGE(PTR, 2147483647L, 4294967295UL);
_Static_assert(SCHAR_MIN == -128 && SCHAR_MAX == 127 && UCHAR_MAX == 255,
               "char limits");
_Static_assert(UINT8_MAX == UCHAR_MAX && UINT16_MAX == USHRT_MAX,
               "small integers");
_Static_assert(UINT32_MAX == UINT_MAX && UINT64_MAX == ULLONG_MAX,
               "large integers");
_Static_assert(INTPTR_MIN == LONG_MIN && UINTPTR_MAX == ULONG_MAX,
               "pointer bounds");
_Static_assert(SIZE_MAX == __SIZE_MAX__ && SSIZE_MAX == __PTRDIFF_MAX__,
               "size bounds");
_Static_assert(INTMAX_MIN == LLONG_MIN && INTMAX_MAX == LLONG_MAX,
               "signed range");

// Let Clang check the actual argument types, including the destination widths.
extern void print_values(const char *, ...)
    __attribute__((format(printf, 1, 2)));
extern void scan_values(const char *, ...) __attribute__((format(scanf, 1, 2)));

#define CHECK_FORMATS(width, signed_type, unsigned_type)                       \
    void check_formats_##width(signed_type s, unsigned_type u)                 \
    {                                                                          \
        print_values("%" PRId##width " %" PRIi##width, s, s);                  \
        print_values("%" PRIo##width " %" PRIu##width, u, u);                  \
        print_values("%" PRIx##width " %" PRIX##width, u, u);                  \
        scan_values("%" SCNd##width " %" SCNi##width, &s, &s);                 \
        scan_values("%" SCNo##width " %" SCNu##width " %" SCNx##width, &u, &u, \
                    &u);                                                       \
    }

CHECK_FORMATS(8, int8_t, uint8_t)
CHECK_FORMATS(16, int16_t, uint16_t)
CHECK_FORMATS(32, int32_t, uint32_t)
CHECK_FORMATS(64, int64_t, uint64_t)
CHECK_FORMATS(PTR, intptr_t, uintptr_t)
