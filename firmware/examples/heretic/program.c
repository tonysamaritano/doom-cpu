/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_home.h"
#include "console_remote.h"
#include "console_wait.h"
#include "d_loop.h"
#include "doomdef.h"
#include "doomkeys.h"
#include "foreground.h"
#include "i_system.h"
#include "i_timer.h"
#include "i_video.h"
#include "indexed_frame.h"
#include "m_controls.h"
#include "monitor.h"
#include "p_local.h"
#include "protocol.h"
#include "saves.h"
#include "session.h"
#include "texel_pipeline_v1.h"
#include "v_video.h"
#include "walls.h"
#include <stdlib.h>

void D_Display(void);
void R_Init(void);

int gametic, ticdup = 1;
boolean singletics = true;
static ticcmd_t commands[MAXPLAYERS];
ticcmd_t *netcmds = commands;
pixel_t *I_VideoBuffer;
int usegamma;
static struct console_game game;

static bool drain(void)
{
    uint64_t start = timer_ticks();
    while (tp1_registers[TEXEL_PIPELINE_V1_REG_STATUS / 4] &
           TEXEL_PIPELINE_V1_STATUS_BUSY)
        if (timer_ticks() - start >= IRQ_TIMER_HZ)
            return false;
    return !(tp1_registers[TEXEL_PIPELINE_V1_REG_STATUS / 4] &
             TEXEL_PIPELINE_V1_STATUS_ERROR);
}

void I_SetPalette(byte *palette)
{
    home_palette(palette);
    foreground_palette(GAME, palette);
}

void I_FinishUpdate(void)
{
    foreground_present(GAME);
    telemetry_frame(false);
}

int I_GetTime(void)
{
    return gametic;
}

static void input(uint32_t keys, int yaw)
{
    // Keep INP1 unchanged. Expand chords before edge detection so releasing
    // the modifier first also releases the corresponding Heretic action.
    static const unsigned char chords[] = {
        STREAM_FORWARD,      STREAM_BACK, STREAM_STRAFE_LEFT,
        STREAM_STRAFE_RIGHT, STREAM_USE,  STREAM_ENTER};
    enum
    {
        ACTIONS = sizeof(chords) / sizeof(chords[0])
    };
    _Static_assert(STREAM_KEY_COUNT + ACTIONS <= 32, "input mask");
    static const unsigned char codes[STREAM_KEY_COUNT + ACTIONS] = {
        [BUTTON_FIRE] = KEY_RCTRL,
        [BUTTON_USE] = ' ',
        [BUTTON_FORWARD] = KEY_UPARROW,
        [BUTTON_PAUSE] = KEY_PAUSE,
        [BUTTON_BACK] = KEY_DOWNARROW,
        [BUTTON_LEFT] = KEY_LEFTARROW,
        [BUTTON_RIGHT] = KEY_RIGHTARROW,
        [BUTTON_MENU] = KEY_ESCAPE,
        [BUTTON_MAP] = KEY_TAB,
        [STREAM_STRAFE_LEFT] = ',',
        [STREAM_STRAFE_RIGHT] = '.',
        [STREAM_RUN] = KEY_RSHIFT,
        [STREAM_STRAFE] = KEY_RALT,
        [STREAM_ENTER] = KEY_ENTER,
        [STREAM_BACKSPACE] = KEY_BACKSPACE,
        [STREAM_YES] = 'y',
        [STREAM_NO] = 'n',
        [STREAM_WEAPON1] = '1',
        [STREAM_WEAPON2] = '2',
        [STREAM_WEAPON3] = '3',
        [STREAM_WEAPON4] = '4',
        [STREAM_WEAPON5] = '5',
        [STREAM_WEAPON6] = '6',
        [STREAM_WEAPON7] = '7',
        [STREAM_KEY_COUNT] = KEY_PGUP,
        KEY_INS,
        KEY_PGDN,
        KEY_DEL,
        KEY_END,
        KEY_HOME};
    if (!MenuActive && (keys & (1u << STREAM_BACKSPACE)))
    {
        keys &= ~(1u << STREAM_BACKSPACE);
        for (unsigned i = 0; i < ACTIONS; ++i)
        {
            uint32_t bit = 1u << chords[i];
            if (keys & bit)
                keys = (keys & ~bit) | (1u << (STREAM_KEY_COUNT + i));
        }
    }
    uint32_t changed = keys ^ game.delivered;
    game.delivered = keys;
    while (changed)
    {
        unsigned i = __builtin_ctz(changed);
        int key = codes[i];
        if (i == BUTTON_FIRE)
        {
            if (keys & (1u << i))
                game.menu_fire = MenuActive;
            if (game.menu_fire)
                key = KEY_ENTER;
        }
        event_t e = {.type = (keys & (1u << i)) ? ev_keydown : ev_keyup,
                     .data1 = key,
                     .data2 = key,
                     .data3 = key};
        D_PostEvent(&e);
        changed &= changed - 1;
    }
    if (yaw && !MenuActive)
    {
        event_t e = {.type = ev_mouse, .data2 = yaw};
        D_PostEvent(&e);
    }
    D_ProcessEvents();
}

static void start_clock(void)
{
    struct input_sample start = console_resync();
    game.hz = IRQ_TIMER_HZ;
    console_start(&game.input, tic_clock_start(start.at, game.hz, TICRATE),
                  start.held);
    remote_resume();
}

int heretic_run(void)
{
    if (!foreground_game(drain))
        return EXIT_FAILURE;
    I_VideoBuffer = foreground_pixels(GAME);
    memset(I_VideoBuffer, 0, FRAME_SIZE);
    V_Init();
    V_RestoreBuffer();
    Z_Init();
    if (!W_AddFile("heretic.wad"))
        I_Error("IWAD unavailable");
    W_GenerateHashTable();
    gamemode = W_CheckNumForName("EXTENDED") >= 0 ? retail : registered;
    // Reuse the viewer's existing yes/no keys outside menus. Enter uses
    // the selected artifact. Prompts still receive the original keys.
    key_invleft = 'n';
    key_invright = 'y';
    playeringame[0] = true;
    MN_Init();
    R_Init();
    raven_lights();
    P_Init();
    SB_Init();
    I_SetPalette(W_CacheLumpName("PLAYPAL", PU_STATIC));
    G_InitNew(sk_medium, 1, 1);
    puts("HERETIC E1M1");
    start_clock();
    while (home_continue(&game, drain))
    {
        uint64_t now = console_wait(&game.input.clock);
        console_poll(&game.input, now);
        uint16_t held;
        while (console_command(&game.input, &held))
        {
            held = home_controls(held, game.input.cutoffs[game.input.next - 1],
                                 MenuActive);
            int yaw;
            uint32_t keys = held | remote_command((uint32_t)now, &yaw);
            input(keys, yaw);
            MN_Ticker();
            int level = levelstarttic;
            G_BuildTiccmd(commands, gametic);
            if (advancedemo)
                D_DoAdvanceDemo();
            G_Ticker();
            ++gametic;
            if (saves_resync() || level != levelstarttic)
                start_clock();
        }
        if (!foreground_idle(GAME))
            return EXIT_FAILURE;
        D_Display();
    }
    return EXIT_SUCCESS;
}
