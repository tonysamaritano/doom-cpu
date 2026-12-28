// The ROM has already verified all executable code. Copy only the IWAD,
// into its final read-only data range, before allowing a game to start.
#include "foreground.h"
#include "launcher.h"
#include "menu.h"
#include "soc.h"
#include <stdbool.h>
#include <stdint.h>

extern const uint8_t __doom_wad_start[], __doom_wad_end[];

static bool progress(unsigned cells)
{
    menu_open(foreground_pixels(DASHBOARD));
    menu_splash(cells);
    menu_close();
    foreground_present(DASHBOARD, false);
    return foreground_idle(DASHBOARD);
}

static bool read_game(bool show)
{
    const volatile uint32_t *slot =
        (const volatile uint32_t *)(uintptr_t)(FLASH_BASE + FLASH_OFFSET);
    uintptr_t start = (uintptr_t)__doom_wad_start;
    uintptr_t end = (uintptr_t)__doom_wad_end;
    uintptr_t prefix = start - ROM0_BASE;
    uintptr_t bytes = (end - start + 3) & ~3u;
    if (start <= ROM0_BASE || (start & 3) || end <= start ||
        end > ROM0_BASE + ROM0_SIZE || prefix + 16 + bytes > FLASH_LIMIT ||
        slot[1] != prefix)
        return false;
    const volatile uint32_t *data = slot + 4 + prefix / 4;
    if (data[0] != FLASH_MAGIC || data[1] != bytes || data[2] != ~bytes)
        return false;
    uint32_t expected = data[3];
    volatile uint32_t *image = (volatile uint32_t *)start;
    unsigned words = bytes / 4;
    unsigned done = 0;
    // Keep the last cell dark until the complete DDR readback matches.
    for (unsigned cell = 0; cell < LOAD_CELLS - 1; ++cell)
    {
        show = show && progress(cell);
        unsigned limit = words * (cell + 1) / (LOAD_CELLS - 1);
        for (; done < limit; ++done)
            image[done] = data[4 + done];
    }
    show = show && progress(LOAD_CELLS - 1);
    uint32_t digest = 2166136261u;
    for (unsigned i = 0; i < words; ++i)
        digest = (digest ^ image[i]) * 16777619u;
    if (digest != expected)
        return false;
    if (show)
        progress(LOAD_CELLS);
    return true;
}

bool cold_load(bool bypass)
{
    bool show = !bypass && foreground_menu();
    if (show)
        for (unsigned i = 0; i < 256; ++i)
            foreground_color(DASHBOARD, i, menu_color(i));

    if (read_game(show))
        return true;
    if (show && foreground_idle(DASHBOARD))
    {
        menu_open(foreground_pixels(DASHBOARD));
        menu_bad_data();
        menu_close();
        foreground_present(DASHBOARD, false);
        foreground_idle(DASHBOARD);
    }
    return false;
}
