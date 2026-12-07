#include <stdint.h>
#include <stdio.h>

static int check_fixed(void)
{
    static const volatile struct
    {
        int32_t lhs, rhs;
        uint32_t product;
        int32_t quotient;
    } cases[] = {
        {0, 0, 0, INT32_MAX},
        {1, 0, 0, INT32_MAX},
        {-1, 0, 0, INT32_MIN},
        {1, -1, UINT32_MAX, -65536},
        {-2, 3, UINT32_MAX, -43690},
        {2, -3, UINT32_MAX, -43690},
        {-2, -3, 0, 43690},
        {16383, 1, 0, 1073676288},
        {16384, 1, 0, INT32_MAX},
        {-16384, 1, UINT32_MAX, INT32_MIN},
        {INT32_MAX, INT32_MAX, 0xffff0000U, 65536},
        {INT32_MIN, INT32_MIN, 0, 65536},
        {0, INT32_MIN, 0, 0},
        {INT32_MAX, INT32_MIN, 32768, -65535},
        {INT32_MIN, -1, 32768, INT32_MAX},
        {INT32_MIN, 1, 0xffff8000U, INT32_MIN},
        {INT32_MIN, 131072, 0, INT32_MIN},
        {INT32_MIN, 131073, 0xffff8000U, -1073733632},
        {INT32_MIN, -131073, 32768, 1073733632},
    };
    for (unsigned i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i)
    {
        int32_t a = cases[i].lhs, b = cases[i].rhs;
        if ((uint32_t)__builtin_rd32i_d_fixmul(a, b) != cases[i].product ||
            __builtin_rd32i_d_fixdiv(a, b) != cases[i].quotient)
            return 0;
    }
    return 1;
}

static int check_spot(void)
{
    static const volatile uint32_t position =
        (0x2aU << 26) | (0x15U << 10) | 0x03ff03ffU;
    return __builtin_rd32i_d_spot(position) == 0x56aU;
}

static int check_indexed_load(void)
{
    static uint8_t pixels[] = {0x19, 0x80, 0x5a, 0xe7};
    static const volatile unsigned int offset = 1;
    unsigned int index = offset;
    if (__builtin_rd32i_d_lbux(pixels, index) != 0x80U)
        return 0;

    pixels[1] = 0xa5;
    return __builtin_rd32i_d_lbux(pixels, index) == 0xa5U &&
           __builtin_rd32i_d_lbux(pixels + 1, -index) == 0x19U;
}

void main(void)
{
    if (!check_fixed())
        puts("D fixed-point arithmetic failed");
    else if (!check_spot())
        puts("D spot extraction failed");
    else if (!check_indexed_load())
        puts("D indexed load failed");
    else
        puts("D Tier 1 OK");
}
