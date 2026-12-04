#include <stddef.h>
#include <stdint.h>
#include <string.h>

/* Volatile operand reads keep the tested arithmetic in the generated code. */
static int check_unsigned32(void)
{
    static const struct
    {
        uint32_t lhs, rhs, product, quotient, remainder;
    } cases[] = {
        {0xffffffffU, 2U, 0xfffffffeU, 0x7fffffffU, 1U},
        {0x80000011U, 37U, 0x80000275U, 0x03759f23U, 2U},
        {9U, 31U, 279U, 0U, 9U},
        {0U, 3U, 0U, 0U, 0U},
    };
    for (unsigned i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i)
    {
        const volatile uint32_t *lhs = &cases[i].lhs;
        const volatile uint32_t *rhs = &cases[i].rhs;
        uint32_t a = *lhs, b = *rhs;
        if (a * b != cases[i].product || a / b != cases[i].quotient ||
            a % b != cases[i].remainder)
            return 0;
    }
    return 1;
}

static int check_high_products(void)
{
    static const volatile uint32_t input_a = 0x81234567U, input_b = 0xfedcba98U;
    uint32_t a = input_a, b = input_b;
    uint64_t uu = (uint64_t)a * b;
    int64_t ss = (int64_t)(int32_t)a * (int32_t)b;
    int64_t su = (int64_t)(int32_t)a * b;
    return (uu >> 32) == 0x8090574cU && ((uint64_t)ss >> 32) == 0x90574dU &&
           ((uint64_t)su >> 32) == 0x81b39cb4U;
}

static int check_signed32(void)
{
    static const struct
    {
        int32_t lhs, rhs, quotient, remainder;
    } cases[] = {
        {INT32_MIN, 10, -214748364, -8},
        {-73, 7, -10, -3},
        {73, -7, -10, 3},
        {-73, -7, 10, -3},
    };
    for (unsigned i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i)
    {
        const volatile int32_t *lhs = &cases[i].lhs;
        const volatile int32_t *rhs = &cases[i].rhs;
        int32_t a = *lhs, b = *rhs;
        if (a / b != cases[i].quotient || a % b != cases[i].remainder)
            return 0;
    }
    return 1;
}

static int check_unsigned64(void)
{
    static const struct
    {
        uint64_t lhs, rhs, product, quotient, remainder;
    } cases[] = {
        {0xfedcba98abcdef01ULL, 0x100000003ULL, 0xa8641ecb0369cd03ULL,
         0xfedcba95ULL, 0xaf37bf42ULL},
        {0xfedcba98abcdef01ULL, 37ULL, 0xd5e6f810d4c38b25ULL,
         0x06e35efd35136753ULL, 2ULL},
        {9ULL, 0x100000003ULL, 0x90000001bULL, 0ULL, 9ULL},
        {0ULL, 7ULL, 0ULL, 0ULL, 0ULL},
    };
    for (unsigned i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i)
    {
        const volatile uint64_t *lhs = &cases[i].lhs;
        const volatile uint64_t *rhs = &cases[i].rhs;
        uint64_t a = *lhs, b = *rhs;
        if (a * b != cases[i].product || a / b != cases[i].quotient ||
            a % b != cases[i].remainder)
            return 0;
    }
    return 1;
}

static int check_signed64(void)
{
    static const struct
    {
        int64_t lhs, rhs, quotient, remainder;
    } cases[] = {
        {INT64_MIN, 10, -922337203685477580LL, -8},
        {-0x123456789abcdefLL, 0x100000003LL, -19088743, -2252471738LL},
        {73, -7, -10, 3},
        {-73, -7, 10, -3},
    };
    for (unsigned i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i)
    {
        const volatile int64_t *lhs = &cases[i].lhs;
        const volatile int64_t *rhs = &cases[i].rhs;
        int64_t a = *lhs, b = *rhs;
        if (a / b != cases[i].quotient || a % b != cases[i].remainder)
            return 0;
    }
    return 1;
}

/* RD32I can inline these shifts. Call the exported helpers as well. */
int64_t __ashldi3(int64_t value, int shift);
uint64_t __lshrdi3(uint64_t value, int shift);
int64_t __ashrdi3(int64_t value, int shift);

static int check_shifts(void)
{
    static const volatile int64_t input = -0x76543210fedcba99LL;
    static const struct
    {
        int count;
        uint64_t left, logical_right, arithmetic_right;
    } cases[] = {
        {0, 0x89abcdef01234567ULL, 0x89abcdef01234567ULL,
         0x89abcdef01234567ULL},
        {31, 0x8091a2b380000000ULL, 0x113579bdeULL, 0xffffffff13579bdeULL},
        {32, 0x0123456700000000ULL, 0x89abcdefULL, 0xffffffff89abcdefULL},
        {33, 0x02468ace00000000ULL, 0x44d5e6f7ULL, 0xffffffffc4d5e6f7ULL},
        {63, 0x8000000000000000ULL, 1ULL, UINT64_MAX},
    };
    for (unsigned i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i)
    {
        const volatile int *count = &cases[i].count;
        int shift = *count;
        int64_t value = input;
        if ((uint64_t)__ashldi3(value, shift) != cases[i].left ||
            __lshrdi3((uint64_t)value, shift) != cases[i].logical_right ||
            (uint64_t)__ashrdi3(value, shift) != cases[i].arithmetic_right ||
            ((uint64_t)value << shift) != cases[i].left ||
            ((uint64_t)value >> shift) != cases[i].logical_right ||
            (uint64_t)(value >> shift) != cases[i].arithmetic_right)
            return 0;
    }
    return 1;
}

/* Keep the reporting code small enough for the base profile's ROM. */
extern struct __llvm_libc_stdio_cookie __llvm_libc_stdout_cookie;
ptrdiff_t __llvm_libc_stdio_write(void *cookie, const char *buffer,
                                  size_t size);

void main(void)
{
    const char *message;
    if (!check_unsigned32())
        message = "Unsigned 32-bit arithmetic failed\n";
    else if (!check_high_products())
        message = "High product failed\n";
    else if (!check_signed32())
        message = "Signed 32-bit arithmetic failed\n";
    else if (!check_unsigned64())
        message = "Unsigned 64-bit arithmetic failed\n";
    else if (!check_signed64())
        message = "Signed 64-bit arithmetic failed\n";
    else if (!check_shifts())
        message = "64-bit shifts failed\n";
    else
        message = "Integer arithmetic OK\n";
    __llvm_libc_stdio_write(&__llvm_libc_stdout_cookie, message,
                            strlen(message));
}
