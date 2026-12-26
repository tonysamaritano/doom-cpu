/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_game.h"
#include "d_loop.h"
#include "d_main.h"
#include "doomdef.h"
#include "doomgeneric.h"
#include "doomkeys.h"
#include "doomstat.h"
#include "g_game.h"
#include "i_timer.h"
#include "i_video.h"
#include "p_local.h"

#include <stdio.h>
#include <stdlib.h>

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
static struct input_sample samples[3];
static unsigned head, tail, frames, reads;
static unsigned fire_down, fire_up;
static uint64_t now = UINT64_MAX - 44;
static uint16_t held;
static bool live;
uint8_t doom_framebuffer[SCREENWIDTH * SCREENHEIGHT];
const uint8_t *doomgeneric_benchmark_wad;
size_t doomgeneric_benchmark_wad_size;

bool console_peek(struct input_sample *sample)
{
    if (head == tail)
        return false;
    *sample = samples[head];
    return true;
}

void console_pop(void)
{
    CHECK(head < tail);
    ++head;
}

struct input_sample console_resync(void)
{
    head = tail = 0;
    return (struct input_sample){now, held};
}

int DG_GetKey(int *pressed, unsigned char *key)
{
    CHECK(live || !game.changed);
    if (!console_get_key(&game, pressed, key))
        return 0;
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
    LOAD_IN_BATCH
};

static void advance_to(uint16_t keys, enum step step, uint16_t after_load)
{
    CHECK(head == tail);
    head = tail = 0;
    if (keys != held)
        samples[tail++] = (struct input_sample){now + 1, keys};
    held = keys;
    uint64_t due = step == LOAD_IN_BATCH ? 6 : 1;
    now += (due * game.hz + TICRATE - 1) / TICRATE;
    uint64_t poll = now;
    unsigned loads = game.restarts;
    int before = gametic;
    if (step != PLAY)
    {
        /* The task samples time before the load. Two seconds elapse and a
         * tap arrives while loading, before it snapshots held keys again. */
        samples[tail++] =
            (struct input_sample){now + 1, held ^ (1 << BUTTON_PAUSE)};
        held = after_load;
        samples[tail++] = (struct input_sample){now + game.hz, held};
        now += 2ull * game.hz;
        ++loads;
    }
    console_advance(&game, poll);
    CHECK(gametic == before + 1 && game.tics + 1 == (unsigned)gametic);
    CHECK(reads == (unsigned)gametic && game.restarts == loads);
    CHECK(!game.changed && head == tail);
    CHECK(!game.input.dropped_tics && !game.input.discarded &&
          !game.input.losses);
}

static void advance(uint16_t keys, enum step step)
{
    advance_to(keys, step, keys);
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

    /* Both edges occur during loads. Only the two snapshots distinguish
     * a new gameplay press from the old menu selection. */
    uint16_t fire = 1u << BUTTON_FIRE;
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

int main(int argc, char **argv)
{
    CHECK(argc == 3);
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
    live = true;
    console_game_start(&game, (uint32_t)hz);
    transition();
    for (unsigned i = 0; i < BUTTON_COUNT; ++i)
    {
        if (i == BUTTON_PAUSE || i == BUTTON_MENU || i == BUTTON_MAP)
            check_toggle(i, 1u << i);
        else
            check_level(i, 1u << i);
    }
    check_menu();
    CHECK(game.restarts == BUTTON_COUNT + 8);
    /* A fresh gameplay press must still survive a normal reload. */
    check_level(BUTTON_FIRE, 1u << BUTTON_FIRE);
    printf("%u live commands, %u level loads, no dropped tics\n", game.tics,
           game.restarts);
    return 0;
}
