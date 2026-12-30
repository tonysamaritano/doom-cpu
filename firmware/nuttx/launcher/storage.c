#include "storage.h"
#include "foreground.h"
#include "launcher.h"
#include "menu.h"
#include "volume.h"
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern uint8_t __iwad_start[], __iwad_end[];

int storage_request(const char *command)
{
    enum session_state next;
    if (!strcmp(command, "card"))
        next = INSPECT;
    else if (!strcmp(command, "sd"))
        next = LIBRARY;
    else
    {
        puts("Usage: doom [quit|card|sd]");
        return EXIT_FAILURE;
    }
    if (session_claim(next))
        return EXIT_SUCCESS;
    puts("Console busy");
    return EXIT_FAILURE;
}

// Only the supervisor runs the library. Shell operations also work with
// SW2 set, before any framebuffer has been assigned to the dashboard.
static bool visible;
static enum library_item item;
static char space[24];
static unsigned cells;
static const char *activity, *status;
static char label[32];

static bool draw(void)
{
    if (!visible)
        return true;
    if (!foreground_idle(DASHBOARD))
        return false;
    menu_open(foreground_pixels(DASHBOARD));
    menu_library(item, space, status, activity, cells);
    menu_close();
    foreground_present(DASHBOARD, false);
    return foreground_idle(DASHBOARD);
}

static bool progress(size_t done, size_t total)
{
    if (visible && launcher_cancel())
        return false;
    unsigned n = done * LOAD_CELLS / total;
    if (n == cells)
        return true;
    cells = n;
    return draw();
}

static int scan(struct volume *info, bool report)
{
    int rc = volume_mount(info, false);
    if (!rc)
    {
        if (report)
            volume_report(info);
        rc = volume_close();
    }
    if (rc)
        strcpy(space, rc == -EINVAL ? "NEED FAT32" : "UNAVAILABLE");
    else
        snprintf(space, sizeof(space), "%u MIB FREE",
                 (unsigned)(info->free_bytes >> 20));
    return rc;
}

static unsigned first_slot(unsigned mask)
{
    unsigned i = 0;
    while (i < SD_SLOTS && !(mask & (1u << i)))
        ++i;
    return i;
}

static bool browse(unsigned *slot)
{
    item = INTERNAL;
    for (;;)
    {
        struct volume info;
        int rc = scan(&info, false);
        *slot = first_slot(info.candidates);
        for (;;)
        {
            activity = NULL;
            status = item == INTERNAL   ? "ALWAYS AVAILABLE"
                     : item == RESCAN   ? "INSERT CARD AND SELECT"
                     : rc               ? "CHECK CARD AND RESCAN"
                     : *slot < SD_SLOTS ? "VERIFY ON LAUNCH"
                     : info.occupied    ? "UNSUPPORTED FILE"
                                        : "NO GAME INSTALLED";
            if (item == CARD && *slot < SD_SLOTS)
            {
                snprintf(label, sizeof(label), "%s  CHECK AT LAUNCH",
                         strrchr(sd_games[*slot], '/') + 1);
                status = label;
            }
            if (!draw())
                return false;
            printf("SD library %d %u\n", (int)item, *slot);
            enum library_key key = launcher_library_key();
            if (key == LIB_HOME)
                return false;
            if (key == LIB_OPEN)
            {
                if (item == INTERNAL)
                    return session_choose(REQUESTED);
                if (item == RESCAN)
                    break;
                if (!rc && item == CARD && *slot < SD_SLOTS)
                    return session_choose(LIBRARY);
                continue;
            }
            if (item == CARD && *slot < SD_SLOTS)
            {
                int next = (int)*slot + (key == LIB_NEXT ? 1 : -1);
                while (next >= 0 && next < SD_SLOTS &&
                       !(info.candidates & (1u << next)))
                    next += key == LIB_NEXT ? 1 : -1;
                if (next >= 0 && next < SD_SLOTS)
                {
                    *slot = next;
                    continue;
                }
            }
            item = (item + (key == LIB_NEXT ? 1 : LIB_ITEMS - 1)) % LIB_ITEMS;
            *slot = first_slot(info.candidates);
            if (key == LIB_PREV && item == CARD)
                for (unsigned i = 0; i < SD_SLOTS; ++i)
                    if (info.candidates & (1u << i))
                        *slot = i;
        }
    }
}

static int load(unsigned slot, uint8_t *buffer)
{
    struct volume info;
    int rc = volume_mount(&info, false);
    if (rc)
        return rc;
    if (slot == SD_SLOTS)
        slot = first_slot(info.candidates);
    if (slot >= SD_SLOTS || !(info.candidates & (1u << slot)))
        rc = -ENOENT;
    else
    {
        cells = LOAD_CELLS + 1;
        rc = image_read(sd_games[slot], buffer,
                        (uintptr_t)__iwad_end - (uintptr_t)buffer,
                        builtin_image().size, progress);
    }
    return volume_close() < 0 ? -EBUSY : rc;
}

bool storage_run(enum session_state action)
{
    struct volume info;
    unsigned slot = SD_SLOTS;
    visible = action == BROWSE;
    if (visible && !browse(&slot))
        return false;
    action = session_action();
    if (action == REQUESTED)
        return true;
    int rc = 0;
    if (action == INSPECT)
        rc = scan(&info, true);
    else if (action == LIBRARY)
    {
        puts("SD loading");
        activity = "LOADING";
        status = "READING SD CARD";
        rc = load(slot, __iwad_start);
        if (!rc && session_select(__iwad_start, builtin_image().size))
        {
            puts("SD verified");
            return true;
        }
        if (!rc)
            rc = -ENOEXEC;
    }
    if (rc < 0)
    {
        printf("SD unavailable %d\n", rc);
        if (visible && rc != -ECANCELED)
        {
            activity = NULL;
            status = rc == -ENOEXEC ? "UNSUPPORTED GAME"
                     : rc == -EBUSY ? "CARD BUSY CLOSE FILES"
                                    : "CHECK SD CARD";
            draw();
            usleep(1600000);
        }
    }
    puts("SD done");
    return false;
}
