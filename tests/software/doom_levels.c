/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "buttons.h"
#include "console_buttons.h"
#include "d_loop.h"
#include "d_main.h"
#include "doom_state.h"
#include "doomdef.h"
#include "doomgeneric.h"
#include "doomkeys.h"
#include "doomstat.h"
#include "frame_digest.h"
#include "g_game.h"
#include "i_timer.h"
#include "i_video.h"
#include "p_local.h"
#include "s_sound.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(test)                                                            \
    do                                                                         \
    {                                                                          \
        if (!(test))                                                           \
        {                                                                      \
            fprintf(stderr, "tic %u, line %d failed %s\n", game.tics,          \
                    __LINE__, #test);                                          \
            exit(1);                                                           \
        }                                                                      \
    } while (0)

static struct console_game game;
static struct button_stream buttons;
static unsigned frames, reads;
static unsigned fire_down, fire_up, forward_down;
static unsigned takes;
static uint64_t now = UINT64_MAX - 44;
static uint64_t start_time, elapsed_tics;
static bool live;
uint8_t doom_framebuffer[SCREENWIDTH * SCREENHEIGHT];
const uint8_t *doomgeneric_benchmark_wad;
size_t doomgeneric_benchmark_wad_size;

/* No interrupt guard on the single-threaded host. Use the guest's filter,
 * queue and consumer with a simulated timer. */
enum button_result rd32_buttons_take(struct button_sample *sample)
{
    enum button_result result = button_stream_take(&buttons, sample);
    if (result != BUTTON_EMPTY)
        ++takes;
    return result;
}

struct button_sample rd32_buttons_flush(void)
{
    start_time = now;
    elapsed_tics = 0;
    return (struct button_sample){now, button_stream_flush(&buttons)};
}

struct button_stats rd32_buttons_stats(void)
{
    return (struct button_stats){buttons.peak, buttons.resyncs};
}

static bool intact(void)
{
    return !game.input.dropped_tics && !game.input.discarded &&
           !game.input.losses && !console_button_losses();
}

static void qualify(uint64_t start, uint16_t mask, uint64_t gap)
{
    button_stream_sample(&buttons, mask, start, gap);
    button_stream_sample(&buttons, mask, start + gap, gap);
}

/* Leave an overflow pending at the current time, with all buttons up. */
static void overflow_until_now(uint32_t hz)
{
    uint64_t gap = (hz + 199ull) / 200;
    uint64_t at = now - 2 * 258 * gap;
    CHECK(!buttons.current.held && !buttons.depth && !buttons.lost);
    for (unsigned i = 1; i <= 258; ++i, at += 2 * gap)
        qualify(at, i & 1, gap);
    CHECK(buttons.depth == 256 && buttons.lost && !buttons.current.held);
}

int DG_GetKey(int *pressed, unsigned char *key)
{
    CHECK(live || !game.changed);
    if (!console_get_key(&game, pressed, key))
        return 0;
    if (*key == KEY_UPARROW && *pressed)
        ++forward_down;
    if (*key == KEY_FIRE)
    {
        if (*pressed)
            ++fire_down;
        else
            ++fire_up;
    }
    return 1;
}

int I_GetTime(void)
{
    ++reads;
    return (int)game.tics;
}

int I_GetTimeMS(void)
{
    CHECK(!live);
    return 0;
}

void DG_DrawFrame(void)
{
    ++frames;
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

enum step
{
    PLAY,
    LOAD,
    LOAD_IN_BATCH,
    LOAD_WITH_DEFERRED_PRESS
};

static void advance_to(uint16_t keys, enum step step, uint16_t after_load)
{
    struct input_sample sample;
    CHECK(!console_peek(&sample));
    uint64_t gap = (game.hz + 199ull) / 200;
    qualify(now, keys, gap);
    if (step == LOAD_WITH_DEFERRED_PRESS)
        qualify(now + 2 * gap, keys | (1u << BUTTON_FIRE), gap);
    /* Rounding each interval separately drifts on fractional clocks. */
    elapsed_tics += step == LOAD_IN_BATCH ? 6 : 1;
    now = start_time + (elapsed_tics * game.hz + TICRATE - 1) / TICRATE;
    uint64_t poll = now;
    unsigned loads = game.restarts;
    int before = gametic;
    if (step != PLAY)
    {
        /* The task samples time before the load. Two seconds elapse and a
         * tap arrives while loading, before it snapshots held keys again. */
        qualify(now, keys ^ (1 << BUTTON_PAUSE), gap);
        qualify(now + game.hz - gap, after_load, gap);
        now += 2ull * game.hz;
        ++loads;
    }
    console_advance(&game, poll);
    CHECK(gametic == before + 1 && game.tics + 1 == (unsigned)gametic);
    CHECK(reads == (unsigned)gametic && game.restarts == loads);
    CHECK(!game.changed && !console_peek(&sample) && !buttons.depth &&
          !buttons.lost);
    CHECK(intact());
    if (step != PLAY)
        CHECK(game.input.clock.deadline == now);
}

static void advance(uint16_t keys, enum step step)
{
    advance_to(keys, step, keys);
}

void D_Display(void);

/* Independent of the guest's palette conversion and the RTL scaler.
 * The panel includes two black borders around a 240 by 180 image. */
static void record_panel(void)
{
    extern byte native_palette[256 * 3];
    uint16_t colors[256];
    uint32_t palette = 2166136261u;
    for (unsigned i = 0; i < 256; ++i)
    {
        const byte *rgb = native_palette + 3 * i;
        colors[i] = (rgb[0] >> 3) << 11 | (rgb[1] >> 2) << 5 | (rgb[2] >> 3);
        palette = (palette ^ colors[i]) * 16777619u;
    }
    uint32_t picture = 2166136261u;
    for (unsigned y = 0; y < 240; ++y)
        for (unsigned x = 0; x < 240; ++x)
        {
            uint16_t rgb = 0;
            if (y >= 30 && y < 210)
            {
                unsigned row = (y - 30) * SCREENHEIGHT / 180;
                unsigned col = x * SCREENWIDTH / 240;
                rgb = colors[doom_framebuffer[row * SCREENWIDTH + col]];
            }
            picture = (picture ^ rgb) * 16777619u;
        }
    printf("P %u %08x %08x\n", game.tics, (unsigned)palette, (unsigned)picture);
}

static void record_frame(bool lcd)
{
    CHECK(frames == game.tics + 1);
    struct doom_state state = capture_state(&game);
    print_state(&state);
    printf(" %08x\n", (unsigned)frame_digest(doom_framebuffer));
    if (lcd)
        record_panel();
}

static uint16_t read_mask(char **text)
{
    char *start = *text;
    unsigned long mask = strtoul(start, text, 10);
    CHECK(*text != start && *text - start <= 3 && mask < (1u << BUTTON_COUNT));
    return (uint16_t)mask;
}

/* One held mask per command. A load takes trigger:held because the input
 * can change during setup. Always draw, including the startup frame. */
static void walk(uint32_t hz, bool lcd)
{
    live = true;
    console_buttons_start(&game, hz);
    record_frame(lcd);
    char line[sizeof("511:511\n")];
    while (fgets(line, sizeof(line), stdin))
    {
        char *next = line;
        uint16_t mask = read_mask(&next);
        bool load = *next == ':';
        uint16_t held = mask;
        if (load)
        {
            ++next;
            held = read_mask(&next);
        }
        CHECK(!strcmp(next, "\n"));
        I_StartFrame();
        advance_to(mask, load ? LOAD : PLAY, held);
        S_UpdateSounds(players[consoleplayer].mo);
        CHECK(screenvisible);
        D_Display();
        record_frame(lcd);
    }
    CHECK(feof(stdin) && !ferror(stdin) && game.tics);
    CHECK(!console_buttons_finish() && intact());
}

static void transition(void)
{
    uint16_t forward = 1 << BUTTON_FORWARD;
    fixed_t x = players[0].mo->x;
    fixed_t y = players[0].mo->y;
    advance(forward, PLAY);
    CHECK(players[0].cmd.forwardmove == 25);
    CHECK(players[0].mo->x != x || players[0].mo->y != y);
    gameaction = ga_loadlevel;
    advance(forward, LOAD_IN_BATCH);
    advance(forward, PLAY);
    CHECK(players[0].cmd.forwardmove == 25 && gamemap == 1);
    G_ExitLevel();
    advance(forward, PLAY);
    CHECK(gamestate == GS_INTERMISSION);
    G_WorldDone();
    advance(forward, LOAD);
    advance(forward, PLAY);
    CHECK(gamestate == GS_LEVEL && gamemap == 2 &&
          players[0].cmd.forwardmove == 25);
    advance(0, PLAY);
    CHECK(!players[0].cmd.forwardmove);

    /* No new event follows either load. Only the snapshot can supply
     * the press or release that happened while the task was busy. */
    gameaction = ga_loadlevel;
    advance_to(0, LOAD, forward);
    advance(forward, PLAY);
    CHECK(players[0].cmd.forwardmove == 25);
    gameaction = ga_loadlevel;
    advance_to(forward, LOAD, 0);
    advance(0, PLAY);
    CHECK(!players[0].cmd.forwardmove);
}

static void check_level(enum console_button button, uint16_t key)
{
    if (button == BUTTON_USE)
    {
        P_DamageMobj(players[0].mo, NULL, NULL, 1000);
        CHECK(players[0].playerstate == PST_DEAD);
        advance(key, PLAY);
        CHECK(players[0].playerstate == PST_REBORN);
    }
    else
    {
        advance(key, PLAY);
        gameaction = ga_loadlevel;
    }
    advance(key, LOAD);
    advance(key, PLAY);
    CHECK(players[0].playerstate == PST_LIVE);
    ticcmd_t cmd = players[0].cmd;
    switch (button)
    {
    case BUTTON_FIRE:
        CHECK(cmd.buttons == BT_ATTACK);
        break;
    case BUTTON_USE:
        CHECK(cmd.buttons == BT_USE && players[0].usedown);
        break;
    case BUTTON_FORWARD:
        CHECK(cmd.forwardmove == 25);
        break;
    case BUTTON_BACK:
        CHECK(cmd.forwardmove == -25);
        break;
    case BUTTON_LEFT:
        CHECK(cmd.angleturn > 0);
        break;
    case BUTTON_RIGHT:
        CHECK(cmd.angleturn < 0);
        break;
    default:
        abort();
    }
    advance(0, PLAY);
    cmd = players[0].cmd;
    CHECK(!cmd.forwardmove && !cmd.angleturn && !cmd.buttons);
}

static void toggle_twice(enum console_button button, uint16_t key)
{
    int before = leveltime;
    advance(key, PLAY);
    CHECK(!!paused == (button == BUTTON_PAUSE));
    CHECK(!!menuactive == (button == BUTTON_MENU));
    CHECK(!!automapactive == (button == BUTTON_MAP));
    advance(key, PLAY);
    advance(0, PLAY);
    if (button == BUTTON_PAUSE)
        CHECK(paused && leveltime == before);
    advance(key, PLAY);
    CHECK(!paused && !menuactive && !automapactive);
    if (button == BUTTON_PAUSE)
        CHECK(leveltime == before + 1);
}

static void check_toggle(enum console_button button, uint16_t key)
{
    toggle_twice(button, key);
    gameaction = ga_loadlevel;
    advance(key, LOAD);
    weapontype_t weapon = players[0].readyweapon;
    advance(key, PLAY);
    CHECK(!paused && !menuactive && !automapactive);
    CHECK(players[0].readyweapon == weapon && !players[0].cmd.buttons);
    advance(0, PLAY);
    /* Suppression must end on release. */
    toggle_twice(button, key);
    advance(0, PLAY);
    CHECK(!paused && !menuactive && !automapactive);
}

static void tap(enum console_button button)
{
    advance(1u << button, PLAY);
    CHECK(!players[0].cmd.buttons);
    advance(0, PLAY);
    CHECK(!players[0].cmd.buttons);
}

static void open_skills(void)
{
    tap(BUTTON_MENU);
    tap(BUTTON_FIRE); /* New Game */
    tap(BUTTON_FIRE); /* Episode 1 */
    CHECK(menuactive);
}

static void select_skill(skill_t skill)
{
    unsigned presses = fire_down, releases = fire_up;
    uint16_t fire = 1u << BUTTON_FIRE;
    advance(fire, LOAD);
    CHECK(!menuactive && gameskill == skill && gamemap == 1 &&
          gameepisode == 1 && gamestate == GS_LEVEL);
    advance(fire, PLAY);
    CHECK(!players[0].cmd.buttons);
    advance(0, PLAY);
    CHECK(fire_down == presses + 1 && fire_up == releases + 1);
    CHECK(!players[0].cmd.buttons && !players[0].cmd.forwardmove);
    advance(fire, PLAY);
    CHECK(players[0].cmd.buttons == BT_ATTACK);
    advance(0, PLAY);
    CHECK(!players[0].cmd.buttons);
}

static void check_menu(void)
{
    CHECK(gameskill == sk_medium);
    open_skills();
    tap(BUTTON_BACK); /* down from Hurt Me Plenty */
    select_skill(sk_hard);

    open_skills();
    tap(BUTTON_BACK); /* down from the previous selection */
    tap(BUTTON_FIRE);
    CHECK(menuactive);
    tap(BUTTON_MENU); /* cancel Nightmare */
    CHECK(!menuactive && gameskill == sk_hard);

    open_skills();
    tap(BUTTON_FIRE);
    CHECK(menuactive);
    select_skill(sk_nightmare);

    /* Check a normal release before a load can clear a stale selection. */
    uint16_t fire = 1u << BUTTON_FIRE;
    check_level(BUTTON_FIRE, fire);

    /* Both edges occur during loads. Only the two snapshots distinguish
     * a new gameplay press from the old menu selection. */
    open_skills();
    tap(BUTTON_FORWARD);
    advance_to(fire, LOAD, 0);
    CHECK(!menuactive && gameskill == sk_hard);
    gameaction = ga_loadlevel;
    advance_to(0, LOAD, fire);
    advance(fire, PLAY);
    CHECK(players[0].cmd.buttons == BT_ATTACK);
    advance(0, PLAY);
    CHECK(!players[0].cmd.buttons);
}

static void check_deferred_press(void)
{
    /* A low-resolution test clock needs space for two qualified changes
     * in one command. Keep the original clock for all earlier cases. */
    if (game.hz < 4 * TICRATE)
        console_game_start(&game, 4 * TICRATE);
    uint16_t forward = 1 << BUTTON_FORWARD;
    advance(forward | (1u << BUTTON_FIRE), PLAY);
    CHECK(players[0].cmd.forwardmove == 25 &&
          players[0].cmd.buttons == BT_ATTACK);
    unsigned moves = forward_down, shots = fire_down, prior = takes;
    /* Release fire, then press again within the same tic. The release is
     * delivered and the press waits privately while the level reloads. */
    gameaction = ga_loadlevel;
    advance(forward, LOAD_WITH_DEFERRED_PRESS);
    CHECK(takes == prior + 2);
    advance(forward, PLAY);
    CHECK(players[0].cmd.forwardmove == 25 && !players[0].cmd.buttons);
    advance(forward, PLAY);
    CHECK(players[0].cmd.forwardmove == 25 && !players[0].cmd.buttons);
    CHECK(forward_down == moves + 1 && fire_down == shots);
    advance(0, PLAY);
    CHECK(!players[0].cmd.forwardmove);
}

static void check_loss_during_load(void)
{
    unsigned loads = game.restarts;
    gameaction = ga_loadlevel;
    uint64_t poll = now + 1 + (game.hz - 1) / TICRATE;
    now = poll + 4ull * game.hz;
    overflow_until_now(game.hz);
    console_advance(&game, poll);
    CHECK(game.restarts == loads + 1 && game.input.clock.deadline == now);
    CHECK(rd32_buttons_stats().resyncs == 2 && console_button_losses() == 1);
    CHECK(!intact());
    CHECK(console_buttons_finish() == 1);
}

static void check_final_loss(void)
{
    console_buttons_start(&game, game.hz);
    advance(0, PLAY);
    unsigned prior = rd32_buttons_stats().resyncs;
    now += 4ull * game.hz;
    overflow_until_now(game.hz);
    CHECK(rd32_buttons_stats().resyncs == prior);
    CHECK(console_buttons_finish() == 1);
    CHECK(rd32_buttons_stats().resyncs == prior + 1 && !intact());
    CHECK(!buttons.lost && !buttons.depth);
}

static void check_queue(bool retain, bool overflow)
{
    buttons = (struct button_stream){0};
    console_buttons_start(&game, game.hz);
    struct input_sample sample;
    /* Start the full queue away from index zero so its tail wraps. */
    for (unsigned i = 0; i < 8; ++i)
    {
        qualify(now, !(i & 1), 1);
        now += 2;
        CHECK(console_peek(&sample));
        console_pop();
    }
    uint64_t epoch = now;
    if (retain)
    {
        qualify(now, 1, 1);
        now += 2;
        CHECK(console_peek(&sample) && sample.at == epoch + 1 &&
              sample.held == 1);
    }
    uint64_t base = now;
    for (unsigned i = 1; i <= 256 + 2 * overflow; ++i)
    {
        qualify(now, (i & 1) ^ retain, 1);
        now += 2;
        CHECK(buttons.lost == (i > 256));
    }
    CHECK(rd32_buttons_stats().peak == 256 && buttons.depth == 256);
    if (retain)
    {
        CHECK(console_peek(&sample) && sample.at == epoch + 1 &&
              sample.held == 1);
        CHECK(!rd32_buttons_stats().resyncs);
        console_pop();
    }
    if (overflow)
    {
        /* Two more changes bring the mask back to its previous state. */
        CHECK(console_peek(&sample) && sample.at == now - 1 &&
              sample.held == retain);
        CHECK(rd32_buttons_stats().resyncs == 1 && !intact());
        console_pop();
    }
    else
    {
        for (unsigned i = 1; i <= 256; ++i)
        {
            CHECK(console_peek(&sample) && sample.at == base + 2 * i - 1);
            CHECK(sample.held == ((i & 1) ^ retain));
            console_pop();
        }
        CHECK(intact());
    }
    CHECK(!console_peek(&sample));
    if (retain)
    {
        /* A release can be waiting privately at the last cutoff. */
        qualify(now, 0, 1);
        now += 2;
        CHECK(console_peek(&sample) && !sample.held);
    }
    CHECK(console_buttons_finish() == (unsigned)overflow);
    CHECK(!console_peek(&sample));
}

int main(int argc, char **argv)
{
    CHECK(argc == 3 ||
          ((argc == 4 || argc == 5) && !strcmp(argv[3], "--walk")));
    CHECK(argc != 5 || !strcmp(argv[4], "--lcd"));
    char *end;
    unsigned long hz = strtoul(argv[2], &end, 10);
    CHECK(!*end && hz >= TICRATE && hz <= UINT32_MAX);
    FILE *wad = fopen(argv[1], "rb");
    CHECK(wad && fseek(wad, 0, SEEK_END) == 0);
    long length = ftell(wad);
    CHECK(length > 0 && fseek(wad, 0, SEEK_SET) == 0);
    uint8_t *data = malloc((size_t)length);
    CHECK(data && fread(data, 1, (size_t)length, wad) == (size_t)length);
    CHECK(fclose(wad) == 0);
    doomgeneric_benchmark_wad = data;
    doomgeneric_benchmark_wad_size = (size_t)length;
    char *args[] = {"doomgeneric", "-iwad",  "doom1.wad", "-warp",    "1",
                    "1",           "-skill", "3",         "-nosound", "-nodeh",
                    "-mb",         "6",      NULL};
    singletics = true;
    doomgeneric_Create(sizeof(args) / sizeof(*args) - 1, args);
    CHECK(gamestate == GS_LEVEL && gamemap == 1 && gameepisode == 1);
    CHECK(frames == 1 && gametic == 1 && reads == 1);
    if (argc >= 4)
    {
        walk((uint32_t)hz, argc == 5);
        return 0;
    }
    /* The hook can fill the queue while the player is still at the shell. */
    overflow_until_now((uint32_t)hz);
    CHECK(!rd32_buttons_stats().resyncs);
    live = true;
    console_buttons_start(&game, (uint32_t)hz);
    CHECK(rd32_buttons_stats().resyncs == 1 && intact());
    transition();
    for (unsigned i = 0; i < BUTTON_COUNT; ++i)
    {
        if (i == BUTTON_PAUSE || i == BUTTON_MENU || i == BUTTON_MAP)
            check_toggle(i, 1u << i);
        else
            check_level(i, 1u << i);
    }
    check_menu();
    CHECK(game.restarts == BUTTON_COUNT + 9);
    check_deferred_press();
    CHECK(game.restarts == BUTTON_COUNT + 10 && intact());
    printf("%u live commands, %u level loads, no dropped tics\n", game.tics,
           game.restarts);
    check_loss_during_load();
    check_final_loss();
    check_queue(false, false);
    check_queue(true, false);
    check_queue(false, true);
    check_queue(true, true);
    return 0;
}
