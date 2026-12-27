"""Configure the staged release with the selected RD32I SoC and external board."""

import json
import os
from pathlib import Path
import subprocess
import sys


sys.path.insert(0, str(Path(__file__).resolve().parent))
from stage import digest, write_if_changed


def guest_environment(tools):
    # CMake caches some overrides on first configure. Clang consults others
    # on every invocation, including incremental builds under Ninja.
    overrides = (
        "CFLAGS",
        "CXXFLAGS",
        "CPPFLAGS",
        "ASMFLAGS",
        "LDFLAGS",
        "CPATH",
        "C_INCLUDE_PATH",
        "CPLUS_INCLUDE_PATH",
        "OBJC_INCLUDE_PATH",
        "LIBRARY_PATH",
        "COMPILER_PATH",
        "CCC_OVERRIDE_OPTIONS",
    )
    conflicts = [name for name in overrides if os.environ.get(name)]
    if conflicts:
        sys.exit(f"Unset {', '.join(conflicts)} before building the NuttX guest")
    return dict(os.environ, PATH=tools + os.pathsep + os.environ["PATH"])


def build_directory(src, settings):
    # NuttX reads the defconfig and links arch headers only on first configure.
    # Keep ordinary source edits incremental but invalidate on membership changes.
    generation = src.parent
    tree = json.loads((generation / "manifest.json").read_text())
    release = json.loads((generation / "upstream.json").read_text())
    port = {}
    for name in tree.keys() - release.keys():
        config = Path(name).name
        affects_config = config.startswith("Kconfig") or config in ("defconfig", "CMakeLists.txt")
        port[name] = tree[name] if affects_config or name.endswith((".cmake", ".config")) else None
    # Never inherit a CMake cache made by an older configuration policy.
    policy = Path(__file__).read_bytes()
    key = digest(policy + json.dumps([settings, port], sort_keys=True).encode())[:20]
    return generation / "build" / key


def release_header(os_dir, output, cc, version):
    # Without a header, upstream CMake describes the enclosing Git checkout.
    tools = os_dir / "tools"
    program = output / "mkversion"
    header = output / "include/nuttx/version.h"
    header.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run([*cc, tools / "mkversion.c", tools / "cfgdefine.c", "-o", program], check=True)
    data = subprocess.check_output([program, os_dir])
    if f'#define CONFIG_VERSION_STRING "{version}"'.encode() not in data.splitlines():
        sys.exit("The NuttX .version does not match the pinned release")
    write_if_changed(header, data)


def configure(
    work,
    result,
    fragments,
    cmake,
    cc,
    tools,
    llvm,
    march,
    version,
    board,
    generated,
    base,
    size,
    *host_flags,
):
    env = guest_environment(tools)
    src = Path((work / "source.txt").read_text())
    compiler = subprocess.check_output([Path(llvm) / "clang", "--version"], text=True)
    regions = (work / "generated/memory.ld").read_text()
    output = build_directory(
        src, [board, fragments, llvm, compiler, march, base, size, regions, generated]
    )
    # NuttX calls the RAM where code executes primary RAM. The writable
    # data and stack windows are separate linker regions on this SoC.
    config = output / "boards" / board
    config.mkdir(parents=True, exist_ok=True)
    profile = src / "boards" / board
    defaults = (profile / "defconfig").read_bytes()
    for fragment in filter(None, fragments.split(";")):
        defaults = defaults.rstrip() + b"\n" + (profile / fragment).read_bytes()
    memory = f"CONFIG_RAM_START={int(base, 0):#x}\nCONFIG_RAM_SIZE={int(size, 0)}\n"
    write_if_changed(config / "defconfig", defaults.rstrip() + b"\n" + memory.encode())
    release_header(src / "nuttx", output, [cc, *host_flags], version)
    subprocess.run(
        [
            cmake,
            "-G",
            "Ninja",
            "-S",
            src / "nuttx",
            "-B",
            output,
            f"-DBOARD_CONFIG={config}",
            f"-DRD32_LLVM={llvm}",
            f"-DRD32_MARCH={march}",
            f"-DRD32_GENERATED={generated}",
            "-DCMAKE_BUILD_TYPE=Release",
            "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON",
            "-DFETCHCONTENT_FULLY_DISCONNECTED=ON",
        ],
        env=env,
        check=True,
    )
    result.mkdir(parents=True, exist_ok=True)
    write_if_changed(result / "application.rsp", (output / "application.rsp").read_bytes())
    write_if_changed(result / "build.txt", str(output).encode())


if __name__ == "__main__":
    configure(Path(sys.argv[1]), Path(sys.argv[2]), *sys.argv[3:])
