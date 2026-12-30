#include "edition.h"
#include "console_image.h"
#include <crypto/sha2.h>
#include <errno.h>
#include <string.h>

// Identify releases by their exact contents. Never pass a client-supplied
// filename to Doom. Its canonical IWAD name selects the game rules.
static const uint8_t ultimate[SHA256_DIGEST_LENGTH] = {
    0x6f, 0xdf, 0x36, 0x18, 0x47, 0xb4, 0x62, 0x28, 0xcf, 0xeb, 0xd9,
    0xf3, 0xaf, 0x09, 0xcd, 0x84, 0x42, 0x82, 0xac, 0x75, 0xf3, 0xed,
    0xbb, 0x61, 0xca, 0x4c, 0xb2, 0x71, 0x03, 0xce, 0x2e, 0x7f};
static const uint8_t sequel[SHA256_DIGEST_LENGTH] = {
    0x10, 0xd6, 0x78, 0x24, 0xb1, 0x10, 0x25, 0xdd, 0xd9, 0x19, 0x8e,
    0x8c, 0xfc, 0x87, 0xca, 0x33, 0x5e, 0xe6, 0xe2, 0xd3, 0xe6, 0x3a,
    0xf4, 0x18, 0x0f, 0xa9, 0xb8, 0xa4, 0x71, 0x89, 0x32, 0x55};

struct release edition_info(enum edition id)
{
    struct game_image builtin = builtin_image();
    switch (id)
    {
    case SHAREWARE:
        return (struct release){builtin.name, "SHAREWARE 1.9", builtin.size,
                                NULL};
    case ULTIMATE:
        return (struct release){"doom.wad", "ULTIMATE DOOM", 12408292,
                                ultimate};
    case DOOM_II:
        return (struct release){"doom2.wad", "DOOM II", 14604584, sequel};
    default:
        return (struct release){0};
    }
}

int edition_verify(struct release game, const uint8_t *data, size_t size,
                   image_progress progress)
{
    if (!data || !size || size != game.size)
        return -ENOEXEC;
    if (!game.digest)
        return size == builtin_image().size &&
                       !memcmp(data, builtin_image().bytes, size)
                   ? 0
                   : -ENOEXEC;

    SHA2_CTX ctx;
    uint8_t digest[SHA256_DIGEST_LENGTH];
    sha256init(&ctx);
    size_t offset = 0;
    while (offset < size)
    {
        if (progress && !progress(offset, size))
            return -ECANCELED;
        size_t n = size - offset;
        if (n > 16384)
            n = 16384;
        sha256update(&ctx, data + offset, n);
        offset += n;
    }
    sha256final(digest, &ctx);
    return memcmp(digest, game.digest, sizeof(digest)) ? -ENOEXEC : 0;
}
