#include <stdint.h>

__attribute__((noinline)) uint32_t sum_until_zero(const uint32_t *values)
{
    uint32_t sum = 0;
    uint32_t value;

    while ((value = *values++) != 0)
        sum += value;

    return sum;
}

void sum_to_sram(const uint32_t *values, volatile uint32_t *result)
{
    *result = sum_until_zero(values);
}
