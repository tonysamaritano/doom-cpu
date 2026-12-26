#include <inttypes.h>
#include <limits.h>
#include <sys/types.h>

#ifndef CONFIG_ARCH_SIZET_LONG
#error "NuttX must select the compiler's unsigned long size_t"
#endif

#define CHECK_TYPE(type, target)                                               \
    _Static_assert(__builtin_types_compatible_p(type, target), #type)

CHECK_TYPE(size_t, __SIZE_TYPE__);
CHECK_TYPE(ssize_t, __PTRDIFF_TYPE__);
CHECK_TYPE(ptrdiff_t, __PTRDIFF_TYPE__);
CHECK_TYPE(intptr_t, __INTPTR_TYPE__);
CHECK_TYPE(uintptr_t, __UINTPTR_TYPE__);
CHECK_TYPE(int32_t, __INT32_TYPE__);
CHECK_TYPE(int64_t, __INT64_TYPE__);
CHECK_TYPE(intmax_t, __INTMAX_TYPE__);
CHECK_TYPE(wchar_t, __WCHAR_TYPE__);
CHECK_TYPE(irqstate_t, uint32_t);
CHECK_TYPE(uintreg_t, uint32_t);
CHECK_TYPE(__typeof__(UINT32_C(0)), uint32_t);
CHECK_TYPE(__typeof__(INT64_C(0)), int64_t);
CHECK_TYPE(__typeof__(UINT64_C(0)), uint64_t);

_Static_assert(CHAR_BIT == 8 && sizeof(void *) == 4, "RD32I data model");
_Static_assert(CHAR_MIN == (char)-128 && CHAR_MAX == 127, "plain char");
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

void check_formats(int8_t a, uint16_t b, int32_t c, uint64_t d, uintptr_t e)
{
    print_values("%" PRId8 " %" PRIu16 " %" PRId32 " %" PRIx64 " %" PRIuPTR, a,
                 b, c, d, e);
    scan_values("%" SCNd8 " %" SCNu16 " %" SCNd32 " %" SCNx64 " %" SCNuPTR, &a,
                &b, &c, &d, &e);
}
