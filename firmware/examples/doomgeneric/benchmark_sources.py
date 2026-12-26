"""Prepare DoomGeneric's indexed DEMO1 presentation and startup."""


def replace_once(text, before, after):
    if text.count(before) != 1:
        raise ValueError(f"DoomGeneric source anchor changed: {before!r}")
    return text.replace(before, after)


def replace_range(text, first, following, replacement):
    start = text.index(first)
    end = text.index(following, start + len(first))
    return text[:start] + replacement + text[end:]


def prepare_benchmark_source(name, text):
    if name == "d_main.c":
        # Retain the level transition's status-bar redraw and skip the melt.
        text = replace_range(
            text,
            "    // save the current screen if about to wipe",
            "    if (gamestate == GS_LEVEL && gametic)",
            "    wipe = gamestate != wipegamestate;\n\n",
        )
        text = replace_range(
            text,
            "    // normal update",
            "\n}\n\n//\n// Add configuration",
            "    I_FinishUpdate();",
        )
        text = replace_once(
            text,
            "    int\t\t\t\tnowtime;\n    int\t\t\t\ttics;\n    int\t\t\t\twipestart;\n",
            "",
        )
        text = replace_once(text, "    boolean\t\t\tdone;\n", "")
        text = replace_once(text, "        M_SetConfigDir(NULL);", '        M_SetConfigDir("");')
        # The usual priming call consumes a demo tic before graphics is ready.
        text = replace_once(
            text,
            "    main_loop_started = true;\n\n    TryRunTics();\n",
            "    main_loop_started = true;\n",
        )
    elif name == "doomgeneric.c":
        text = replace_once(
            text,
            "\tDG_ScreenBuffer = malloc(DOOMGENERIC_RESX * DOOMGENERIC_RESY * 4);\n\n",
            "",
        )
    elif name == "i_video.c":
        text = replace_once(
            text,
            "byte *I_VideoBuffer = NULL;",
            "extern uint8_t doom_framebuffer[SCREENWIDTH * SCREENHEIGHT];\n"
            "byte *I_VideoBuffer = doom_framebuffer;",
        )
        text = replace_range(
            text,
            "void I_InitGraphics (void)",
            "void I_StartFrame (void)",
            "void I_InitGraphics (void)\n"
            "{\n"
            "    extern void I_InitInput(void);\n"
            "    screenvisible = true;\n"
            "    I_InitInput();\n"
            "}\n\n"
            "void I_ShutdownGraphics (void)\n"
            "{\n}\n\n",
        )
        text = replace_range(
            text,
            "void I_FinishUpdate (void)",
            "\n//\n// I_ReadScreen",
            "void I_FinishUpdate (void)\n{\n    DG_DrawFrame();\n}\n",
        )
        text = replace_range(
            text,
            "void I_SetPalette (byte* palette)",
            "// Given an RGB value, find the closest matching palette index.",
            "#ifdef DOOMGENERIC_BENCH_NATIVE\n"
            "byte native_palette[256 * 3];\n"
            "void I_SetPalette(byte *palette)\n{\n"
            "    for (unsigned i = 0; i < sizeof(native_palette); ++i)\n"
            "        native_palette[i] = palette[i];\n}\n"
            "#elif !defined(ARTY_LCD)\n"
            "void I_SetPalette (byte* palette)\n{\n    (void)palette;\n}\n"
            "#endif\n\n",
        )
    return text
