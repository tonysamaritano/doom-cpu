// Exercise the real file operations with a bounded inode table. The RTL
// check separately verifies that the pinned NuttX VFS exposes the devices.
#include "devices.h"
#include "indexed_frame.h"
#include "lcd.h"
#include "rd32_io.h"
#include <errno.h>
#include <fcntl.h>
#include <nuttx/fs/fs.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define check(expr)                                                            \
    do                                                                         \
    {                                                                          \
        if (!(expr))                                                           \
        {                                                                      \
            fprintf(stderr, "device check %d: %s\n", __LINE__, #expr);         \
            exit(1);                                                           \
        }                                                                      \
    } while (0)

uint8_t doom_framebuffer[FRAME_SIZE];

static struct
{
    const char *path;
    const struct file_operations *ops;
} nodes[4];
static int registered, opened, fail_register = -1, fail_open = -1;

int register_driver(const char *path, const struct file_operations *ops,
                    mode_t mode, void *priv)
{
    check(!priv && ops && ops->read);
    check(mode == (ops->write ? 0600 : 0444));
    if (registered == fail_register)
        return -ENOMEM;
    check(registered < 4);
    nodes[registered].path = path;
    nodes[registered++].ops = ops;
    return 0;
}

int unregister_driver(const char *path)
{
    check(!opened && registered && !strcmp(nodes[registered - 1].path, path));
    --registered;
    return 0;
}

int file_open(struct file *file, const char *path, int mode, ...)
{
    *file = (struct file){.f_oflags = mode};
    if (opened == fail_open)
        return -ENOMEM;
    for (int i = 0; i < registered; ++i)
    {
        if (strcmp(nodes[i].path, path))
            continue;
        const struct file_operations *ops = nodes[i].ops;
        int result = ops->open ? ops->open(file) : 0;
        if (!result)
        {
            file->f_inode = ops;
            ++opened;
        }
        return result;
    }
    return -ENOENT;
}

int file_close(struct file *file)
{
    check(opened && file->f_inode);
    if (file->f_inode->close)
        check(!file->f_inode->close(file));
    file->f_inode = NULL;
    --opened;
    return 0;
}

ssize_t file_read(struct file *file, void *buf, size_t n)
{
    check(file->f_inode && file->f_inode->read);
    return file->f_inode->read(file, buf, n);
}

void rd32_buttons_observe(struct rd32_keys *keys)
{
    keys->pins = pins;
    keys->held = 64;
    keys->changed = 123;
    keys->peak = 37;
    keys->resyncs = 4;
}

void test_devices(void)
{
    bool bypass = false;
    for (int i = 0; i < 4; ++i)
    {
        fail_register = i;
        check(!devices_start(&bypass) && !opened && !registered);
        fail_register = -1;
        fail_open = i;
        check(!devices_start(&bypass) && !opened && !registered);
        fail_open = -1;
    }
    registers[LCD_STATUS] = LCD_IDLE | LCD_HAS_PANEL_ONLY;
    pins = 8;
    check(devices_start(&bypass) && bypass && opened == 4);
    check(rd32_devices_register() == -EALREADY);
    check(devices_pixels() == doom_framebuffer);
    struct rd32_keys keys;
    check(devices_keys(&keys) && keys.held == 64 && keys.changed == 123 &&
          keys.pins == 8);
    struct file file;
    struct rd32_panel panel;
    check(file_open(&file, RD32_PANEL, O_RDWR) == -EBUSY);
    check(!file_open(&file, RD32_PANEL, O_RDONLY));
    check(file_read(&file, &panel, sizeof(panel)) == sizeof(panel));
    check(!panel.pixels && panel.idle && panel.panel_only);
    check(file.f_inode->ioctl(&file, RD32_PANEL_PRESENT, 0) == -EACCES);
    check(!file_close(&file));
    check(file_open(&file, RD32_PANEL, O_RDWR) == -EBUSY);
    const char *paths[] = {RD32_PANEL, RD32_BUTTONS, RD32_POWER, RD32_PERF};
    for (unsigned i = 0; i < 4; ++i)
    {
        char byte = 17;
        check(!file_open(&file, paths[i], O_RDONLY));
        check(file_read(&file, &byte, 1) == -EMSGSIZE && byte == 17);
        check(!file_close(&file));
    }
    struct rd32_power sample;
    check(!file_open(&file, RD32_POWER, O_RDONLY));
    check(file_read(&file, &sample, sizeof(sample)) == -ENODEV);
    check(!file_close(&file));
    devices_stop();
    check(!opened && !registered && !devices_pixels());
    check(!rd32_devices_register());
    check(!file_open(&file, RD32_PANEL, O_RDWR));
    const struct file_operations *ops = file.f_inode;
    registers[LCD_STATUS] = LCD_HAS_PANEL_ONLY;
    char palette[PALETTE_SIZE] = {0};
    palette[PALETTE_SIZE - 1] = (char)255;
    check(ops->write(&file, palette, sizeof(palette)) == -EAGAIN);
    check(ops->ioctl(&file, RD32_PANEL_PRESENT, 0) == -EAGAIN);
    registers[LCD_STATUS] |= LCD_IDLE;
    check(ops->write(&file, palette, 7) == -EINVAL);
    check(ops->write(&file, palette, sizeof(palette)) == PALETTE_SIZE);
    check(registers[LCD_PALETTE] == (255u << 16 | 31u));
    check(ops->ioctl(&file, 0, 0) == -ENOTTY);
    check(!ops->ioctl(&file, RD32_PANEL_PRESENT, 0));
    check(registers[LCD_PRESENT] == LCD_PRESENT_PANEL_ONLY);
    check(!file_close(&file));
    rd32_devices_unregister();
    pins = 0;
    check(devices_start(&bypass) && !bypass);
}
