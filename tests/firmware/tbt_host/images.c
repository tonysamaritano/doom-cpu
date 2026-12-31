#include "game.h"
#include "image_file.h"
#include "session.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define CHECK(test)                                                            \
    do                                                                         \
    {                                                                          \
        if (!(test))                                                           \
        {                                                                      \
            fprintf(stderr, "Failed line %d: %s\n", __LINE__, #test);          \
            exit(EXIT_FAILURE);                                                \
        }                                                                      \
    } while (0)

static bool locked, preempt;
static unsigned locks;
void sched_lock(void)
{
    CHECK(!locked);
    locked = true;
    ++locks;
}

void sched_unlock(void)
{
    CHECK(locked);
    locked = false;
    if (preempt)
    {
        preempt = false;
        CHECK(doom_main(1, NULL) == EXIT_FAILURE);
    }
}

static bool cancel(size_t done, size_t total)
{
    CHECK(done < total);
    return done == 0;
}

static bool cancel_last(size_t done, size_t total)
{
    return done != total;
}

static void launch(const uint8_t *expected, const char *name)
{
    char *args[] = {"doom", "quit"};
    CHECK(session_requested() && doom_main(2, args) == EXIT_FAILURE);
    CHECK(session_requested() && session_begin());
    CHECK(!session_claim(TRANSFER) && !session_claim(LIBRARY));
    CHECK(!session_begin() && !session_requested());
    struct game_image image = session_image();
    CHECK(image.bytes == expected && !strcmp(image.name, name));
    CHECK(!doom_main(2, args) && session_quitting());
    CHECK(!session_claim(REQUESTED));
    CHECK(session_image().bytes == expected);
    session_menu();
    CHECK(!session_image().bytes && !session_image().size);
}

static void large_readback(void)
{
    // Bigger than half the DDR staging window. The comparison needs one
    // scratch chunk and must detect changes even at the final byte.
    const size_t length = 14 * 1024 * 1024 + 13;
    uint8_t *bytes = calloc(length, 1);
    uint8_t scratch[16384];
    char path[] = "tbt-readback-XXXXXX";
    int fd = mkstemp(path);
    CHECK(bytes && fd >= 0);
    bytes[length - 1] = 42;
    CHECK(write(fd, bytes, length) == (ssize_t)length && !close(fd));
    CHECK(!image_compare(path, scratch, sizeof(scratch), bytes, length, NULL));
    bytes[length - 1] ^= 1;
    CHECK(image_compare(path, scratch, sizeof(scratch), bytes, length, NULL) ==
          -EILSEQ);
    CHECK(bytes[length - 1] == 43 && !unlink(path));
    free(bytes);
}

int main(int argc, char **argv)
{
    large_readback();
    CHECK(argc == 2);
    FILE *f = fopen(argv[1], "rb");
    CHECK(f && !fseek(f, 0, SEEK_END));
    long len = ftell(f);
    CHECK(len > 16384 && !fseek(f, 0, SEEK_SET));
    size_t size = (size_t)len;
    uint8_t *stock = malloc(size), *data = malloc(size + 2);
    CHECK(stock && data && fread(stock, 1, size, f) == size && !fclose(f));
    CHECK(!session_choose(LIBRARY));
    CHECK(session_offline() && !session_claim(LIBRARY));
    struct game_image game = {stock, size, "doom1.wad"};
    session_open(game);
    CHECK(!session_choose(LIBRARY));
    CHECK(!doom_main(1, NULL) && !session_claim(LIBRARY));
    launch(stock, "doom1.wad");
    CHECK(session_claim(BROWSE) && !session_claim(TRANSFER));
    char *quit[] = {"doom", "quit"};
    CHECK(doom_main(2, quit) == EXIT_FAILURE && session_action() == BROWSE);
    CHECK(!session_choose(MENU) && session_choose(REQUESTED));
    launch(stock, "doom1.wad");
    for (int i = 0; i < 2; ++i)
    {
        preempt = true;
        unsigned before = locks;
        CHECK(session_claim(i ? LIBRARY : TRANSFER));
        CHECK(!preempt && !locked && locks > before);
        CHECK(!session_claim(REQUESTED) && !session_claim(TRANSFER));
        if (!i)
        {
            CHECK(!session_publish(game));
            session_menu();
        }
    }
    // In this single-threaded test open always takes the lowest free fd.
    int next = open(argv[1], O_RDONLY);
    CHECK(next >= 0 && !close(next));
    CHECK(image_read(argv[1], data, size, size, cancel_last) == -ECANCELED);
    CHECK(image_read(argv[1], data, size - 1, size, NULL) == -EFBIG);
    CHECK(image_read(argv[1], data, size, size - 1, NULL) == -EIO);
    CHECK(image_read(argv[1], data, size + 1, size + 1, NULL) == -EIO);
    CHECK(image_read(argv[1], data, size, size, cancel) == -ECANCELED);
    CHECK(session_action() == LIBRARY && !session_image().bytes);
    CHECK(!image_read(argv[1], data + 1, size, size, NULL));
    int after = open(argv[1], O_RDONLY);
    CHECK(after == next && !close(after));
    uint8_t scratch[16384];
    CHECK(image_compare(argv[1], scratch, sizeof(scratch), data + 1, size - 1,
                        NULL) == -EIO);
    data[size] ^= 1;
    CHECK(image_compare(argv[1], scratch, sizeof(scratch), data + 1, size,
                        NULL) == -EILSEQ);
    data[size] ^= 1;
    CHECK(!image_compare(argv[1], scratch, sizeof(scratch), data + 1, size,
                         NULL));
    CHECK(!session_publish((struct game_image){0}));
    CHECK(!session_image().bytes);
    game.bytes = data + 1;
    CHECK(session_publish(game));
    launch(data + 1, "doom1.wad");
    CHECK(!doom_main(1, NULL));
    launch(stock, "doom1.wad");
    // A test-only release checks that canonical identity follows content.
    game.name = "doom2.wad";
    CHECK(session_claim(LIBRARY) && session_publish(game));
    launch(data + 1, "doom2.wad");
    free(data);
    free(stock);
    puts("Image checks and exclusive admission passed");
}
