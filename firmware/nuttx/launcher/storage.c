#include "storage.h"
#include "foreground.h"
#include "launcher.h"
#include "menu.h"
#include "transfer.h"
#include "volume.h"
#include <errno.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <unistd.h>

extern uint8_t __iwad_start[], __iwad_end[];

// A shell request is published under the same scheduler lock as its
// ownership claim. The supervisor alone controls the active edition.
static enum edition requested, active;

static enum edition lookup(const char *name)
{
    for (unsigned i = 0; i < EDITIONS; ++i)
        if (!strcasecmp(name, edition_info(i).name))
            return i;
    return EDITIONS;
}

int storage_request(const char *command, const char *name)
{
    enum edition id = name ? lookup(name) : EDITIONS;
    if (name && id == EDITIONS)
    {
        puts("Use DOOM1.WAD, DOOM.WAD or DOOM2.WAD");
        return EXIT_FAILURE;
    }
    enum session_state next;
    if (!strcmp(command, "card"))
        next = INSPECT;
    else if (!strcmp(command, "transfer"))
        next = TRANSFER;
    else if (!strcmp(command, "sd"))
        next = LIBRARY;
    else
    {
        puts("Usage: doom [quit|card|sd [IWAD]|transfer]");
        return EXIT_FAILURE;
    }
    sched_lock();
    bool ok = session_claim(next);
    if (ok)
        requested = id;
    sched_unlock();
    if (ok)
        return EXIT_SUCCESS;
    puts("Console busy");
    return EXIT_FAILURE;
}

// Only the supervisor runs the library. SW2 can leave the shell running
// without a dashboard, in which case storage owns neither display nor keys.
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
    const char *title =
        active < EDITIONS ? edition_info(active).title : "GAME LIBRARY";
    menu_library(item, title, space, status, activity, cells);
    menu_close();
    foreground_present(DASHBOARD);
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
        return !visible || foreground_refresh();
    cells = n;
    return draw();
}

static void free_space(const struct volume *info)
{
    snprintf(space, sizeof(space), "%u MIB FREE",
             (unsigned)(info->free_bytes >> 20));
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
        free_space(info);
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
            active = item == INTERNAL ? SHAREWARE
                     : item == CARD   ? *slot / SLOTS_PER_GAME
                                      : EDITIONS;
            activity = NULL;
            status = item == INTERNAL   ? "ALWAYS AVAILABLE"
                     : item == RESCAN   ? "INSERT CARD AND SELECT"
                     : rc               ? "CHECK CARD AND RESCAN"
                     : item == RECEIVE  ? "SEND A SUPPORTED IWAD"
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

#define COMPARE_CHUNK 16384

static size_t capacity(void)
{
    return (uintptr_t)__iwad_end - (uintptr_t)__iwad_start;
}

static unsigned candidates(const struct volume *info, enum edition id)
{
    unsigned mask = (1u << SLOTS_PER_GAME) - 1;
    return info->candidates & (mask << (id * SLOTS_PER_GAME));
}

// One upload and one scratch chunk fit even when two complete copies
// would exceed the DDR window. Never replace staged bytes on readback.
static int load(unsigned slot, bool compare)
{
    struct volume info;
    int rc = volume_mount(&info, false);
    if (rc)
        return rc;
    free_space(&info);
    if (slot == SD_SLOTS)
        slot = first_slot(active == EDITIONS ? info.candidates
                                             : candidates(&info, active));
    if (slot >= SD_SLOTS || !(info.candidates & (1u << slot)))
        rc = -ENOENT;
    else
    {
        active = slot / SLOTS_PER_GAME;
        size_t size = edition_info(active).size;
        cells = LOAD_CELLS + 1;
        if (compare)
            rc = image_compare(sd_games[slot], __iwad_end - COMPARE_CHUNK,
                               COMPARE_CHUNK, __iwad_start, size, progress);
        else
            rc = image_read(sd_games[slot], __iwad_start, capacity(), size,
                            progress);
    }
    int closed = volume_close();
    if (closed < 0)
        return closed;
    return rc == -EIO ? -ENODATA : rc;
}

static int play(void)
{
    activity = "VERIFYING";
    cells = LOAD_CELLS + 1;
    struct release game = edition_info(active);
    int rc = edition_verify(game, __iwad_start, game.size, progress);
    if (rc)
        return rc;
    struct game_image selected = {__iwad_start, game.size, game.name};
    return session_publish(selected) ? 0 : -EBUSY;
}

// Snapshot at listener startup. The supervisor owns this transaction.
// Recheck occupancy and space on the mounted card before creating a file.
static struct volume inventory;

static int select_upload(const char *name)
{
    enum edition id = lookup(name);
    if (id == EDITIONS)
        return 0;
    size_t size = edition_info(id).size;
    if (size > capacity() || capacity() - size < COMPARE_CHUNK)
        return 0;
    int rc = volume_space(&inventory, size, id);
    if (rc && (rc != -EEXIST || !candidates(&inventory, id)))
        return rc;
    active = id;
    cells = LOAD_CELLS + 1;
    return size;
}

static bool ready(unsigned port)
{
    printf("FTP ready %u IWAD ONLY\n", port);
    snprintf(label, sizeof(label), "PORT %u  ANONYMOUS", port);
    status = label;
    activity = "RECEIVING";
    cells = 0;
    return draw();
}

static int install(void)
{
    struct release game = edition_info(active);
    activity = "VERIFYING";
    cells = LOAD_CELLS + 1;
    int verified = edition_verify(game, __iwad_start, game.size, progress);
    if (verified)
        return verified;
    // Keep the uploaded bytes intact while checking any existing slots.
    struct volume info;
    int rc = scan(&info, false);
    if (rc)
        return rc;
    activity = "CHECKING";
    status = "LOOKING FOR A MATCH";
    unsigned matches = candidates(&info, active);
    for (unsigned i = 0; i < SD_SLOTS; ++i)
    {
        if (!(matches & (1u << i)))
            continue;
        rc = load(i, true);
        // A broken chain occupies its name but cannot match. A failed
        // sector is different: volume_close reports a lost device.
        if (rc == -ENODATA || rc == -EILSEQ)
            continue;
        if (rc)
            return rc;
        puts("SD already installed");
        return 1;
    }
    unsigned slot;
    activity = "SAVING";
    status = "KEEP CARD INSERTED";
    cells = LOAD_CELLS + 1;
    rc = volume_store(__iwad_start, game.size, active, &slot, progress);
    if (rc)
        return rc;
    activity = "VERIFYING";
    rc = load(slot, true);
    if (rc == -EILSEQ)
        rc = -EIO;
    if (!rc)
        printf("SD saved %s\n", sd_games[slot]);
    return rc;
}

static int commit_upload(void)
{
    struct timespec time;
    clock_gettime(CLOCK_MONOTONIC, &time);
    save_until = time.tv_sec + (active == SHAREWARE ? 45 : 240);
    int rc = install();
    clock_gettime(CLOCK_MONOTONIC, &time);
    if (time.tv_sec >= save_until)
        rc = -ETIMEDOUT;
    save_until = 0;
    return rc;
}

static int receive(void)
{
    int rc = scan(&inventory, false);
    if (rc)
        return rc;
    struct upload job = {__iwad_start, capacity(),    ready,
                         progress,     commit_upload, select_upload};
    return transfer_receive(&job);
}

bool storage_run(enum session_state action, bool dashboard)
{
    struct volume info;
    unsigned slot = SD_SLOTS;
    active = requested;
    visible = dashboard && action != INSPECT;
    if (action == BROWSE && !browse(&slot))
        return false;
    action = session_action();
    item = action == TRANSFER ? RECEIVE : CARD;
    if (action == REQUESTED)
        return true;
    // A shell request has no library page to show during the first probe.
    // Present the same progress UI before touching the card on either path.
    if (visible)
    {
        activity = action == LIBRARY ? "LOADING" : "PREPARING";
        status = "CHECKING SD CARD";
        strcpy(space, "PROBING");
        cells = 0;
        if (!draw())
        {
            puts("Display unavailable. Continuing without progress.");
            visible = false;
        }
    }
    int rc = 0;
    if (action == INSPECT)
        rc = scan(&info, true);
    else if (action == LIBRARY)
    {
        puts("SD loading");
        activity = "LOADING";
        status = "READING SD CARD";
        rc = load(slot, false);
        if (!rc)
            rc = play();
        if (!rc)
        {
            printf("SD verified %s\n", edition_info(active).name);
            return true;
        }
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
