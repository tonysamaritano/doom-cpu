// Substitute only the release identity and transport in the simulated
// storage guest. Stop before either engine reads the synthetic bytes.
#include "edition.h"
#include "session.h"
#include "transfer.h"
#include <errno.h>
#include <stdio.h>
#include <string.h>

enum
{
    SAMPLE_SIZE = 20481
};
static const uint8_t pin[] = {0x2a, 0xba, 0x9b, 0xf7, 0x3c, 0xd2, 0xd0, 0xf4,
                              0x9a, 0xd7, 0x14, 0xc7, 0x66, 0x3c, 0x50, 0xfa,
                              0x76, 0x3e, 0x9c, 0xad, 0xdc, 0x38, 0x54, 0xe4,
                              0xe7, 0x77, 0xb2, 0x01, 0xcd, 0xd8, 0x2e, 0xff};

static const uint8_t heretic_pin[] = {
    0xad, 0x51, 0xf8, 0x80, 0x57, 0x9d, 0x3a, 0x70, 0x66, 0x27, 0x2c,
    0xd7, 0x0b, 0xeb, 0x70, 0xfb, 0x80, 0x31, 0x25, 0x40, 0x5c, 0x49,
    0x38, 0x72, 0x45, 0x7b, 0xf8, 0x19, 0xf0, 0x6c, 0x13, 0xe2};

struct release __real_edition_info(enum edition id);
struct release __wrap_edition_info(enum edition id)
{
    struct release game = __real_edition_info(id);
    if (id == ULTIMATE)
    {
        game.size = SAMPLE_SIZE;
        game.digest = pin;
    }
    if (id == HERETIC)
    {
        game.size = SAMPLE_SIZE + 1;
        game.digest = heretic_pin;
    }
    return game;
}

int __wrap_transfer_receive(const struct upload *job)
{
    int size = job->select("DOOM.WAD");
    printf("SD selected %d\n", size);
    if (size != SAMPLE_SIZE)
        return size < 0 ? size : -EINVAL;
    if (job->select("HERETIC.WAD") != -EEXIST)
        return -EINVAL;
    memset(job->bytes, 0xa5, SAMPLE_SIZE);
    int rc = job->commit();
    // Force a fresh read from the card before starting the game.
    memset(job->bytes, 0, SAMPLE_SIZE);
    return rc;
}

bool __real_session_begin(void);
bool __wrap_session_begin(void)
{
    if (!__real_session_begin())
        session_fault();
    struct game_image image = session_image();
    if (!strcmp(image.name, "heretic.wad"))
        return true;
    if (image.size != SAMPLE_SIZE || strcmp(image.name, "doom.wad"))
        session_fault();
    for (size_t i = 0; i < image.size; ++i)
        if (image.bytes[i] != 0xa5)
            session_fault();
    puts("SD edition ready");
    return false;
}

int __wrap_heretic_run(void)
{
    struct game_image image = session_image();
    if (image.size != SAMPLE_SIZE + 1 || strcmp(image.name, "heretic.wad"))
        session_fault();
    puts("SD heretic dispatched");
    return 0;
}
