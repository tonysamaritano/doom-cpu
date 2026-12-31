"""Send one local game over the dedicated Arty cable. Wait for verified storage."""

import argparse
import ftplib
from pathlib import Path


def send(path, port, *, console="10.0.0.1", host="10.0.0.2", progress=None):
    name = path.name.upper()
    if name == "DOOM_ULTIMATE.WAD":
        name = "DOOM.WAD"
    if name not in ("DOOM.WAD", "DOOM1.WAD", "DOOM2.WAD", "HERETIC.WAD"):
        raise ValueError("Use DOOM1.WAD, DOOM_ULTIMATE.WAD, DOOM.WAD, DOOM2.WAD or HERETIC.WAD")
    # The board may spend up to four minutes validating, saving and
    # rereading after the data socket closes. Only 226 confirms the save.
    with path.open("rb") as source, ftplib.FTP(timeout=300, source_address=(host, 0)) as client:
        client.connect(console, port)
        client.login()
        reply = client.storbinary("STOR " + name, source, blocksize=16384, callback=progress)
        if not reply.startswith("226 "):
            raise RuntimeError(f"Unconfirmed save. {reply}")
        return reply


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("wad", type=Path)
    parser.add_argument("--port", type=int, default=2121, choices=range(2121, 2129))
    args = parser.parse_args()
    print("Keep the card inserted until the console confirms readback.", flush=True)
    print(send(args.wad, args.port))


if __name__ == "__main__":
    main()
