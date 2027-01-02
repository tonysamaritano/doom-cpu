#include "volume.h"
#include "console_image.h"
#include "rd32_sd.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <nuttx/fs/fs.h>
#include <stdio.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <unistd.h>

// Only the supervisor changes mounts. After a failed probe, wait for an
// explicit scan instead of delaying every trip back to Home.
static enum
{
    IDLE,
    MOUNTED,
    UNAVAILABLE
} state;

// In NuttX 13.1.1 MS_RDONLY only affects block driver lookup. Refusing
// writes there is too late to protect the FAT directory cache. Keep the
// storage kernel's single FAT mount readable by NSH, but reserve creation
// for the supervisor during a verified upload or game save.
extern const struct mountpt_operations __real_g_fat_operations;
struct mountpt_operations __wrap_g_fat_operations;
static pid_t writer = -1;

static int card_open(struct file *file, const char *path, int flags,
                     mode_t mode)
{
    if ((flags & (O_ACCMODE | O_CREAT | O_TRUNC | O_APPEND)) &&
        getpid() != writer)
        return -EROFS;
    return __real_g_fat_operations.open(file, path, flags, mode);
}

static int card_mkdir(struct inode *mountpoint, const char *path, mode_t mode)
{
    if (getpid() != writer)
        return -EROFS;
    return __real_g_fat_operations.mkdir(mountpoint, path, mode);
}

static void card_operations(void)
{
    struct mountpt_operations *ops = &__wrap_g_fat_operations;
    if (ops->open)
        return;
    *ops = __real_g_fat_operations;
    ops->open = card_open;
    ops->mkdir = card_mkdir;
    ops->unlink = NULL;
    ops->rename = NULL;
    ops->rmdir = NULL;
    ops->chstat = NULL;
    ops->fchstat = NULL;
}

// Fixed 8.3 slots. A torn or conflicting file occupies its name forever.
// The operator can manage the card on a PC. Never rename or truncate it.
const char *const sd_games[SD_SLOTS] = {
    SD_LIBRARY "/DOOM1.WAD",    SD_LIBRARY "/DOOM1A.WAD",
    SD_LIBRARY "/DOOM1B.WAD",   SD_LIBRARY "/DOOM1C.WAD",
    SD_LIBRARY "/DOOM.WAD",     SD_LIBRARY "/DOOMA.WAD",
    SD_LIBRARY "/DOOMB.WAD",    SD_LIBRARY "/DOOMC.WAD",
    SD_LIBRARY "/DOOM2.WAD",    SD_LIBRARY "/DOOM2A.WAD",
    SD_LIBRARY "/DOOM2B.WAD",   SD_LIBRARY "/DOOM2C.WAD",
    SD_LIBRARY "/HERETIC.WAD",  SD_LIBRARY "/HERETICA.WAD",
    SD_LIBRARY "/HERETICB.WAD", SD_LIBRARY "/HERETICC.WAD"};

static uint32_t le32(const uint8_t *p)
{
    return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24;
}

// The NuttX vfat driver also accepts FAT12/16. Limit the console to a
// FAT32 volume at sector zero or a single FAT32 primary partition.
static bool fat32(const uint8_t *p)
{
    return p[510] == 0x55 && p[511] == 0xaa && p[11] == 0 && p[12] == 2 &&
           p[13] && !(p[13] & (p[13] - 1)) && p[16] && !p[17] && !p[18] &&
           !p[19] && !p[20] && !p[22] && !p[23] && le32(p + 36) &&
           le32(p + 44) >= 2;
}

static int inspect(struct inode *disk, struct volume *info)
{
    const struct block_operations *ops = disk->u.i_bops;
    struct geometry geo;
    if (ops->geometry(disk, &geo) < 0 || !geo.geo_available ||
        geo.geo_sectorsize != 512)
        return -ENODEV;
    info->capacity_mb = geo.geo_nsectors / 2048;
    uint8_t sector[512];
    if (ops->read(disk, sector, 0, 1) != 1)
        return -EIO;
    uint32_t count = geo.geo_nsectors;
    if (!fat32(sector))
    {
        if (sector[510] != 0x55 || sector[511] != 0xaa ||
            (sector[450] != 11 && sector[450] != 12))
            return -EINVAL;
        uint32_t start = le32(sector + 454);
        count = le32(sector + 458);
        if (!start || start >= geo.geo_nsectors || !count ||
            count > geo.geo_nsectors - start)
            return -EINVAL;
        if (ops->read(disk, sector, start, 1) != 1)
            return -EIO;
        if (!fat32(sector))
            return -EINVAL;
    }
    uint32_t length = le32(sector + 32);
    uint32_t reserve = sector[14] | sector[15] << 8;
    uint32_t table = le32(sector + 36);
    if (!reserve || length > count || length <= reserve ||
        table > (length - reserve) / sector[16])
        return -EINVAL;
    uint32_t clusters = (length - reserve - table * sector[16]) / sector[13];
    return clusters >= 65525 && table >= (clusters + 129) / 128 &&
                   le32(sector + 44) < clusters + 2
               ? 0
               : -EINVAL;
}

int volume_close(void)
{
    if (state != MOUNTED)
        return 0;
    if (umount(SD_ROOT) < 0)
    {
        // A reader can keep a transfer mount busy after the writer exits.
        rd32_card_readonly();
        return -errno;
    }
    state = IDLE;
    return rd32_card_detach() ? 0 : -ENODEV;
}

static int attach(struct volume *info, bool writable)
{
    *info = (struct volume){0};
    // A failed previous card can be replaced after a successful unmount.
    if (volume_close() < 0 && state == MOUNTED)
        return -EBUSY;
    state = UNAVAILABLE;
    card_operations();
    int rc = rd32_card_probe(writable);
    if (rc < 0)
        return rc;
    struct inode *disk;
    rc = open_blockdriver(RD32_CARD, MS_RDONLY, &disk);
    if (rc >= 0)
    {
        rc = inspect(disk, info);
        close_blockdriver(disk);
    }
    if (rc >= 0 &&
        mount(RD32_CARD, SD_ROOT, "vfat", writable ? 0 : MS_RDONLY, NULL) < 0)
        rc = -errno;
    if (rc < 0)
        rd32_card_detach();
    else
        state = MOUNTED;
    return rc;
}

// Leave the root available to NSH even when DOOMOS is absent or invalid.
// A later library operation must unmount and reprobe the card first.
bool volume_home(void)
{
    struct volume info;
    if (state == IDLE)
        attach(&info, false);
    return state == MOUNTED;
}

int volume_mount(struct volume *info, bool writable)
{
    int rc = attach(info, writable);
    if (rc < 0)
        return rc;
    struct statfs fs;
    if (statfs(SD_ROOT, &fs) < 0)
        rc = -errno;
    else
    {
        info->cluster_size = fs.f_bsize;
        info->free_bytes = (uint64_t)fs.f_bsize * fs.f_bavail;
    }
    struct stat st;
    if (stat(SD_LIBRARY, &st) < 0)
    {
        if (errno != ENOENT)
            rc = -errno;
    }
    else if (!S_ISDIR(st.st_mode))
        rc = -ENOTDIR;
    else
    {
        info->folder = true;
        for (unsigned i = 0; !rc && i < SD_SLOTS; ++i)
        {
            if (stat(sd_games[i], &st) == 0)
            {
                info->occupied |= 1u << i;
                if (S_ISREG(st.st_mode) &&
                    st.st_size == (off_t)edition_info(i / SLOTS_PER_GAME).size)
                    info->candidates |= 1u << i;
            }
            else if (errno != ENOENT)
                rc = -errno;
        }
    }
    if (rc < 0)
        volume_close();
    return rc;
}

void volume_report(const struct volume *info)
{
    printf("SD FAT32 %u MiB free %u MiB game %s\n", info->capacity_mb,
           (unsigned)(info->free_bytes >> 20),
           info->candidates ? "candidate" : "absent");
    DIR *root = opendir(SD_ROOT);
    if (!root)
        return;
    for (unsigned i = 0; i < 20; ++i)
    {
        struct dirent *entry = readdir(root);
        if (!entry)
            break;
        printf("SD entry %.32s\n", entry->d_name);
    }
    closedir(root);
}

int volume_space(const struct volume *info, size_t size, enum edition id)
{
    if ((unsigned)id >= EDITIONS)
        return -EINVAL;
    unsigned slots = ((1u << SLOTS_PER_GAME) - 1) << (id * SLOTS_PER_GAME);
    if ((info->occupied & slots) == slots)
        return -EEXIST;
    uint64_t need = size;
    if (!info->folder)
        need += info->cluster_size;
    return need > info->free_bytes ? -ENOSPC : 0;
}

static int write_file(const char *path, int flags, const uint8_t *bytes,
                      size_t size, image_progress progress)
{
    int fd = open(path, flags | O_WRONLY, 0644);
    if (fd < 0)
        return -errno;
    int rc = 0;
    size_t done = 0;
    while (done < size)
    {
        if (progress && !progress(done, size))
        {
            rc = -ECANCELED;
            break;
        }
        size_t n = size - done;
        if (n > 16384)
            n = 16384;
        ssize_t written = write(fd, bytes + done, n);
        if (written != (ssize_t)n)
        {
            rc = written < 0 ? -errno : -EIO;
            break;
        }
        done += n;
    }
    // NuttX fat_close can lose the status of its own flush.
    // Even a successful sync still needs remount and readback.
    if (!rc && fsync(fd) < 0)
        rc = -errno;
    if (close(fd) < 0 && !rc)
        rc = -errno;
    return rc;
}

static int save_directory(const char *path, bool create)
{
    struct stat st;
    if (stat(path, &st) == 0)
        return S_ISDIR(st.st_mode) ? 0 : -ENOTDIR;
    if (!create || errno != ENOENT)
        return -errno;
    writer = getpid();
    int rc = mkdir(path, 0755) < 0 ? -errno : 0;
    writer = -1;
    return rc;
}

int volume_saves(bool writable)
{
    struct volume info;
    int rc = attach(&info, writable);
    if (rc)
        return rc;
    // FAT reports ENOTDIR for an absent intermediate component. Check
    // each directory before searching for a slot on a fresh card.
    rc = save_directory(SD_LIBRARY, writable);
    if (!rc)
        rc = save_directory(SD_SAVES, writable);
    if (rc)
        volume_close();
    return rc;
}

int volume_save(const char *path, bool replace, const uint8_t *bytes,
                size_t size)
{
    writer = getpid();
    int rc = write_file(path, replace ? O_TRUNC : O_CREAT | O_EXCL, bytes, size,
                        NULL);
    writer = -1;
    return rc;
}

int volume_store(const uint8_t *bytes, size_t size, enum edition id,
                 unsigned *slot, image_progress progress)
{
    struct volume info;
    int rc = volume_mount(&info, true);
    if (rc)
        return rc;
    rc = volume_space(&info, size, id);
    unsigned i = id * SLOTS_PER_GAME;
    while (!rc && (info.occupied & (1u << i)))
        ++i;
    writer = getpid();
    if (!rc && !info.folder && mkdir(SD_LIBRARY, 0755) < 0)
        rc = -errno;
    if (!rc)
        rc = write_file(sd_games[i], O_CREAT | O_EXCL, bytes, size, progress);
    writer = -1;
    if (volume_close() < 0)
        rc = -EBUSY;
    if (!rc)
        *slot = i;
    return rc;
}
