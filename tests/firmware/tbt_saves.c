// Only linked into the disposable FAT32 fixture. Exercise the supervisor
// and real mount lifecycle without starting the renderer.
#include "console_image.h"
#include "saves.h"
#include "volume.h"
#include <errno.h>
#include <fcntl.h>
#include <nuttx/clock.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static enum edition active;
static uint8_t payload[1537];
static char titles[SAVE_SLOTS][SAVE_TITLE];
static int cut = -1;

struct game_image __wrap_session_image(void)
{
    return (struct game_image){.name = edition_info(active).name};
}

int __real_volume_save(const char *, bool, const uint8_t *, size_t);

int __wrap_volume_save(const char *path, bool replace, const uint8_t *data,
                       size_t size)
{
    // End the write just after each possible data sector. Verification
    // must notice a shortened file even if sync and close both succeed.
    if (cut == 0)
        return -ENOSPC;
    if (cut > 0)
        size = cut;
    return __real_volume_save(path, replace, data, size);
}

static void check(bool ok, int line)
{
    if (!ok)
    {
        printf("Slot fixture failure %d\n", line);
        exit(EXIT_FAILURE);
    }
}

#define CHECK(test) check((test), __LINE__)

// Cut power to the card before each sector in turn, including FAT and
// directory writes. Retry twice to force reuse of both files.
static void replacements(uint8_t *loaded)
{
    char last = 0;
    int failed = 0;
    for (int i = 1; i <= 3 || (failed && i <= failed + 2); ++i)
    {
        payload[0] = '0' + i;
        if (saves_write(5, payload, sizeof(payload)) < 0)
        {
            CHECK(!failed);
            failed = i;
        }
        else
            last = payload[0];
        int n = saves_read(5, loaded);
        if (n == -ENOENT)
            CHECK(!last);
        else
        {
            CHECK(n == sizeof(payload));
            // A failed sync can still leave a completely valid new file.
            CHECK((last && loaded[0] == last) || loaded[0] == payload[0]);
            CHECK(!memcmp(loaded + 1, payload + 1, sizeof(payload) - 1));
        }
    }
    puts("Slot writes OK");
}

int __wrap_doom_run(void)
{
    uint8_t *loaded = malloc(SAVE_LIMIT);
    CHECK(loaded != NULL);
    CHECK(saves_write(0, payload, SAVE_LIMIT + 1) == -EINVAL);
    CHECK(saves_read(SAVE_SLOTS, loaded) == -EINVAL);
    payload[sizeof(payload) - 1] = 0x1d;
    clock_t start = clock_systime_ticks();
    CHECK(saves_list(titles) == 0);
    if (titles[0][0])
    {
        unsigned ms = TICK2MSEC(clock_systime_ticks() - start);
        if (titles[0][0] == 'A')
        {
            for (unsigned i = 0; i < SAVE_SLOTS; ++i)
                CHECK(titles[i][0] == "ACEGIK"[i]);
            printf("Six full conflicts %u ms\n", ms);
            puts("Full conflicts OK");
            free(loaded);
            return 0;
        }
        if (saves_read(0, loaded) == 100)
        {
            for (unsigned i = 0; i < SAVE_SLOTS; ++i)
                CHECK(titles[i][0] == "BCEHI"[i]);
            CHECK(saves_read(3, loaded) == 100 && loaded[0] == 'H');
            CHECK(saves_recovered());
            CHECK(saves_read(4, loaded) == 100 && loaded[0] == 'I');
            CHECK(saves_read(5, loaded) == -EILSEQ);
            CHECK(saves_write(5, payload, sizeof(payload)) == -EILSEQ);
            free(loaded);
            puts("Slot conflicts OK");
            return 0;
        }
        printf("Full menu %u ms\n", ms);
        CHECK(ms < 500);
        // Newer copy of slot two has an unreadable first sector.
        // Slot three has two identical backups, including generation.
        for (unsigned i = 0; i < SAVE_SLOTS; ++i)
            CHECK(titles[i][0] == "BCEHJL"[i]);
        CHECK(saves_read(1, loaded) == SAVE_LIMIT && loaded[0] == 'C');
        CHECK(saves_write(1, loaded, SAVE_LIMIT) < 0);
        CHECK(saves_read(1, loaded) == SAVE_LIMIT && loaded[0] == 'C');
        CHECK(saves_read(2, loaded) == SAVE_LIMIT && loaded[0] == 'E');
        CHECK(!saves_recovered());
        CHECK(saves_write(2, loaded, SAVE_LIMIT) == 0);
        active = HERETIC;
        CHECK(saves_list(titles) == 0);
        for (unsigned i = 0; i < SAVE_SLOTS; ++i)
            CHECK(!titles[i][0]);
        CHECK(saves_read(0, loaded) == -ENOENT);
        free(loaded);
        puts("Full menu OK");
        return 0;
    }
    replacements(loaded);
    for (active = SHAREWARE; active < EDITIONS; ++active)
    {
        CHECK(saves_read(0, loaded) == -ENOENT);
        payload[0] = 'A' + active;
        CHECK(saves_write(0, payload, sizeof(payload)) == 0);
    }
    for (active = SHAREWARE; active < EDITIONS; ++active)
    {
        CHECK(saves_list(titles) == 0 && titles[0][0] == 'A' + active);
        CHECK(saves_read(0, loaded) == sizeof(payload));
        CHECK(loaded[0] == 'A' + active);
    }
    active = SHAREWARE;
    payload[0] = 'D';
    CHECK(saves_write(0, payload, sizeof(payload)) == 0);
    payload[0] = 'E';
    for (cut = 0; cut <= 1536; cut += 512)
    {
        CHECK(saves_write(0, payload, sizeof(payload)) < 0);
        CHECK(saves_read(0, loaded) == sizeof(payload));
        CHECK(loaded[0] == 'D');
    }
    cut = -1;
    CHECK(saves_write(0, payload, sizeof(payload)) == 0);
    CHECK(saves_read(0, loaded) == sizeof(payload));
    CHECK(!memcmp(loaded, payload, sizeof(payload)));
    CHECK(saves_read(1, loaded) == -ENOENT);
    free(loaded);
    puts("Slot recovery OK");
    return 0;
}
