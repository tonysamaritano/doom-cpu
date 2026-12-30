// Simulated card only. Replace the socket producer, keep the real
// supervisor, DDR windows, installation policy, block driver and FAT.
// The short link uses one full chunk plus a tail. The whole link keeps
// the exact game length and all bytes. Never run these on a board.
#include "console_image.h"
#include "session.h"
#include "transfer.h"
#include <errno.h>
#include <stdio.h>
#include <string.h>

void __wrap_launcher_wait(bool bypass)
{
    (void)bypass;
    session_claim(TRANSFER);
}

int __wrap_transfer_receive(const struct upload *job)
{
    struct game_image image = builtin_image();
    if (job->size != image.size ||
        (image.size != 17921 && image.size != 4196020))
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
