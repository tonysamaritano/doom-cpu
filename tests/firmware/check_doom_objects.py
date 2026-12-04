"""Verify the doom_tiny archive contains the configured RD32IM objects."""

import argparse
from collections import Counter
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory


def llvm_output(tool, arguments, *, cwd=None):
    result = subprocess.run([tool, *arguments], cwd=cwd, text=True, capture_output=True)
    if result.returncode or result.stderr:
        raise ValueError(result.stderr.strip() or f"{tool.name} exited with status {result.returncode}")
    return result.stdout


def check_elf_headers(tool, objects):
    report = json.loads(llvm_output(tool, ["--file-header", "--sections", "--elf-output-style=JSON", *objects]))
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
    report = json.loads(llvm_output(tool, ["--symbols", "--elf-output-style=JSON", combined]))
    symbols = [record["Symbol"] for record in report[0]["Symbols"]]
    defined = {s["Name"]["Name"] for s in symbols if s["Section"]["Value"] and s["Binding"]["Name"] == "Global"}
    exports = {"D_DoomMain", "R_RenderPlayerView", "W_AddFile", "pd_end_frame", "doom_start_e1m1",
               "doom_platform_bind", "doom_video_begin", "doom_video_row", "doom_video_end"}
    if exports - defined:
        raise ValueError(f"Engine archive lacks {sorted(exports - defined)}")
    # Only the bare-metal runtime and the linker-supplied RAM window may remain external.
    runtime = set("""
        __doom_shortptr_base __doom_shortptr_end __divdi3 __udivdi3
        abort abs free malloc memcmp memcpy memset printf puts realloc snprintf sscanf
        strcasecmp strcmp strdup strlen strncasecmp strncmp strncpy strstr tolower toupper vsnprintf
    """.split())
    missing = {s["Name"]["Name"] for s in symbols if not s["Section"]["Value"] and s["Name"]["Name"]}
    if missing - runtime:
        raise ValueError(f"Unresolved engine dependencies: {sorted(missing - runtime)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, required=True)
    parser.add_argument("--llvm-bin", type=Path, required=True)
    parser.add_argument("--members", nargs="+", required=True)
    args = parser.parse_args()

    try:
        expected = Counter(args.members)
        if any(count != 1 or Path(name).name != name or not name.endswith(".o")
               for name, count in expected.items()):
            raise ValueError("Doom build manifest must list unique object file names")
        required = {"pd_render.o", "r_bsp.o", "p_tick.o", "w_file_memory.o", "image_decoder.o", "tiny_huff.o"}
        missing_modules = required - expected.keys()
        if missing_modules:
            raise ValueError(f"Missing expected doom_tiny modules: {sorted(missing_modules)}")
        archive = args.archive.resolve()
        tools = args.llvm_bin.resolve()
        ar = tools / "llvm-ar"
        actual = Counter(llvm_output(ar, ["t", archive]).splitlines())
        if expected != actual:
            missing = ", ".join(sorted((expected - actual).elements())) or "none"
            unexpected = ", ".join(sorted((actual - expected).elements())) or "none"
            raise ValueError(f"doom_tiny archive member mismatch (missing: {missing}, unexpected: {unexpected})")
        with TemporaryDirectory(dir=archive.parent) as temporary:
            work = Path(temporary)
            llvm_output(ar, ["x", archive], cwd=work)
            objects = [work / name for name in sorted(expected)]
            readobj = tools / "llvm-readobj"
            check_elf_headers(readobj, objects)
            combined = work / "doom_tiny.rel"
            llvm_output(tools / "lld", ["-flavor", "gnu", "-r", "--whole-archive", archive, "-o", combined])
            check_engine_link(readobj, combined)
            disassembly = llvm_output(tools / "llvm-objdump",
                                      ["-d", "--mattr=+m", "--no-show-raw-insn", *objects])
        instructions = re.findall(r"^[ \t]*[0-9a-f]+:[ \t]+(?:mul|mulh|mulhsu|mulhu|div|divu|rem|remu)[ \t]",
                                  disassembly, re.M)
        if not instructions:
            raise ValueError("No RD32IM instruction found in a doom_tiny executable section")
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")

    print(f"Verified {len(expected)} RD32I relocatables and {len(instructions)} RD32IM instructions")


if __name__ == "__main__":
    main()
