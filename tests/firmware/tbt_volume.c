// Linked only into the simulated card test. Exercise the real FS twice
// across removal and reprobe. Never run this guest against operator media.
#include "rd32_sd.h"
#include "session.h"
#include "volume.h"
#include <errno.h>
#include <fcntl.h>
#include <nuttx/fs/fs.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <unistd.h>

static uint8_t sent[16384 + 1537], received[1537];
static bool cancel(size_t n, size_t bytes)
{
    return n < bytes / 2;
}

// The synthetic card has a 512-byte sector at the start of its first
// file. Reuse its bytes to test the block driver independently of FAT.
static ssize_t write_sector(void)
{
    struct inode *disk;
    int rc = open_blockdriver(RD32_CARD, MS_RDONLY, &disk);
    if (rc < 0)
        return rc;
    ssize_t n = disk->u.i_bops->write(disk, received, 2082, 1);
    close_blockdriver(disk);
    return n;
}

static int check_fence(void)
{
    // Two chunks of zeroes. This test uses no commercial game data.
    static const uint8_t pin[] = {
        0x87, 0xa1, 0xcc, 0x4d, 0x1c, 0x33, 0xd5, 0x37, 0x6e, 0x73, 0xf,
        0xb3, 0xe8, 0x63, 0xa1, 0xd2, 0x60, 0x91, 0xea, 0x83, 0x6,  0x30,
        0x4,  0xef, 0xb0, 0xb7, 0x52, 0xe4, 0x6f, 0xe,  0x1,  0x19};
    struct release fixture = {"test.wad", "Fixture", sizeof(sent), pin};
    if (edition_verify(fixture, sent, sizeof(sent), NULL) ||
        edition_verify(fixture, sent, sizeof(sent), cancel) != -ECANCELED)
        return -109;
    sent[sizeof(sent) - 1] = 1;
    if (edition_verify(fixture, sent, sizeof(sent), NULL) != -ENOEXEC)
        return -110;
    struct volume info = {.occupied = 0xf0, .free_bytes = 1024, .folder = true};
    if (volume_space(&info, 10, ULTIMATE) != -EEXIST ||
        volume_space(&info, 1025, DOOM_II) != -ENOSPC ||
        volume_space(&info, 1024, DOOM_II))
        return -111;
    if (write_sector() != -EROFS || volume_mount(&info, true))
        return -106;
    int fd = open(sd_games[0], O_RDONLY);
    if (fd < 0)
        return -errno;
    bool busy = read(fd, received, 512) == 512 && volume_close() == -EBUSY;
    if (close(fd) || !busy || write_sector() != -EROFS)
        return -107;

    // The simulator removes the card on the first permitted write.
    // Subsequent requests must stop at the driver until a new probe.
    if (volume_mount(&info, true) || write_sector() >= 0 ||
        write_sector() != -ENODEV || volume_close() != -ENODEV)
        return -108;
    return 0;
}

static int check(void)
{
    for (size_t i = 0; i < sizeof(sent); ++i)
        sent[i] = (uint8_t)(i * 31 + 17);
    unsigned slot;
    int rc = volume_store(sent, sizeof(sent), SHAREWARE, &slot, cancel);
    if (rc != -ECANCELED)
        return rc ? rc : -101;
    rc = volume_store(sent, sizeof(received), SHAREWARE, &slot, NULL);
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
    int rc = bypass ? check() : check_fence();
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
