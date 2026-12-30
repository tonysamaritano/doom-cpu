"""Bind the storage guest to the console archive outside the pinned tree."""

from pathlib import Path
import sys

from benchmark_sources import replace_once, replace_range


def serializer(text):
    text = replace_range(
        text, "static byte saveg_read8(void)", "static short saveg_read16(void)", ""
    )
    text = replace_once(text, "FILE *save_stream;", '#include "console_archive.h"')
    text = replace_once(
        text, "strcmp(read_vcheck, vcheck)", "memcmp(read_vcheck, vcheck, VERSIONSIZE)"
    )
    return text.replace("ftell(save_stream)", "archive_position()")


def game(text):
    text = replace_once(
        text, '#include "p_saveg.h"', '#include "p_saveg.h"\n#include "console_archive.h"'
    )
    text = replace_range(
        text,
        '    save_stream = fopen(savename, "rb");',
        "    savedleveltime = leveltime;",
        """    if (!archive_open(savename))
    {
        players[consoleplayer].message = "SD LOAD FAILED";
        return;
    }

""",
    )
    text = replace_range(
        text, "    fclose(save_stream);", "    if (setsizeneeded)", "    archive_close();\n\n"
    )
    return replace_range(
        text,
        "    char *savegame_file;",
        "    // draw the pattern into the back screen",
        """    boolean ok = archive_save(savegameslot, savedescription);
    gameaction = ga_nothing;
    savedescription[0] = 0;
    players[consoleplayer].message = ok ? DEH_String(GGSAVED) : "SD SAVE FAILED";

""",
    )


def menu(text):
    text = replace_once(text, '#include "p_saveg.h"', '#include "p_saveg.h"\n#include "saves.h"')
    text = replace_range(
        text,
        "void M_ReadSaveStrings(void)\n{",
        "// M_LoadGame & Cie.",
        """void M_ReadSaveStrings(void)
{
    _Static_assert(load_end == SAVE_SLOTS && SAVESTRINGSIZE == SAVE_TITLE,
                   "console and engine slots must match");
    int rc = saves_list(savegamestrings);
    for (int i = 0; i < load_end; ++i)
    {
        LoadMenu[i].status = rc == 0 && savegamestrings[i][0] != 0;
        if (!LoadMenu[i].status)
            M_StringCopy(savegamestrings[i], EMPTYSTRING, SAVESTRINGSIZE);
    }
}

""",
    )
    text = replace_range(
        text,
        "    if (!strcmp(savegamestrings[choice], EMPTYSTRING))",
        "    saveCharIndex =",
        """    if (gamemode == commercial)
        M_snprintf(savegamestrings[choice], SAVESTRINGSIZE, "MAP%02d", gamemap);
    else
        M_snprintf(savegamestrings[choice], SAVESTRINGSIZE, "E%dM%d", gameepisode, gamemap);
""",
    )
    return replace_once(
        text,
        "    if (saveStringEnter)\n    {\n\tswitch(key)",
        "    if (saveStringEnter)\n    {\n        if (key == key_menu_forward)\n            key = KEY_ENTER;\n        switch(key)",
    )


if __name__ == "__main__":
    source, output = map(Path, sys.argv[1:])
    prepare = {"m_menu.c": menu, "g_game.c": game, "p_saveg.c": serializer}
    output.write_text(prepare[source.name](source.read_text()))
