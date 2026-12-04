"""Apply the RD32I engine port to the prepared doom_tiny sources."""

from pathlib import Path


def replace(path: Path, old: str, new: str) -> None:
    source = path.read_text()
    if source.count(old) != 1:
        raise ValueError(f"Expected one engine port match in {path}: {old!r}")
    path.write_text(source.replace(old, new, 1))


def prepare(root: Path) -> None:
    src = root / "src"
    replace(
        src / "doomtype.h",
        "#if PICO_ON_DEVICE\n#include <assert.h>",
        '#if DOOM_RD32I\n#include "doom_shortptr.h"\n#elif PICO_ON_DEVICE\n#include <assert.h>',
    )
    replace(src / "i_swap.h", "#if !PICO_ON_DEVICE", "#if !PICO_ON_DEVICE && !DOOM_RD32I")
    replace(src / "doom/m_menu.c", '#else\n    // "Game" for Network', '#elif NET_MENU\n    // "Game" for Network')
    main = src / "doom/d_main.c"
    replace(main, '#include "doomstat.h"', '#include "doomstat.h"\n#include "doom_platform.h"')
    replace(main, "void D_DoomLoop (void)\n{", "static void doom_init_loop(void)\n{")
    replace(
        main,
        "    while (1)\n    {\n        D_RunFrame();",
        "}\n\nvoid D_DoomLoop(void)\n{\n    doom_init_loop();\n    while (1)\n    {\n        D_RunFrame();",
    )
    replace(main, "void D_DoomMain (void)\n{", "enum doom_boot { TITLE, E1M1, DEMO1 };\nstatic void doom_main(enum doom_boot boot)\n{")
    replace(main, "    autostart = false;", "    autostart = boot == E1M1;")
    replace(main, "    if (gameaction != ga_loadgame )", '    if (boot == DEMO1) G_DeferedPlayDemo("demo1");\n    else if (gameaction != ga_loadgame )')
    replace(
        main,
        "    D_DoomLoop ();  // never returns\n}",
        """    if (boot != TITLE)
    {
        singletics = true;
        doom_init_loop();
        wipegamestate = gamestate;
        D_RunFrame();
        return;
    }

    D_DoomLoop();
}

void D_DoomMain(void)
{
    doom_main(TITLE);
}

void doom_start_e1m1(void)
{
    doom_main(E1M1);
}

void doom_start_demo(void)
{
    doom_main(DEMO1);
}

bool doom_step_demo(void)
{
    D_RunFrame();
    return demoplayback;
}""",
    )
    replace(
        src / "doom/g_game.c",
        "player_t        players[MAXPLAYERS];",
        'player_t        players[MAXPLAYERS] __attribute__((section(".bss.doom_shortptr")));',
    )
    replace(
        src / "doom/p_tick.c",
        "thinker_t thinkercap;",
        'thinker_t thinkercap __attribute__((section(".bss.doom_shortptr")));',
    )
    replace(
        src / "doom/d_think.h",
        "#if PICO_ON_DEVICE\nstatic_assert(sizeof(thinker_t)",
        "#if PICO_ON_DEVICE || DOOM_RD32I\nstatic_assert(sizeof(thinker_t)",
    )
    replace(
        src / "z_zone.c",
        "#if PICO_ON_DEVICE\nstatic_assert(sizeof(memblock_t)",
        "#if PICO_ON_DEVICE || DOOM_RD32I\nstatic_assert(sizeof(memblock_t)",
    )
    replace(
        src / "d_loop.c",
        "            if (net_client_connected && lplayer_count < 2) {\n"
        "                net_client_connected = false;\n"
        "                piconet_stop();\n"
        "            }",
        "#if USE_PICO_NET\n"
        "            if (net_client_connected && lplayer_count < 2) {\n"
        "                net_client_connected = false;\n"
        "                piconet_stop();\n"
        "            }\n"
        "#endif",
    )
