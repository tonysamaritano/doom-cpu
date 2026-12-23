/* The CPU submits complete, unclipped 320x200 views to TP1. The generated
 * textures use the row-major flat and column-major wall layouts of Doom. */
#include "texel_pipeline_v1.h"

enum
{
    WIDTH = TEXEL_PIPELINE_V1_WIDTH,
    HEIGHT = TEXEL_PIPELINE_V1_HEIGHT,
    FLAT_SIDE = 1 << TEXEL_PIPELINE_V1_SPAN_TILE_BITS,
    WALL_SIDE = 1 << TEXEL_PIPELINE_V1_COLUMN_WRAP_BITS,
    ONE = 1 << 16,
    BATCH = 2048,
};

static _Alignas(256) uint8_t colormap[256];
static uint32_t framebuffer[WIDTH * HEIGHT / 4];
static uint8_t flat[FLAT_SIDE][FLAT_SIDE];
static uint8_t wall[WALL_SIDE][WALL_SIDE];
static uint32_t lights[48];
static struct tp1_plane plane;
static uint8_t top[WIDTH], bottom[WIDTH];
static int32_t slope[HEIGHT], sine[10240];
static uint32_t x_table[WIDTH];

static volatile uint8_t *const uart = (volatile uint8_t *)(uintptr_t)UART0_BASE;

static void send_byte(uint8_t value)
{
    while (!(uart[4] & 1))
        ;
    uart[0] = value;
}

static uint8_t receive_byte(void)
{
    while (!(uart[4] & 2))
        ;
    return uart[0];
}

static void setup(void)
{
    for (unsigned i = 0; i < 256; ++i)
        colormap[i] = 7 * i + 23;
    for (unsigned v = 0; v < FLAT_SIDE; ++v)
        for (unsigned u = 0; u < FLAT_SIDE; ++u)
            flat[v][u] = 13 * u + 17 * v + 29;
    for (unsigned u = 0; u < WALL_SIDE; ++u)
        for (unsigned v = 0; v < WALL_SIDE; ++v)
            wall[u][v] = 11 * u + 23 * v + 31;

    /* One constant table serves both x inputs. ONE scales distance by
     * unity and lies below the first fine-angle bit. With view angle 270
     * degrees, sine is -1 and cosine is zero for every submitted span. */
    for (unsigned x = 0; x < WIDTH; ++x)
    {
        bottom[x] = HEIGHT - 1;
        x_table[x] = ONE;
    }
    for (unsigned y = 0; y < HEIGHT; ++y)
        slope[y] = (y + 1) * ONE;
    sine[6144] = -ONE;
    plane.framebuffer = (uintptr_t)framebuffer;
    plane.source = (uintptr_t)flat;
    plane.top = (uintptr_t)top;
    plane.bottom = (uintptr_t)bottom;
    plane.range = (WIDTH - 1) << TEXEL_PIPELINE_V1_PLANE_MAXX_SHIFT;
    plane.height = ONE;
    plane.viewangle = 3u << 30;
    plane.basexscale = ONE;
    plane.yslope = (uintptr_t)slope;
    plane.distscale = (uintptr_t)x_table;
    plane.xtoviewangle = (uintptr_t)x_table;
    plane.finesine = (uintptr_t)sine;
    plane.light = (uintptr_t)colormap | TEXEL_PIPELINE_V1_PLANE_FIXED_LIGHT;

    for (unsigned i = 0; i < 48; ++i)
        lights[i] = (uintptr_t)colormap;
}

static void draw_plane(unsigned frame)
{
    /* u = frame + x*(y+1), v = y+1, both wrapped to the flat. */
    plane.viewx = frame * ONE;
    tp1_notify(TEXEL_PIPELINE_V1_REG_CONTROL,
               TEXEL_PIPELINE_V1_CONTROL_ROW_CACHE_CLEAR);
    tp1_notify(TEXEL_PIPELINE_V1_REG_PLANE_GO, (uintptr_t)&plane);
}

static void draw_wall(unsigned frame)
{
    /* Unit scale yields a reciprocal of 65535. Starting at half a texel
     * keeps the sample on row y for the full height before wrapping. */
    tp1_notify(TEXEL_PIPELINE_V1_REG_WALL_CONTEXT_BEGIN, 0);
    tp1_wall_context_word((uintptr_t)framebuffer);
    for (unsigned index = 1; index < TEXEL_PIPELINE_V1_WALL_LIGHTS; ++index)
        tp1_wall_context_word(0);
    tp1_wall_context_word((uintptr_t)lights);
    tp1_wall_context_word(ONE / 2);
    tp1_wall_context_word(0);
    tp1_wall_context_word(0);
    for (unsigned x = 0; x < WIDTH; ++x)
        tp1_submit_wall(x, 0, HEIGHT - 1, TP1_WALL_SOLID, 0, ONE,
                        wall[(x + frame) % WALL_SIDE]);
}

static void render(uint8_t command)
{
    unsigned passes = command == 'p' || command == 'w' ? 1 : BATCH;
    unsigned frame = 0;
    send_byte(command);
    do
    {
        if (command == 'p' || command == 'P')
            draw_plane(frame);
        else
            draw_wall(frame);
        /* Keep all inputs live until the final pixel store completes. */
        if (tp1_wait_idle() & TEXEL_PIPELINE_V1_STATUS_ERROR)
        {
            send_byte('!');
            return;
        }
        ++frame;
    } while (frame < passes);
    send_byte('.');
    send_byte(frame);
    send_byte(frame >> 8);

    uint32_t checksum = 0x811c9dc5;
    for (unsigned i = 0; i < WIDTH * HEIGHT / 4; ++i)
        checksum = (checksum ^ framebuffer[i]) * 0x01000193;
    for (unsigned i = 0; i < 4; ++i)
    {
        send_byte(checksum);
        checksum >>= 8;
    }
}

void main(void)
{
    setup();
    for (;;)
    {
        uint8_t command = receive_byte();
        if (command == '?')
        {
            send_byte('T');
            send_byte('P');
            send_byte('1');
            send_byte('\n');
        }
        else if (command == 'r')
        {
            const uint8_t *pixels = (const uint8_t *)framebuffer;
            for (unsigned i = 0; i < WIDTH * HEIGHT; ++i)
                send_byte(pixels[i]);
        }
        else if (command == 'p' || command == 'P' || command == 'w' ||
                 command == 'W')
            render(command);
        else
            send_byte('!');
    }
}
