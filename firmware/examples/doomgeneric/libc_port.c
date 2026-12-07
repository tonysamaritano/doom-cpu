/* SPDX-License-Identifier: GPL-2.0-or-later */
#include <errno.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

_Noreturn void benchmark_failed(void);

double fabs(double value)
{
    uint64_t bits;
    _Static_assert(sizeof(value) == sizeof(bits), "RD32I binary64 ABI");
    memcpy(&bits, &value, sizeof(bits));
    bits &= UINT64_C(0x7fffffffffffffff);
    memcpy(&value, &bits, sizeof(bits));
    return value;
}

/* The headless board has no filesystem. The WAD uses its own ROM backend. */
FILE *fopen(const char *path, const char *mode)
{
    (void)path;
    (void)mode;
    errno = ENOENT;
    return NULL;
}

int fclose(FILE *file)
{
    (void)file;
    errno = EBADF;
    return EOF;
}

int fflush(FILE *file)
{
    (void)file;
    /* The bare-metal console writes directly to its platform hook. */
    return 0;
}

int fseek(FILE *file, long offset, int origin)
{
    (void)file;
    (void)offset;
    (void)origin;
    errno = EBADF;
    return -1;
}

long ftell(FILE *file)
{
    (void)file;
    errno = EBADF;
    return -1;
}

size_t fread(void *data, size_t size, size_t count, FILE *file)
{
    (void)data;
    (void)size;
    (void)count;
    (void)file;
    errno = EBADF;
    return 0;
}

size_t fwrite(const void *data, size_t size, size_t count, FILE *file)
{
    (void)data;
    (void)size;
    (void)count;
    (void)file;
    errno = EBADF;
    return 0;
}

int remove(const char *path)
{
    (void)path;
    errno = EROFS;
    return -1;
}

int rename(const char *old_path, const char *new_path)
{
    (void)old_path;
    (void)new_path;
    errno = EROFS;
    return -1;
}

int mkdir(const char *path, mode_t mode)
{
    (void)path;
    (void)mode;
    errno = EROFS;
    return -1;
}

int system(const char *command)
{
    if (!command)
        return 0;
    errno = EPERM;
    return -1;
}

_Noreturn void exit(int status)
{
    (void)status;
    benchmark_failed();
}
