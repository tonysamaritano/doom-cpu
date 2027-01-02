"""Check exact registration, independent release contents and RD32I Kconfig defaults."""

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
from unittest.mock import patch


port, work, tools, *archives = map(Path, sys.argv[1:])
sys.path.insert(0, str(port))
import configure
import stage


def check_host_flags():
    for variable in ("CFLAGS", "CPPFLAGS", "LDFLAGS", "CPATH", "C_INCLUDE_PATH"):
        with patch.dict(os.environ, {variable: "unexpected"}):
            try:
                configure.guest_environment(str(tools))
            except SystemExit as error:
                if variable in str(error):
                    continue
                raise
            sys.exit(f"Accepted host {variable} in the guest build")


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


def check_updates(root, original):
    # A small release pair lets us interrupt the real staging operation without
    # ever writing to the shared source tree or having to extract it twice.
    local = shutil.copytree(port, root / "port")
    kconfig = root / stage.REGISTRATION
    kconfig.parent.mkdir(parents=True)
    kconfig.write_bytes(original)
    fat = root / stage.FAT_DIRECTORY
    fat.parent.mkdir(parents=True)
    fat.write_bytes(stage.FAT_ORIGINAL)
    (root / "nuttx/libs/libc/machine").mkdir(parents=True)
    (root / "apps").mkdir()
    pair = []
    for name in ("nuttx", "apps"):
        pair.append(root / f"{name}.tar")
        with tarfile.open(pair[-1], "w") as release:
            release.add(root / name, arcname=name)

    def prepare():
        with patch.object(stage, "PORT", local):
            stage.stage(root, *pair)
        return Path((root / "source.txt").read_text())

    def reject(path):
        try:
            prepare()
        except ValueError as error:
            if str(path.relative_to(src)) in str(error):
                return
            raise
        sys.exit(f"Staging accepted drift at {path}")

    def build():
        return configure.build_directory(prepare(), ["boot"])

    src = prepare()
    output = build()
    arch = local / "arch/rd32i"
    boot = local / "boards/arty-a7-100t/configs/boot"
    for setting in (arch / "Kconfig", boot / "defconfig", *sorted(boot.glob("*.config"))):
        with setting.open("a") as stream:
            stream.write("\n# configuration edit\n")
        updated = build()
        if updated == output:
            sys.exit(f"Stale configuration after editing {setting}")
        output = updated
    with (arch / "src/rd32imd/idle.c").open("a") as stream:
        stream.write("\n// incremental edit\n")
    if build() != output:
        sys.exit("A C source edit lost the incremental build")
    registered = src / stage.REGISTRATION
    stamp = registered.stat()
    header = local / "arch/rd32i/temporary.h"
    copy = src / "nuttx/arch/rd32i/temporary.h"
    header.write_text("first")
    if prepare() != src or copy.read_text() != "first":
        sys.exit("Adding a port file did not reuse the release tree")
    if build() == output:
        sys.exit("An added header reused a stale configuration")

    # Stop after moving one path and installing another, before committing the manifest.
    replacement = header.with_name("replacement.h")
    header.rename(replacement)
    replace = Path.replace

    def stop(path, target):
        if path.name == "pending.json":
            raise InterruptedError
        return replace(path, target)

    with patch.object(Path, "replace", stop):
        try:
            prepare()
        except InterruptedError:
            pass
        else:
            sys.exit("Missed the interrupted update")
    if copy.exists() or copy.with_name(replacement.name).read_text() != "first":
        sys.exit("The interruption did not exercise both moves")
    registered.rename(root / "original")
    registered.write_text("edited OS")
    reject(registered)
    (root / "original").replace(registered)
    replacement.write_text("second")
    if prepare() != src or copy.with_name(replacement.name).read_text() != "second":
        sys.exit("Interrupted overlay did not converge to current inputs")
    now = registered.stat()
    if (now.st_ino, now.st_mtime_ns) != (stamp.st_ino, stamp.st_mtime_ns) or (
        src.parent / "pending.json"
    ).exists():
        sys.exit("Staging replaced the registered OS or left an incomplete update")
    copy.write_text("stray")
    reject(copy)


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
                        with tempfile.TemporaryDirectory(dir=work) as scratch:
                            check_updates(Path(scratch), data)
                        data = check_registration(data)
                    if entry.name == stage.FAT_DIRECTORY:
                        data = stage.fix_fat(data)
                        if (
                            hashlib.sha256(data).hexdigest()
                            != "75ebdf82d71845535ae216346201eb503418697151244fbec41f29894b5175af"
                        ):
                            sys.exit("Unexpected changes to FAT directory handling")
                    value = hashlib.sha256(data).hexdigest()
                else:
                    sys.exit(f"Unexpected archive entry {entry.name}")
                expected[entry.name] = value
    if expected != json.loads((src.parent / "upstream.json").read_text()):
        sys.exit("Staged release manifest does not match the archive pair")
    for root, dest in (
        ("arch/rd32i", "nuttx/arch/rd32i"),
        ("libc/rd32i", "nuttx/libs/libc/machine/rd32i"),
        ("apps", "apps/external"),
        ("boards", "boards"),
    ):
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
    for name in ("arch/dummy", "drivers/platform"):
        (out / name).mkdir(parents=True, exist_ok=True)
        (out / name / "Kconfig").write_text("")
    config = out / ".config"
    board = src / "boards/arty-a7-100t"
    (out / "boards/dummy").mkdir(parents=True, exist_ok=True)
    shutil.copyfile(board / "Kconfig", out / "boards/dummy/Kconfig")
    boot = board / "configs/boot"
    lines = (boot / "defconfig").read_text().splitlines(keepends=True)
    lines += (boot / "polled.config").read_text().splitlines(keepends=True)
    lines += (boot / "diagnostics.config").read_text().splitlines(keepends=True)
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
        "CONFIG_ARCH_LOWPUTC=y",
        "CONFIG_CONSOLE_SYSLOG=y",
        "CONFIG_ARCH_HAVE_INTERRUPTSTACK=y",
        "CONFIG_ARCH_INTERRUPTSTACK=8192",
        "CONFIG_ARCH_TOOLCHAIN_CLANG=y",
        "CONFIG_RD32_CONSOLE_TIMER=y",
        "CONFIG_ARCH_HAVE_UDELAY=y",
        "CONFIG_ARCH_HAVE_DYNAMIC_UDELAY=y",
        "CONFIG_BUILD_FLAT=y",
        "CONFIG_BOOT_RUNFROMSDRAM=y",
        "CONFIG_DEBUG_ALERT=y",
        "CONFIG_DEBUG_ASSERTIONS=y",
        "CONFIG_DEBUG_ASSERTIONS_EXPRESSION=y",
        "CONFIG_DEBUG_ASSERTIONS_FILENAME=y",
        "CONFIG_ASSERTIONS_FILENAME=y",
        "CONFIG_STACKCHECK_MARGIN=0",
        "CONFIG_LIBC_ATOMIC_IRQ=y",
        "CONFIG_LIBC_UNAME_DISABLE_TIMESTAMP=y",
        "CONFIG_LIBM_NONE=y",
    }
    if not required <= actual or "CONFIG_LIBC_ATOMIC_TOOLCHAIN=y" in actual:
        sys.exit(f"Incorrect RD32I Kconfig defaults. Missing {sorted(required - actual)}")


check_host_flags()
source = Path((work / "source.txt").read_text())
check_config(source)
check_release(source)
print("Verified RD32I defaults, exact registration and staged OS and Apps")
