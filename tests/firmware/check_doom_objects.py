"""Verify doom_tiny was compiled to RD32IM relocatable objects."""

import argparse
import json
from pathlib import Path
import re
import subprocess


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


def check_engine_link(tool, combined):
    report = json.loads(llvm_output(tool, ["--symbols", "--elf-output-style=JSON"], [combined]))
    symbols = [record["Symbol"] for record in report[0]["Symbols"]]
    defined = {s["Name"]["Name"] for s in symbols if s["Section"]["Value"] and s["Binding"]["Name"] == "Global"}
    exports = {"D_DoomMain", "R_RenderPlayerView", "W_AddFile", "pd_end_frame",
               "doom_platform_bind", "doom_video_begin", "doom_video_row", "doom_video_end"}
    if exports - defined:
        raise ValueError(f"Engine archive lacks {sorted(exports - defined)}")
    # Only the bare-metal runtime and the linker-supplied RAM window may remain external.
    runtime = set("""
        __doom_shortptr_base __doom_shortptr_end __divdi3 __udivdi3 __printf_modular __snprintf_modular
        abort abs free malloc memcmp memcpy memset printf puts realloc snprintf sscanf
        strcasecmp strcmp strdup strlen strncasecmp strncmp strncpy strstr tolower toupper vsnprintf
    """.split())
    missing = {s["Name"]["Name"] for s in symbols if not s["Section"]["Value"] and s["Name"]["Name"]}
    if missing - runtime:
        raise ValueError(f"Unresolved engine dependencies: {sorted(missing - runtime)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--combined", type=Path, required=True)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--objects-dir", type=Path, required=True)
    parser.add_argument("--llvm-bin", type=Path, required=True)
    args = parser.parse_args()

    try:
        expected = {Path(line).name for line in args.manifest.read_text().splitlines()}
        required = {"pd_render.o", "r_bsp.o", "p_tick.o", "w_file_memory.o", "image_decoder.o", "tiny_huff.o"}
        if not required <= expected:
            raise ValueError(f"Missing expected doom_tiny modules: {sorted(required - expected)}")
        actual = {path.name for path in args.objects_dir.iterdir() if path.suffix == ".o"}
        if expected != actual:
            missing = ", ".join(sorted(expected - actual)) or "none"
            unexpected = ", ".join(sorted(actual - expected)) or "none"
            raise ValueError(f"doom_tiny object set mismatch (missing: {missing}; unexpected: {unexpected})")
        objects = [args.objects_dir / name for name in sorted(expected)]
        check_engine_link(args.llvm_bin / "llvm-readobj", args.combined)
        check_elf_headers(args.llvm_bin / "llvm-readobj", objects)
        disassembly = llvm_output(args.llvm_bin / "llvm-objdump",
                                  ["-d", "--mattr=+m", "--no-show-raw-insn"], objects)
        instructions = re.findall(r"^[ \t]*[0-9a-f]+:[ \t]+(?:mul|mulh|mulhsu|mulhu|div|divu|rem|remu)[ \t]",
                                  disassembly, re.M)
        if not instructions:
            raise ValueError("No RD32IM instruction found in a doom_tiny executable section")
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")

    print(f"Verified {len(expected)} RD32I relocatables and {len(instructions)} RD32IM instructions")


if __name__ == "__main__":
    main()
