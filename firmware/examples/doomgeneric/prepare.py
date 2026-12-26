"""Apply the DoomGeneric benchmark port outside the pinned source tree."""

from pathlib import Path
import sys

from benchmark_sources import prepare_benchmark_source, replace_once, replace_range


def prepare_console_system(text):
    # Keep the engine's exit callbacks, including ENDOOM. If they return,
    # terminate the task. Errors have already been printed to stderr.
    text = replace_range(
        text,
        "#if ORIGCODE\n    SDL_Quit();\n\n    exit(0);",
        "//\n// I_Error\n",
        "    exit(EXIT_SUCCESS);\n}\n\n",
    )
    text = replace_once(text, "    char msgbuf[512];\n", "")
    text = replace_once(text, "    boolean exit_gui_popup;\n", "")
    text = replace_range(text, "    // Write a copy of the message", "    // Shutdown.", "")
    return replace_range(
        text,
        '    exit_gui_popup = !M_ParmExists("-nogui");',
        "//\n// Read Access Violation emulation.",
        "    exit(-1);\n}\n\n",
    )


def main():
    source, output = map(Path, sys.argv[1:])
    text = source.read_text()
    if source.name == "i_system.c":
        text = prepare_console_system(text)
    elif source.name == "m_misc.c":
        anchor = "boolean M_FileExists(char *filename)\n{\n"
        if text.count(anchor) != 1:
            raise ValueError(f"Cannot locate file existence hook in {source}")
        text = text.replace(
            anchor,
            "extern int doomgeneric_wad_available(const char *name);\n\n"
            + anchor
            + "    if (doomgeneric_wad_available(filename))\n"
            + "        return true;\n\n",
        )
    text = prepare_benchmark_source(source.name, text)
    temporary = output.with_suffix(".tmp")
    temporary.write_text(text)
    temporary.replace(output)


if __name__ == "__main__":
    main()
