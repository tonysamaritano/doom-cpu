#include "rd32_sd.h"
#include "rd32_soc.h"
#include <assert.h>
#include <errno.h>
#include <nuttx/config.h>
#include <nuttx/fs/fs.h>
#include <nuttx/mmcsd.h>
#include <nuttx/mutex.h>
#include <nuttx/spi/spi.h>
#include <sys/mount.h>

static volatile uint32_t *const registers = (volatile uint32_t *)SD_BASE;
static mutex_t bus = NXMUTEX_INITIALIZER;
static bool present;
static spi_mediachange_t change;
static void *context;

static int lock(struct spi_dev_s *spi, bool take)
{
    (void)spi;
    return take ? nxmutex_lock(&bus) : nxmutex_unlock(&bus);
}

static void select_card(struct spi_dev_s *spi, uint32_t id, bool selected)
{
    (void)spi;
    registers[SD_CONTROL / 4] = selected && present && id == SPIDEV_MMCSD(0);
}

static uint32_t frequency(struct spi_dev_s *spi, uint32_t requested)
{
    (void)spi;
    if (!requested)
        return 0;
    uint32_t cycles = (IRQ_TIMER_HZ / 2 - 1) / requested + 1;
    if (cycles > 256)
        return 0;
    if (cycles < 2)
        cycles = 2;
    registers[SD_DIVIDER / 4] = cycles - 1;
    return IRQ_TIMER_HZ / (2 * cycles);
}

static void mode(struct spi_dev_s *spi, enum spi_mode_e value)
{
    (void)spi;
    DEBUGASSERT(value == SPIDEV_MODE0);
}

static void bits(struct spi_dev_s *spi, int count)
{
    (void)spi;
    DEBUGASSERT(count == 8);
}

static uint8_t status(struct spi_dev_s *spi, uint32_t id)
{
    (void)spi;
    return present && id == SPIDEV_MMCSD(0) ? SPI_STATUS_PRESENT : 0;
}

// The read stalls until the last falling edge. The SPI port never waits
// for MISO, so all card response timeouts remain in the MMC/SD driver.
static uint32_t send_byte(struct spi_dev_s *spi, uint32_t value)
{
    (void)spi;
    registers[SD_DATA / 4] = value;
    return registers[SD_DATA / 4];
}

static void exchange(struct spi_dev_s *spi, const void *tx, void *rx,
                     size_t bytes)
{
    const uint8_t *src = tx;
    uint8_t *dst = rx;
    while (bytes--)
    {
        uint8_t value = send_byte(spi, src ? *src++ : 0xff);
        if (dst)
            *dst++ = value;
    }
}

static int on_change(struct spi_dev_s *spi, spi_mediachange_t callback,
                     void *arg)
{
    (void)spi;
    change = callback;
    context = arg;
    return 0;
}

static const struct spi_ops_s ops = {.lock = lock,
                                     .select = select_card,
                                     .setfrequency = frequency,
                                     .setmode = mode,
                                     .setbits = bits,
                                     .status = status,
                                     .send = send_byte,
                                     .exchange = exchange,
                                     .registercallback = on_change};
static struct spi_dev_s socket_bus = {.ops = &ops};

// NuttX 13.1.1 FAT opens the block device writable even for MS_RDONLY.
// Fence writes here. Latch a short I/O so a later FAT flush cannot resume
// on a replacement card. Only an explicit probe starts a new mount.
static struct inode *media;
static bool failed, writable, registered;

static int geometry(struct inode *node, struct geometry *geo)
{
    (void)node;
    if (!media || failed)
        return -ENODEV;
    int rc = media->u.i_bops->geometry(media, geo);
    if (rc < 0 || !geo->geo_available)
        failed = true;
    return rc;
}

static ssize_t read_blocks(struct inode *node, unsigned char *dst,
                           blkcnt_t first, unsigned count)
{
    (void)node;
    if (!media || failed)
        return -ENODEV;
    ssize_t n = media->u.i_bops->read(media, dst, first, count);
    if (n != (ssize_t)count)
        failed = true;
    return n;
}

static ssize_t write_blocks(struct inode *node, const unsigned char *src,
                            blkcnt_t first, unsigned count)
{
    (void)node;
    if (!media || failed)
        return -ENODEV;
    if (!writable)
        return -EROFS;
    ssize_t n = media->u.i_bops->write(media, src, first, count);
    if (n != (ssize_t)count)
        failed = true;
    return n;
}

static const struct block_operations slot = {
    .geometry = geometry, .read = read_blocks, .write = write_blocks};

void rd32_card_readonly(void)
{
    writable = false;
}

bool rd32_card_detach(void)
{
    if (media)
    {
        close_blockdriver(media);
        media = NULL;
    }
    present = false;
    if (change)
        change(context);
    select_card(&socket_bus, SPIDEV_MMCSD(0), false);
    return !failed;
}

int rd32_card_probe(bool writing)
{
    if (present)
        return -EBUSY;
    present = true;
    int rc = 0;
    if (change)
        change(context);
    else
        rc = mmcsd_spislotinitialize(0, 0, &socket_bus);
    failed = false;
    writable = writing;
    if (!rc && !registered)
    {
        rc = register_blockdriver(RD32_CARD, &slot, 0600, NULL);
        registered = !rc;
    }
    if (!rc)
        rc = open_blockdriver("/dev/mmcsd0", writing ? 0 : MS_RDONLY, &media);
    if (rc < 0)
        rd32_card_detach();
    return rc;
}
