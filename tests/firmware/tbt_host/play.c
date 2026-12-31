// Real native E1M1 with the production TBT game boundary and a virtual clock.
// The launcher stub owns and overwrites the whole display during each pause.
#include "console_buttons.h"
#include "console_home.h"
#include "d_loop.h"
#include "d_main.h"
#include "doom_state.h"
#include "doomgeneric.h"
#include "doomkeys.h"
#include "doomstat.h"
#include "foreground.h"
#include "frame_digest.h"
#include "g_game.h"
#include "i_timer.h"
#include "indexed_frame.h"
#include "irq_timer.h"
#include "lcd.h"
#include "m_menu.h"
#include "monitor.h"
#include "session.h"
#include "viewer.h"
#include <stdlib.h>
#include <string.h>

#define CHECK(expr)                                                            \
    do                                                                         \
    {                                                                          \
        if (!(expr))                                                           \
        {                                                                      \
            fprintf(stderr, "Tic %u line %d failed %s\n", game.tics, __LINE__, \
                    #expr);                                                    \
            exit(1);                                                           \
        }                                                                      \
    } while (0)

enum
{
    FIRE = 1 << BUTTON_FIRE,
    FORWARD = 1 << BUTTON_FORWARD,
    LEFT = 1 << BUTTON_LEFT,
    RIGHT = 1 << BUTTON_RIGHT,
    HOME = LEFT | RIGHT,
    PAUSE = 1 << BUTTON_PAUSE
};
uint64_t now, tick_step;
uint32_t registers[4], pins;
uint8_t doom_framebuffer[SCREENWIDTH * SCREENHEIGHT];

uint8_t *devices_pixels(void)
{
    return doom_framebuffer;
}

const uint8_t *doomgeneric_benchmark_wad;
size_t doomgeneric_benchmark_wad_size;
static struct console_game game;
static struct button_stream queue;
static unsigned delay, sessions, presses;
static bool in_pause, quit, jam;
static uint16_t at_resume;
static uint8_t snapshot[FRAME_SIZE];
static bool allocated, starve;
static unsigned allocations, starts, resumes;

void telemetry_play(bool resume)
{
    if (resume)
        ++resumes;
    else
        ++starts;
}

static bool measured_hangar;
void telemetry_frame(bool hangar)
{
    measured_hangar = hangar;
}

void *sample_alloc(size_t bytes)
{
    CHECK(bytes == sizeof(snapshot) && !allocated);
    if (starve)
        return NULL;
    allocated = true;
    ++allocations;
    return snapshot;
}

void sample_free(void *ptr)
{
    CHECK(ptr == snapshot && allocated);
    allocated = false;
    if (jam)
    {
        // The panel stalls only after the game has reacquired it.
        registers[LCD_STATUS] = LCD_HAS_PANEL_ONLY;
        tick_step = IRQ_TIMER_HZ;
    }
}

extern byte native_palette[768];
extern short itemOn;
void D_Display(void);
void M_Options(int choice);
void M_Sound(int choice);

enum button_result rd32_buttons_take(struct button_sample *sample)
{
    return button_stream_take(&queue, sample);
}

struct button_sample rd32_buttons_flush(void)
{
    return (struct button_sample){now, button_stream_flush(&queue)};
}

struct button_stats rd32_buttons_stats(void)
{
    return (struct button_stats){queue.peak, queue.resyncs};
}

static void buttons(uint16_t mask)
{
    pins = mask;
    button_stream_sample(&queue, pins, now, 1);
    button_stream_sample(&queue, pins, ++now, 1);
}

void session_fault(void)
{
    abort();
}
bool session_quitting(void)
{
    return quit && in_pause;
}
void remote_resume(void)
{
    CHECK(in_pause);
    in_pause = false;
}
static bool drained(void)
{
    return true;
}

bool launcher_pause(void)
{
    CHECK(!in_pause && allocated && foreground_menu());
    in_pause = true;
    memset(foreground_pixels(DASHBOARD), 0x5a, sizeof(doom_framebuffer));
    foreground_color(DASHBOARD, 19, 0x1234);
    registers[LCD_PRESENT] = 0;
    buttons(0);
    now += (uint64_t)delay * IRQ_TIMER_HZ;
    buttons(at_resume);
    ++sessions;
    return true;
}

int DG_GetKey(int *pressed, unsigned char *key)
{
    if (!console_get_key(&game, pressed, key))
        return 0;
    if (*key == KEY_FIRE && *pressed)
        ++presses;
    return 1;
}
void DG_DrawFrame(void)
{
    home_palette(native_palette);
}
void DG_Init(void)
{
}
void DG_SetWindowTitle(const char *title)
{
    (void)title;
}
void I_InitTimer(void)
{
}
void I_Sleep(int ms)
{
    (void)ms;
    abort();
}
void I_WaitVBL(int count)
{
    (void)count;
    abort();
}
int I_GetTime(void)
{
    return game.tics;
}
int I_GetTimeMS(void)
{
    return now / (IRQ_TIMER_HZ / 1000);
}

static void tick(uint16_t held)
{
    uint32_t tic = game.tics;
    buttons(held);
    now = tic_clock_next(&game.input.clock);
    console_advance(&game, now);
    CHECK(game.tics == tic + 1 && !game.input.dropped_tics);
    D_Display();
}

static uint32_t state(void)
{
    struct doom_state s = capture_state(&game);
    s.held = 0; // Physical input is deliberately neutralized across owners.
    const unsigned char *bytes = (const unsigned char *)&s;
    uint32_t hash = 2166136261u;
    for (unsigned i = 0; i < sizeof(s); ++i)
        hash = (hash ^ bytes[i]) * 16777619u;
    return hash;
}

static void suspend(unsigned seconds, uint16_t extra)
{
    unsigned before = sessions;
    delay = seconds;
    // The first turn arrives one tic early. Neither direction may edit a
    // slider.
    tick(LEFT | extra);
    for (int i = 0; i < 21; ++i)
    {
        tick(HOME | extra);
        CHECK(home_continue(&game, drained) && sessions == before);
    }
    tick(HOME | extra);
    uint32_t digest = state(), frame = frame_digest(doom_framebuffer);
    CHECK(home_continue(&game, drained) && sessions == before + 1);
    CHECK(state() == digest && frame_digest(doom_framebuffer) == frame);
    CHECK(!in_pause && game.input.clock.deadline == now);
    CHECK(registers[LCD_PRESENT] == LCD_PRESENT_PANEL_ONLY);
    const byte *rgb = native_palette + 255 * 3;
    unsigned last =
        ((rgb[0] >> 3) << 11) | ((rgb[1] >> 2) << 5) | (rgb[2] >> 3);
    CHECK(registers[LCD_PALETTE] == ((255u << 16) | last));
    printf("%u s, tic %u, state %08x, picture %08x restored\n", seconds,
           game.tics, digest, frame);
    tick(at_resume);
    CHECK(!players[0].cmd.forwardmove && !players[0].cmd.angleturn);
}

static void repeat(void)
{
    // Synthesize the hold from two clock samples. The world and renderer
    // stay parked. Each pass still transfers the frame and reclaims the
    // one allocation available from the test heap.
    unsigned initial = sessions, prior = allocations;
    uint32_t hash = state(), picture = frame_digest(doom_framebuffer);
    delay = 1;
    for (unsigned i = 0; i < 1000; ++i)
    {
        home_edge((struct button_sample){now, HOME}, false);
        now += 600 * (IRQ_TIMER_HZ / 1000);
        home_controls(HOME, now, true);
        CHECK(home_continue(&game, drained));
        CHECK(!allocated && !in_pause && state() == hash &&
              frame_digest(doom_framebuffer) == picture);
    }
    CHECK(sessions == initial + 1000 && allocations == prior + 1000);
    printf("1000 pauses, 1000 snapshots released, state %08x\n", hash);
}

// Releasing Left first must keep turning Right on the next tic.
static void short_chord_to_right(void)
{
    tick(0);
    tick(LEFT);
    CHECK(players[0].cmd.angleturn > 0);
    tick(HOME);
    CHECK(!players[0].cmd.angleturn);
    tick(RIGHT);
    CHECK(players[0].cmd.angleturn < 0);
    tick(0);
}

static void exercise(void)
{
    CHECK(home_controls(HOME | FIRE, now, false) == FIRE);
    CHECK(home_controls(HOME, now, true) == 0);
    CHECK(home_controls(RIGHT, now, true) == 0);
    CHECK(home_controls(0, now, true) == 0);
    short_chord_to_right();
    at_resume = 255;
    suspend(1, FORWARD);
    CHECK(!presses && !paused && !menuactive && !players[0].cmd.buttons);
    at_resume = 0;
    tick(0);
    tick(FIRE);
    CHECK(presses == 1 && players[0].cmd.buttons == BT_ATTACK);
    tick(0);
    tick(PAUSE);
    tick(0);
    CHECK(paused);
    suspend(3, 0);
    CHECK(paused);
    tick(PAUSE);
    tick(0);
    CHECK(!paused);
    players[0].damagecount = 60;
    suspend(70, 0);
    CHECK(players[0].damagecount > 0);
    gameaction = ga_loadlevel;
    tick(HOME);
    CHECK(game.restarts == 1);
    for (unsigned i = 0; i < 22; ++i)
        tick(HOME);
    CHECK(home_continue(&game, drained) && sessions == 4);
    tick(0);
    tick(1 << BUTTON_MENU);
    tick(0);
    CHECK(menuactive);
    M_Options(0);
    itemOn = 3;
    int size = screenblocks;
    suspend(1, 0);
    CHECK(menuactive && screenblocks == size);
    tick(LEFT);
    tick(0);
    tick(0);
    CHECK(screenblocks == size - 1);
    M_Sound(0);
    itemOn = 0;
    sfxVolume = 0;
    suspend(1, 0);
    CHECK(menuactive && !sfxVolume);
    puts(
        "Held fire, release, pause, damage, level load, size and sound passed");
    repeat();
    unsigned before = sessions;
    home_edge((struct button_sample){now, HOME}, false);
    now += IRQ_TIMER_HZ;
    home_edge((struct button_sample){now - IRQ_TIMER_HZ, HOME}, true);
    home_controls(HOME, now, true);
    CHECK(home_continue(&game, drained) && sessions == before);
    starve = true;
    now += IRQ_TIMER_HZ;
    home_controls(HOME, now, true);
    CHECK(home_continue(&game, drained) && sessions == before && !allocated);
    CHECK(foreground_pixels(GAME) == doom_framebuffer);
    puts("Overflow restarted the hold and failed allocation kept game "
         "ownership");
}

static void failed_resume(void)
{
    starve = false;
    for (unsigned i = 0; i < 2; i++)
    {
        quit = i == 0;
        jam = i == 1;
        home_edge((struct button_sample){now, 0}, false);
        home_edge((struct button_sample){now, HOME}, false);
        now += IRQ_TIMER_HZ;
        home_controls(HOME, now, false);
        CHECK(!home_continue(&game, drained));
        CHECK(in_pause);
        if (quit)
        {
            CHECK(allocated &&
                  foreground_pixels(DASHBOARD) == doom_framebuffer);
            // Model disposal of the private heap and the next launch.
            allocated = in_pause = false;
            CHECK(foreground_game(drained));
        }
        else
        {
            CHECK(!allocated && foreground_pixels(GAME) == doom_framebuffer);
            CHECK(tick_step == IRQ_TIMER_HZ);
        }
    }
}

int main(int argc, char **argv)
{
    CHECK(argc == 2);
    FILE *wad = fopen(argv[1], "rb");
    CHECK(wad && !fseek(wad, 0, SEEK_END));
    long size = ftell(wad);
    CHECK(size > 0 && !fseek(wad, 0, SEEK_SET));
    uint8_t *data = calloc(1, size);
    CHECK(data && fread(data, 1, size, wad) == (size_t)size && !fclose(wad));
    doomgeneric_benchmark_wad = data;
    doomgeneric_benchmark_wad_size = size;
    registers[LCD_STATUS] = LCD_IDLE | LCD_HAS_PANEL_ONLY;
    CHECK(foreground_game(drained));
    char *args[] = {"doomgeneric", "-iwad",  "doom1.wad", "-warp",    "1",
                    "1",           "-skill", "3",         "-nosound", "-nodeh",
                    "-mb",         "6",      NULL};
    singletics = true;
    doomgeneric_Create(sizeof(args) / sizeof(*args) - 1, args);
    console_buttons_start(&game, IRQ_TIMER_HZ);
    exercise();
    CHECK(starts == 1 && resumes == sessions);
    GameMode_t mode = gamemode;
    gamemode = commercial;
    measured_hangar = true;
    home_drawn();
    CHECK(!measured_hangar);
    gamemode = mode;
    failed_resume();
    CHECK(resumes == sessions - 2);
}

bool viewer_connected(void)
{
    return false;
}

bool viewer_mirror(void)
{
    return false;
}
