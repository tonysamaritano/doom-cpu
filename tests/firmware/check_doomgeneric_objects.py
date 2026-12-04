"""Verify DoomGeneric was compiled to RD32IM relocatable objects."""

import argparse
import json
from pathlib import Path
import re
import subprocess


def expected_objects(source_dir):
    makefile = (source_dir / "Makefile").read_text(encoding="utf-8")
    manifest = re.search(r"^SRC_DOOM[ \t]*=[ \t]*(.+)$", makefile.replace("\\\n", " "), re.M)
    if manifest is None:
        raise ValueError("DoomGeneric's Makefile is missing its SRC_DOOM list")
    names = manifest[1].split()
    if len(names) != len(set(names)) or "doomgeneric_xlib.o" not in names:
        raise ValueError("DoomGeneric's SRC_DOOM list has unexpected contents")
    return set(names) - {"doomgeneric_xlib.o"}


def llvm_output(tool, options, objects):
    result = subprocess.run([tool, *options, *objects], text=True, capture_output=True)
    if result.returncode or result.stderr:
        raise ValueError(result.stderr.strip() or f"{tool.name} exited with status {result.returncode}")
    return result.stdout


def check_elf_headers(tool, objects):
    report = json.loads(llvm_output(tool, ["--file-header", "--sections", "--elf-output-style=JSON"], objects))
    if len(report) != len(objects):
        raise ValueError(f"Expected ELF records for {len(objects)} objects, got {len(report)}")

    for path, record in zip(objects, report):
        header = record.get("ElfHeader", {})
        ident = header.get("Ident", {})
        if (ident.get("Class", {}).get("Name") != "32-bit"
                or ident.get("DataEncoding", {}).get("Name") != "LittleEndian"
                or ident.get("FileVersion") != 1 or header.get("Version") != 1
                or header.get("Type") != "Relocatable (0x1)"
                or header.get("Machine", {}).get("Name") != "EM_RD32I"
                or header.get("HeaderSize") != 52):
            raise ValueError(f"{path.name}: expected an ELF32 little-endian RD32I relocatable")
        sections = record["Sections"]
        table_offset = header["SectionHeaderOffset"]
        entry_size = header["SectionHeaderEntrySize"]
        file_size = path.stat().st_size
        if (not sections or entry_size != 40 or table_offset < header["HeaderSize"]
                or table_offset + len(sections) * entry_size > file_size):
            raise ValueError(f"{path.name}: invalid ELF section table")
        for entry in sections:
            section = entry["Section"]
            kind = section["Type"]["Name"]
            if kind != "SHT_NOBITS" and section["Offset"] + section["Size"] > file_size:
                raise ValueError(f"{path.name}: truncated ELF section")
            if kind == "SHT_PROGBITS" and section["Flags"]["Value"] & 4 and section["Size"] % 4:
                raise ValueError(f"{path.name}: executable section has a partial instruction")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-dir", type=Path, required=True)
    parser.add_argument("--objects-dir", type=Path, required=True)
    parser.add_argument("--llvm-bin", type=Path, required=True)
    args = parser.parse_args()

    try:
        expected = expected_objects(args.source_dir)
        actual = {path.name for path in args.objects_dir.iterdir() if path.suffix == ".o"}
        if expected != actual:
            missing = ", ".join(sorted(expected - actual)) or "none"
            unexpected = ", ".join(sorted(actual - expected)) or "none"
            raise ValueError(f"DoomGeneric object set mismatch (missing: {missing}; unexpected: {unexpected})")
        objects = [args.objects_dir / name for name in sorted(expected)]
        check_elf_headers(args.llvm_bin / "llvm-readobj", objects)
        disassembly = llvm_output(args.llvm_bin / "llvm-objdump",
                                  ["-d", "--mattr=+m", "--no-show-raw-insn"], objects)
        instructions = re.findall(r"^[ \t]*[0-9a-f]+:[ \t]+(?:mul|mulh|mulhsu|mulhu|div|divu|rem|remu)[ \t]",
                                  disassembly, re.M)
        if not instructions:
            raise ValueError("No RD32IM instruction found in a DoomGeneric executable section")
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")

    print(f"Verified {len(expected)} RD32I relocatables and {len(instructions)} RD32IM instructions")


if __name__ == "__main__":
    main()
