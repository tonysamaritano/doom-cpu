#pragma once

struct mallinfo
{
    unsigned arena, uordblks, fordblks, mxordblk, ordblks, aordblks;
};

static inline struct mallinfo mallinfo(void)
{
    return (struct mallinfo){8192, 3072, 5120, 1024, 9, 31};
}
