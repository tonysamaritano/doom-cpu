#include <doom_poc.h>
#include <stdint.h>
#include <stdio.h>

enum
{
    FRAME_WIDTH = 64,
    FRAME_HEIGHT = 64,
    TEXTURE_SIZE = 16,
    HORIZON = 28,
    WALL_LEFT = 4,
    WALL_RIGHT = 60,
    LEFT_HEIGHT = 68,
    RIGHT_HEIGHT = 24,
    TEXTURE_REPEATS = 3,
};

static uint8_t framebuffer[FRAME_WIDTH * FRAME_HEIGHT];
static uint8_t texture_columns[TEXTURE_SIZE][TEXTURE_SIZE];

static void init_texture(void)
{
    for (unsigned x = 0; x < TEXTURE_SIZE; ++x)
    {
        for (unsigned y = 0; y < TEXTURE_SIZE; ++y)
        {
            unsigned brick_x = x + ((y / 4) % 2) * 4;
            if (y % 4 == 0 || brick_x % 8 == 0)
                texture_columns[x][y] = 24;
            else
                texture_columns[x][y] = 128 + (7 * x + 11 * y) % 16;
        }
    }
}

static void render_wall(void)
{
    for (unsigned y = 0; y < FRAME_HEIGHT; ++y)
    {
        for (unsigned x = 0; x < FRAME_WIDTH; ++x)
            framebuffer[y * FRAME_WIDTH + x] = y < HORIZON ? 36 : 58;
    }

    // Projected height is proportional to reciprocal depth. Weight both wall
    // endpoints at each pixel center to recover its horizontal texture
    // position.
    const unsigned span = 2 * (WALL_RIGHT - WALL_LEFT);
    for (int x = WALL_LEFT; x < WALL_RIGHT; ++x)
    {
        unsigned offset = 2 * (x - WALL_LEFT) + 1;
        unsigned right_weight = RIGHT_HEIGHT * offset;
        unsigned height_weight = LEFT_HEIGHT * (span - offset) + right_weight;
        unsigned height = (height_weight + span / 2) / span;
        unsigned texture_x =
            TEXTURE_SIZE * TEXTURE_REPEATS * right_weight / height_weight;
        uint32_t step = ((uint32_t)TEXTURE_SIZE << 16) / height;
        int top = HORIZON - (int)height / 2;
        int bottom = top + (int)height;

        doom_poc_draw_column(framebuffer, FRAME_WIDTH, FRAME_HEIGHT,
                             FRAME_WIDTH, x, top, bottom,
                             texture_columns[texture_x % TEXTURE_SIZE],
                             TEXTURE_SIZE, step / 2, step);
    }
}

static uint32_t frame_checksum(void)
{
    // Adler-32 over the framebuffer in scanline order.
    uint32_t sum = 1;
    uint32_t weighted_sum = 0;
    for (unsigned y = 0; y < FRAME_HEIGHT; ++y)
    {
        for (unsigned x = 0; x < FRAME_WIDTH; ++x)
        {
            sum += framebuffer[y * FRAME_WIDTH + x];
            weighted_sum += sum;
        }
        sum %= 65521;
        weighted_sum %= 65521;
    }
    return (weighted_sum << 16) | sum;
}

void main(void)
{
    init_texture();
    __asm__ volatile(".globl wall_draw_begin\nwall_draw_begin:" ::: "memory");
    render_wall();
    __asm__ volatile(".globl wall_draw_end\nwall_draw_end:" ::: "memory");
    printf("Wall POC checksum: %08x\n", frame_checksum());
}
