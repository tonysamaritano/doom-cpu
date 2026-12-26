"""Exercise a cached NuttX configuration without installed Python packages."""

import os
from pathlib import Path
import subprocess
import sys


def check(cmake, script, downloads, work):
    tools = work / "bin"
    work.mkdir(parents=True, exist_ok=True)

    def prepare(cache, failure=None):
        result = subprocess.run(
            [
                cmake,
                f"-DCACHE_DIR={cache}",
                f"-DBIN_DIR={tools}",
                f"-DPYTHON={sys.executable}",
                "-DOFFLINE=ON",
                "-P",
                script,
            ],
            capture_output=True,
            text=True,
        )
        if failure:
            if result.returncode == 0 or failure not in result.stderr:
                sys.exit(f"Expected {failure}\n{result.stdout}{result.stderr}")
        elif result.returncode:
            sys.exit(result.stdout + result.stderr)

    prepare(work / "empty", "Missing offline input")
    bad = work / "wrong"
    bad.mkdir(exist_ok=True)
    for archive in downloads.glob("apache-nuttx-*.tar.gz"):
        (bad / archive.name).write_bytes(b"wrong input")
    prepare(bad, "Unexpected SHA512")
    prepare(downloads)

    # The wheel precedes PYTHONPATH. Also shadow a dependency outside the wheel
    # so this fails even when the right Kconfiglib runs without Python -I.
    for module in ("kconfiglib", "glob"):
        (work / f"{module}.py").write_text("raise RuntimeError('unexpected host import')\n")
    (work / "Kconfig").write_text('config PROBE\n    bool "Probe"\n    default n\n')
    config = work / ".config"
    config.write_text("")
    minimal = work / "defconfig"
    minimal.write_text("")
    env = dict(os.environ, PYTHONPATH=str(work), PYTHONNOUSERSITE="1", KCONFIG_CONFIG=str(config))
    subprocess.run([tools / "olddefconfig"], cwd=work, env=env, check=True)
    if config.read_text().strip() != "# CONFIG_PROBE is not set":
        sys.exit("Kconfig default was not expanded")
    subprocess.run([tools / "setconfig", "PROBE=y"], cwd=work, env=env, check=True)
    subprocess.run([tools / "savedefconfig"], cwd=work, env=env, check=True)
    if minimal.read_text().strip() != "CONFIG_PROBE=y":
        sys.exit("Kconfig tools did not preserve the selected option")


if __name__ == "__main__":
    check(*map(Path, sys.argv[1:]))
