#include <stdio.h>

void main(void)
{
    printf("%d %s %llx %*c %llu %%\n", -7, "RD32I", 0x123456789abcdef0ULL, 1,
           'A', 4294967297ULL);
}
