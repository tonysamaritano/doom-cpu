#include "transfer.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>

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
    return offset <= total &&
           (total == length || (!offset && total == sizeof(bytes)));
}

static int select_game(const char *name)
{
    if (!strcmp(mode, "heretic"))
        return !strcmp(name, "HERETIC.WAD") ? (int)length : 0;
    if (!strcasecmp(name, "DOOM.WAD"))
        return -ENOSPC;
    if (!strcasecmp(name, "DOOM2.WAD"))
        return -EEXIST;
    return !strcasecmp(name, "DOOM1.WAD") ? (int)length : 0;
}

static int commit(void)
{
    if (memcmp(expected, bytes, length))
        return -1;
    if (!strcmp(mode, "busy"))
        return -EBUSY;
    if (!strcmp(mode, "timeout"))
        return -ETIMEDOUT;
    if (!strcmp(mode, "delayed"))
        sleep(65);
    puts("verified");
    return !strcmp(mode, "duplicate");
}

static int descriptors(void)
{
    // A single receiver opens at most three sockets at once. Check the
    // low descriptors in this single-threaded child before it can exit.
    int count = 0;
    for (int fd = 0; fd < 64; ++fd)
        count += fcntl(fd, F_GETFD) >= 0;
    return count;
}

static int receive(struct upload *job)
{
    int before = descriptors();
    int rc = transfer_receive(job);
    if (before != descriptors())
        exit(2);
    return rc;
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
    struct upload job = {bytes,    sizeof(bytes), ready,
                         progress, commit,        select_game};
    int rc = receive(&job);
    if (!strcmp(mode, "repeat"))
    {
        if (rc != -ECANCELED || receive(&job))
            return 1;
        rc = receive(&job);
    }
    if (!strcmp(mode, "deadline"))
        return rc == -ETIMEDOUT ? 1 : 2;
    if (!strcmp(mode, "peer"))
        return rc == -EACCES ? 1 : 2;
    if (!strcmp(mode, "line"))
        return rc == -E2BIG ? 1 : 2;
    if (!strcmp(mode, "cancel"))
        return rc == -ECANCELED ? 1 : 2;
    return rc < 0 ? 1 : 0;
}
