"""Check exact registration, independent release contents and RD32I Kconfig defaults."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tarfile


port, work, tools, *archives = map(Path, sys.argv[1:])
sys.path.insert(0, str(port))
import stage


def check_registration(original):
    patch = (port / "patches/0001-rd32i.patch").read_bytes()
    for source, delta in (
        (b"\n" + original, patch),
        (original.replace(b"config ARCH_RENESAS\n", b"config OTHER\n"), patch),
        (original, patch.replace(b"arch/Kconfig", b"boards/Kconfig")),
        (original, patch.replace(b"+config ARCH_RD32I", b"-config ARCH_RD32I")),
        (original, patch.replace(b"+77,5", b"+78,5")),
    ):
        try:
            stage.register(source, delta)
        except ValueError:
            continue
        sys.exit("Registration accepted a shifted or malformed hunk")
    return stage.register(original, patch)


def check_release(src):
    # Read both archives independently of extraction and the warm-cache manifest.
    expected = {}
    for path in archives:
        with tarfile.open(path) as archive:
            for entry in archive:
                if entry.isdir():
                    value = "directory"
                elif entry.issym():
                    value = "link " + entry.linkname
                elif entry.isfile():
                    data = archive.extractfile(entry).read()
                    if entry.name == stage.REGISTRATION:
                        data = check_registration(data)
                    value = hashlib.sha256(data).hexdigest()
                else:
                    sys.exit(f"Unexpected archive entry {entry.name}")
                expected[entry.name] = value
    if expected != json.loads((src.parent / "upstream.json").read_text()):
        sys.exit("Staged release manifest does not match the archive pair")
    for root, dest in (("arch/rd32i", "nuttx/arch/rd32i"), ("boards", "boards")):
        expected[dest] = "directory"
        for name, value in stage.inventory(port / root).items():
            expected[f"{dest}/{name}"] = value
    stage.verify(src, expected)
    if expected != json.loads((src.parent / "manifest.json").read_text()):
        sys.exit("Staged port manifest does not match the release and overlay")


def check_config(src):
    # Exercise the OS Kconfig in isolation. The full CMake build generates
    # the Apps menu and supplies these platform entry points itself.
    out = work / "registration"
    for name in ("arch/dummy", "boards/dummy", "drivers/platform"):
        (out / name).mkdir(parents=True, exist_ok=True)
        (out / name / "Kconfig").write_text("")
    config = out / ".config"
    board = src / "boards/arty-a7-100t"
    lines = (board / "configs/boot/defconfig").read_text().splitlines(keepends=True)
    # Do not let the explicit names used by the CMake bootstrap hide bad defaults.
    config.write_text(
        "".join(
            line for line in lines if not line.startswith(("CONFIG_ARCH=", "CONFIG_ARCH_CHIP="))
        )
    )
    env = dict(
        os.environ,
        KCONFIG_CONFIG=str(config),
        BINDIR=str(out),
        APPSDIR=str(src / "apps"),
        APPSBINDIR="dummy",
        EXTERNALDIR="dummy",
        DRIVERS_PLATFORM_DIR="dummy",
    )
    subprocess.run([tools / "olddefconfig"], cwd=src / "nuttx", env=env, check=True)
    actual = set(config.read_text().splitlines())
    required = {
        'CONFIG_ARCH="rd32i"',
        'CONFIG_ARCH_CHIP="rd32imd"',
        'CONFIG_ARCH_BOARD_CUSTOM_DIR="../boards/arty-a7-100t"',
        "CONFIG_ARCH_BOARD_CUSTOM=y",
        "CONFIG_ARCH_RD32I=y",
        "CONFIG_ARCH_TOOLCHAIN_CLANG=y",
        "CONFIG_BUILD_FLAT=y",
        "CONFIG_LIBC_ATOMIC_IRQ=y",
    }
    if not required <= actual or "CONFIG_LIBC_ATOMIC_TOOLCHAIN=y" in actual:
        sys.exit(f"Incorrect RD32I Kconfig defaults. Missing {sorted(required - actual)}")


source = Path((work / "source.txt").read_text())
check_config(source)
check_release(source)
print("Verified RD32I defaults, exact registration and staged OS and Apps")
