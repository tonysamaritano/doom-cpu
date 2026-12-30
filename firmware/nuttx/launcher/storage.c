#include "storage.h"
#include "foreground.h"
#include "launcher.h"
#include "menu.h"
#include "transfer.h"
#include "volume.h"
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

extern uint8_t __iwad_start[], __iwad_end[];

int storage_request(const char *command)
{
    enum session_state next;
    if (!strcmp(command, "card"))
        next = INSPECT;
    else if (!strcmp(command, "transfer"))
        next = TRANSFER;
    else if (!strcmp(command, "sd"))
        next = LIBRARY;
    else
    {
        puts("Usage: doom [quit|card|sd|transfer]");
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
static time_t save_until;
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
    if (save_until)
    {
        struct timespec time;
        clock_gettime(CLOCK_MONOTONIC, &time);
        if (time.tv_sec >= save_until)
            return false;
    }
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
                     : item == RECEIVE  ? "UPLOAD DOOM1.WAD"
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
                if (!rc && item == RECEIVE)
                    return session_choose(TRANSFER);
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
    int closed = volume_close();
    if (closed < 0)
        return closed;
    return rc == -EIO ? -ENODATA : rc;
}

static bool ready(unsigned port)
{
    printf("FTP ready %u DOOM1.WAD\n", port);
    snprintf(label, sizeof(label), "PORT %u  ANONYMOUS", port);
    status = label;
    activity = "RECEIVING";
    cells = 0;
    return draw();
}

static int install(void)
{
    struct game_image game = builtin_image();
    if (memcmp(__iwad_start, game.bytes, game.size))
        return -ENOEXEC;
    // Keep the uploaded bytes intact while checking any existing slots.
    struct volume info;
    int rc = scan(&info, false);
    if (rc)
        return rc;
    activity = "CHECKING";
    status = "LOOKING FOR A MATCH";
    for (unsigned i = 0; i < SD_SLOTS; ++i)
    {
        if (!(info.candidates & (1u << i)))
            continue;
        uint8_t *prior = __iwad_start + game.size;
        rc = load(i, prior);
        // A broken chain occupies its name but cannot match. A failed
        // sector is different: volume_close reports a lost device.
        if (rc == -ENODATA)
            continue;
        if (rc)
            return rc;
        if (!memcmp(prior, game.bytes, game.size))
        {
            puts("SD already installed");
            return 1;
        }
    }
    unsigned slot;
    activity = "SAVING";
    status = "KEEP CARD INSERTED";
    cells = LOAD_CELLS + 1;
    rc = volume_store(__iwad_start, game.size, &slot, progress);
    if (rc)
        return rc;
    activity = "VERIFYING";
    rc = load(slot, __iwad_start);
    if (!rc && memcmp(__iwad_start, game.bytes, game.size))
        rc = -EIO;
    if (!rc)
        printf("SD saved %s\n", sd_games[slot]);
    return rc;
}

static int commit_upload(void)
{
    struct timespec time;
    clock_gettime(CLOCK_MONOTONIC, &time);
    save_until = time.tv_sec + 45;
    int rc = install();
    clock_gettime(CLOCK_MONOTONIC, &time);
    if (time.tv_sec >= save_until)
        rc = -ETIMEDOUT;
    save_until = 0;
    return rc;
}

static int receive(void)
{
    struct volume info;
    int rc = scan(&info, false);
    if (rc)
        return rc;
    size_t size = builtin_image().size;
    if (size > ((uintptr_t)__iwad_end - (uintptr_t)__iwad_start) / 2)
        return -EFBIG;
    rc = volume_space(&info, size);
    if (rc && !info.candidates)
        return rc;
    struct upload job = {__iwad_start, size, ready, progress, commit_upload};
    return transfer_receive(&job);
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
    else if (action == TRANSFER)
    {
        rc = receive();
        if (rc >= 0 && visible)
        {
            status = rc ? "ALREADY INSTALLED" : "VERIFIED ON CARD";
            cells = LOAD_CELLS;
            activity = "INSTALLED";
            draw();
            usleep(1600000);
        }
    }
    if (rc < 0)
    {
        printf("SD unavailable %d\n", rc);
        if (visible && rc != -ECANCELED)
        {
            activity = NULL;
            status = rc == -ENOEXEC      ? "UNSUPPORTED GAME"
                     : rc == -EBUSY      ? "CARD BUSY CLOSE FILES"
                     : rc == -ENOSPC     ? "CARD FULL"
                     : rc == -EEXIST     ? "NO FREE SLOT"
                     : rc == -ETIMEDOUT  ? "TRANSFER TIMED OUT"
                     : rc == -ECONNRESET ? "CLIENT DISCONNECTED"
                                         : "CHECK SD CARD";
            draw();
            usleep(1600000);
        }
    }
    puts("SD done");
    return false;
}
