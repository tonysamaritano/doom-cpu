// Only linked into the disposable FAT32 fixture. Exercise the supervisor
// and real mount lifecycle without starting the renderer.
#include "console_image.h"
#include "saves.h"
#include "volume.h"
#include <errno.h>
#include <fcntl.h>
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

int __wrap_doom_run(void)
{
    uint8_t *loaded = malloc(SAVE_LIMIT);
    CHECK(loaded != NULL);
    CHECK(saves_write(0, payload, SAVE_LIMIT + 1) == -EINVAL);
    CHECK(saves_read(SAVE_SLOTS, loaded) == -EINVAL);
    CHECK(saves_list(titles) == 0 && !titles[0][0]);
    payload[sizeof(payload) - 1] = 0x1d;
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
