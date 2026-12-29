// Keep file objects in the supervisor's permanent image. The disposable
// game must never inherit a writer that outlives a display handoff.
#include "devices.h"
#include "indexed_frame.h"
#include <fcntl.h>
#include <nuttx/fs/fs.h>
#include <stddef.h>

static struct file panel, buttons, meter, perf;
static uint8_t *pixels;

uint8_t *devices_pixels(void)
{
    return pixels;
}

bool devices_counters(uint32_t counters[COUNTERS])
{
    const size_t bytes = COUNTERS * sizeof(*counters);
    return file_read(&perf, counters, bytes) == (ssize_t)bytes;
}

bool devices_panel(struct rd32_panel *info)
{
    return file_read(&panel, info, sizeof(*info)) == sizeof(*info);
}

bool devices_keys(struct rd32_keys *keys)
{
    return file_read(&buttons, keys, sizeof(*keys)) == sizeof(*keys);
}

bool devices_power(struct rd32_power *power)
{
    return file_read(&meter, power, sizeof(*power)) == sizeof(*power);
}

void devices_stop(void)
{
    pixels = NULL;
    if (perf.f_inode)
        file_close(&perf);
    if (meter.f_inode)
        file_close(&meter);
    if (buttons.f_inode)
        file_close(&buttons);
    if (panel.f_inode)
        file_close(&panel);
    rd32_devices_unregister();
}

bool devices_start(bool *bypass)
{
    struct rd32_panel info;
    struct rd32_keys keys;
    if (rd32_devices_register() < 0)
        return false;
    if (file_open(&panel, RD32_PANEL, O_RDWR) < 0 ||
        file_open(&buttons, RD32_BUTTONS, O_RDONLY) < 0 ||
        file_open(&meter, RD32_POWER, O_RDONLY) < 0 ||
        file_open(&perf, RD32_PERF, O_RDONLY) < 0 || !devices_panel(&info) ||
        !info.pixels || info.width != FRAME_WIDTH ||
        info.height != FRAME_HEIGHT || !devices_keys(&keys))
    {
        devices_stop();
        return false;
    }
    pixels = info.pixels;
    *bypass = (keys.pins & (1u << 3)) != 0;
    return true;
}
