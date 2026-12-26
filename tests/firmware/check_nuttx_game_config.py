"""Check the effective game configuration after NuttX resolves its defaults."""

from pathlib import Path
import sys


def check(build):
    required = {
        "CONFIG_ALLOW_BSD_COMPONENTS=y",
        "CONFIG_FILE_STREAM=y",
        "CONFIG_LIBM=y",
        "CONFIG_LIBC_DISABLE_HEXSTR_TO_FLOAT=y",
        "CONFIG_LIBC_NEWLIB_OPTSPEED=y",
        "CONFIG_SYSTEMTICK_HOOK=y",
        "CONFIG_RD32_CONSOLE_SERIAL=y",
        "CONFIG_SYSTEM_NSH=y",
        "CONFIG_NSH_BUILTIN_APPS=y",
        "CONFIG_RD32_GAME=y",
        "# CONFIG_NSH_DISABLE_LS is not set",
        'CONFIG_INIT_ENTRYPOINT="nsh_main"',
    }
    missing = required.difference((build / ".config").read_text().splitlines())
    if missing:
        sys.exit(f"Missing game settings {sorted(missing)}")

    print("Verified NSH startup, serial, controls, FILE streams, small libm and fast strings")


if __name__ == "__main__":
    check(Path((Path(sys.argv[1]) / "build.txt").read_text()))
