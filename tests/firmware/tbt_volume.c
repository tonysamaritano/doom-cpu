// Linked only into the simulated card test. Exercise the real FS twice
// across removal and reprobe. Never run this guest against operator media.
#include "session.h"
#include "volume.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static uint8_t sent[16384 + 1537], received[1537];
static bool cancel(size_t n, size_t bytes)
{
    return n < bytes / 2;
}

static int check(void)
{
    for (size_t i = 0; i < sizeof(sent); ++i)
        sent[i] = (uint8_t)(i * 31 + 17);
    unsigned slot;
    int rc = volume_store(sent, sizeof(sent), &slot, cancel);
    if (rc != -ECANCELED)
        return rc ? rc : -101;
    rc = volume_store(sent, sizeof(received), &slot, NULL);
    if (rc || slot != 1)
        return rc ? rc : -102;
    struct volume info;
    rc = volume_mount(&info, false);
    if (rc)
        return rc;
    if (info.candidates || info.occupied != 3)
        return -103;
    // A reader in NSH must block the transition to a writable mount.
    int fd = open(sd_games[slot], O_RDONLY);
    if (fd < 0)
        return -errno;
    rc = volume_mount(&info, true);
    if (close(fd) || rc != -EBUSY)
        return -105;
    rc = image_read(sd_games[slot], received, sizeof(received),
                    sizeof(received), NULL);
    if (rc)
        return rc;
    if (volume_close() || memcmp(sent, received, sizeof(received)))
        return -104;
    return 0;
}

void __wrap_launcher_wait(bool bypass)
{
    (void)bypass;
    int rc = check();
    printf("SD test %d\n", rc);
    // Reprobe from idle after a cut. Even a complete short test file must
    // not be considered a candidate. Return through the real Home path.
    struct volume info;
    if (!volume_mount(&info, false))
    {
        if (!info.candidates && !volume_close())
            puts("SD remounted clean");
    }
    session_claim(INSPECT);
}
