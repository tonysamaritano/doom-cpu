#include <stdarg.h>
#include <stdint.h>

float check_f32_argument(float);
double check_f64_argument(double);
void check_promoted_argument(int, int, int, int, int, int, int, ...);

float call_f32(float value)
{
    return check_f32_argument(value);
}

double call_f64(double value)
{
    return check_f64_argument(value);
}

void call_with_promoted_argument(void)
{
    /* The constant promotes to double without a floating-point runtime call. */
    check_promoted_argument(1, 2, 3, 4, 5, 6, 7, -0x1.23456ap+4f, 0x13579bdfu);
}

int read_promoted_argument(int a, int b, int c, int d, int e, int f, int g, ...)
{
    va_list args;
    va_start(args, g);
    union
    {
        double value;
        uint64_t bits;
    } argument = {.value = va_arg(args, double)};
    unsigned int tail = va_arg(args, unsigned int);
    va_end(args);

    return a + b + c + d + e + f + g == 28 &&
           argument.bits == 0xc0323456a0000000ULL && tail == 0x13579bdfu;
}
