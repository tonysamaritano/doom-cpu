#include "transfer.h"
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static unsigned char expected[5 * 1024 * 1024], bytes[sizeof(expected)];
static size_t length;
static const char *mode;

static bool ready(unsigned port)
{
    printf("%u\n", port);
    fflush(stdout);
    return true;
}

static bool progress(size_t offset, size_t total)
{
    if (!strcmp(mode, "cancel") && offset)
        return false;
    return offset <= total && total == length;
}

static int commit(void)
{
    if (memcmp(expected, bytes, length))
        return -1;
    if (!strcmp(mode, "busy"))
        return -EBUSY;
    if (!strcmp(mode, "timeout"))
        return -ETIMEDOUT;
    puts("verified");
    return !strcmp(mode, "duplicate");
}

int main(int argc, char **argv)
{
    if (argc != 3)
        return 2;
    mode = argv[2];
    FILE *file = fopen(argv[1], "rb");
    if (!file)
        return 2;
    length = fread(expected, 1, sizeof(expected), file);
    if (!length || !feof(file) || fclose(file))
        return 2;
    struct upload job = {bytes, length, ready, progress, commit};
    int rc = transfer_receive(&job);
    if (!strcmp(mode, "repeat"))
    {
        if (rc != -ECANCELED || transfer_receive(&job))
            return 1;
        rc = transfer_receive(&job);
    }
    return rc < 0 ? 1 : 0;
}
