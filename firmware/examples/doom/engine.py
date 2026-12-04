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
