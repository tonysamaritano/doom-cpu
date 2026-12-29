// Character devices for the indexed RD32 console. The launcher links these
// against the flat NuttX kernel. A read never consumes a button transition.
#include "indexed_frame.h"
#include "rd32_display.h"
#include "rd32_io.h"
#include "rd32_perf.h"
#include <errno.h>
#include <fcntl.h>
#include <nuttx/fs/fs.h>
#include <string.h>

static bool claimed;

static int panel_open(struct file *file)
{
    if ((file->f_oflags & O_ACCMODE) == O_RDONLY)
        return 0;
    if ((file->f_oflags & O_ACCMODE) != O_RDWR)
        return -EACCES;
    irqstate_t flags = enter_critical_section();
    bool busy = claimed;
    if (!busy)
    {
        claimed = true;
        file->f_priv = &claimed;
    }
    leave_critical_section(flags);
    return busy ? -EBUSY : 0;
}

static int panel_close(struct file *file)
{
    if (file->f_priv == &claimed)
    {
        irqstate_t flags = enter_critical_section();
        file->f_priv = NULL;
        claimed = false;
        leave_critical_section(flags);
    }
    return 0;
}

static ssize_t panel_read(struct file *file, char *buf, size_t n)
{
    struct rd32_panel info = {0};
    if (n < sizeof(info))
        return -EMSGSIZE;
    uint32_t status = rd32_panel_status();
    if (file->f_priv == &claimed)
        info.pixels = (uint8_t *)(uintptr_t)GRAPHICS_BASE;
    info.width = FRAME_WIDTH;
    info.height = FRAME_HEIGHT;
    info.net_frames = lcd[LCD_FRAMES];
    info.idle = rd32_panel_idle(status);
    info.panel_only = rd32_panel_only(status);
    memcpy(buf, &info, sizeof(info));
    return sizeof(info);
}

static ssize_t panel_write(struct file *file, const char *buf, size_t n)
{
    if (file->f_priv != &claimed)
        return -EACCES;
    if (n != PALETTE_SIZE)
        return -EINVAL;
    if (!rd32_panel_idle(rd32_panel_status()))
        return -EAGAIN;
    rd32_panel_palette((const uint8_t *)buf);
    return PALETTE_SIZE;
}

static int panel_ioctl(struct file *file, int cmd, unsigned long arg)
{
    (void)arg;
    if (cmd != RD32_PANEL_PRESENT)
        return -ENOTTY;
    if (file->f_priv != &claimed)
        return -EACCES;
    uint32_t status = rd32_panel_status();
    if (!rd32_panel_only(status))
        return -ENOTSUP;
    if (!rd32_panel_idle(status))
        return -EAGAIN;
    rd32_panel_present(false);
    return 0;
}

static ssize_t buttons_read(struct file *file, char *buf, size_t n)
{
    (void)file;
    struct rd32_keys keys = {0};
    if (n < sizeof(keys))
        return -EMSGSIZE;
    rd32_buttons_observe(&keys);
    memcpy(buf, &keys, sizeof(keys));
    return sizeof(keys);
}

static ssize_t perf_read(struct file *file, char *buf, size_t n)
{
    (void)file;
    uint32_t values[COUNTERS];
    if (n < sizeof(values))
        return -EMSGSIZE;
    rd32_perf_snapshot(values);
    memcpy(buf, values, sizeof(values));
    return sizeof(values);
}

static ssize_t power_read(struct file *file, char *buf, size_t n)
{
    (void)file;
    struct rd32_power sample = {0};
    if (n < sizeof(sample))
        return -EMSGSIZE;
    int result = rd32_power_snapshot(&sample);
    if (result < 0)
        return result;
    memcpy(buf, &sample, sizeof(sample));
    return sizeof(sample);
}

static const struct
{
    const char *path;
    struct file_operations ops;
} devices[] = {
    {RD32_PANEL,
     {.open = panel_open,
      .close = panel_close,
      .read = panel_read,
      .write = panel_write,
      .ioctl = panel_ioctl}},
    {RD32_BUTTONS, {.read = buttons_read}},
    {RD32_POWER, {.read = power_read}},
    {RD32_PERF, {.read = perf_read}},
};

// Boot is single threaded. Roll back only registrations we own.
static unsigned registered;

void rd32_devices_unregister(void)
{
    while (registered)
        unregister_driver(devices[--registered].path);
}

int rd32_devices_register(void)
{
    if (registered)
        return -EALREADY;
    for (; registered < sizeof(devices) / sizeof(devices[0]); ++registered)
    {
        const struct file_operations *ops = &devices[registered].ops;
        int result = register_driver(devices[registered].path, ops,
                                     ops->write ? 0600 : 0444, NULL);
        if (result < 0)
        {
            rd32_devices_unregister();
            return result;
        }
    }
    return 0;
}
