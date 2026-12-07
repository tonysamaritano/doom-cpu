"""Apply the DoomGeneric benchmark port outside the pinned source tree."""

from pathlib import Path
import sys

from benchmark_sources import prepare_benchmark_source


def main():
    source, output = map(Path, sys.argv[1:])
    text = source.read_text()
    if source.name == "m_misc.c":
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
