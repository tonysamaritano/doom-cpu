// Simulated card only. Replace the socket producer, keep the real
// supervisor, DDR windows, installation policy, block driver and FAT.
// The short link uses one full chunk plus a tail. The whole link keeps
// the exact game length and all bytes. Never run these on a board.
#include "console_image.h"
#include "edition.h"
#include "session.h"
#include "transfer.h"
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

// Expire a simulated save as soon as hashing calls the progress hook.
static unsigned advance;
int __real_clock_gettime(clockid_t id, struct timespec *time);
int __wrap_clock_gettime(clockid_t id, struct timespec *time)
{
    int rc = __real_clock_gettime(id, time);
    if (advance && advance++ > 1 && id == CLOCK_MONOTONIC)
        time->tv_sec += 300;
    return rc;
}

void __wrap_launcher_wait(bool bypass)
{
    (void)bypass;
    session_claim(TRANSFER);
}

int __wrap_transfer_receive(const struct upload *job)
{
    struct game_image image = builtin_image();
    if (job->capacity < image.size ||
        (image.size != 17921 && image.size != 4196020))
        return -EINVAL;
    if (job->select("OTHER.WAD") || job->select("folder/DOOM2.WAD") ||
        job->select("DOOM2.WAD") != (int)edition_info(DOOM_II).size)
        return -EINVAL;
    advance = 1;
    int expired = job->commit();
    advance = 0;
    if (expired != -ETIMEDOUT ||
        job->select("doom.wad") != (int)edition_info(ULTIMATE).size ||
        job->select("HERETIC.WAD") != (int)edition_info(HERETIC).size ||
        job->select("DOOM1.WAD") != (int)image.size)
        return -EINVAL;
    memcpy(job->bytes, image.bytes, image.size);
    job->bytes[image.size - 1] ^= 1;
    if (job->commit() != -ENOEXEC)
        return -EINVAL;
    job->bytes[image.size - 1] ^= 1;
    int rc = job->commit();
    printf("SD commit %d\n", rc);
    return rc;
}
