"""Use standard passive FTP clients on a private loopback pair."""

import ftplib
import io
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path


sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools/arty"))
from send_wad import send


def reject(ftp, command, code):
    try:
        ftp.sendcmd(command)
    except ftplib.error_perm as error:
        if str(error) == code or str(error).startswith(code + " "):
            return
        raise
    raise RuntimeError(f"Accepted {command}")


def upload(ftp, blob, mode):
    reject(ftp, "PWD", "530")
    # Split USER at an arbitrary byte boundary. The console must never ask
    # the dedicated host for a password.
    ftp.sock.sendall(b"US")
    ftp.sock.sendall(b"ER anonymous\r\n")
    if not ftp.getresp().startswith("230"):
        raise RuntimeError("Expected anonymous login")
    if mode == "quit":
        for command in ("LIST", "RETR DOOM1.WAD", "DELE DOOM1.WAD", "REST 512"):
            reject(ftp, command, "502")
        ftp.sendcmd("EPSV")
        reject(ftp, "TYPE A", "504")
        reject(ftp, "STOR DOOM1.WAD", "503")
        ftp.voidcmd("TYPE I")
        reject(ftp, "STOR folder/DOOM1.WAD", "502")
        reject(ftp, "STOR DOOM.WAD", "550 Card full")
        reject(ftp, "STOR DOOM2.WAD", "550 No free slot")
        ftp.quit()
        return
    try:
        if mode in ("reset", "stall", "cancel"):
            ftp.voidcmd("TYPE I")
            if mode == "cancel":
                ftp.sock.settimeout(3)
            with ftp.transfercmd("STOR DOOM1.WAD") as data:
                data.sendall(blob[:256] if mode == "cancel" else blob[: len(blob) // 2])
                if mode != "reset":
                    ftp.voidresp()
                else:
                    data.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
            ftp.voidresp()
            raise RuntimeError("Accepted interruption")
        if mode == "half":
            blob = blob[: len(blob) // 2]
        if mode == "short":
            blob = blob[:-1]
        if mode == "long":
            blob += b"!"
        if mode == "wrong":
            blob = blob[:-1] + bytes([blob[-1] ^ 1])
        reply = ftp.storbinary("stor doom1.wad", io.BytesIO(blob))
    except ftplib.error_perm as error:
        if not str(error).startswith("550") or mode in ("complete", "duplicate"):
            raise
        if mode == "busy" and "Card busy" not in str(error):
            raise
        if mode == "timeout" and "timed out" not in str(error):
            raise
    else:
        expected = "226 Already verified" if mode == "duplicate" else "226 Verified on card"
        if reply != expected or mode not in ("complete", "duplicate"):
            raise RuntimeError(f"Unexpected success {mode}")
        ftp.quit()


def check(program, path, mode):
    with subprocess.Popen([program, path, mode], stdout=subprocess.PIPE) as process:
        try:
            port = int(process.stdout.readline())
            if mode == "deadline":
                start = time.monotonic()
                if process.wait(timeout=5) != 1 or time.monotonic() - start < 0.8:
                    raise RuntimeError("Incorrect overall deadline")
            elif mode == "peer":
                with socket.create_connection(("127.0.0.1", port), 4) as client:
                    if client.recv(1):
                        raise RuntimeError("Unexpected greeting on wrong peer")
            elif mode == "line":
                with ftplib.FTP(timeout=4) as ftp:
                    ftp.connect("127.0.0.1", port)
                    try:
                        ftp.sendcmd("NOOP " + "x" * 195)
                    except (EOFError, ConnectionResetError):
                        pass
                    else:
                        raise RuntimeError("Expected line length error")
            elif mode == "heretic":
                with tempfile.TemporaryDirectory() as tmp:
                    # Only exercise the sender name and transport here.
                    # The firmware fixture checks the actual edition length.
                    sample = Path(tmp) / "heretic.wad"
                    shutil.copyfile(path, sample)
                    reply = send(sample, port, console="127.0.0.1", host="127.0.0.1")
                    if reply != "226 Verified on card":
                        raise RuntimeError("Missing Heretic upload confirmation")
            elif mode == "delayed":
                start = time.monotonic()
                reply = send(path, port, console="127.0.0.1", host="127.0.0.1")
                if reply != "226 Verified on card" or time.monotonic() - start <= 60:
                    raise RuntimeError("Did not wait for verified storage")
            elif mode == "curl":
                subprocess.run(
                    [
                        "curl",
                        "-q",
                        "--noproxy",
                        "*",
                        "--silent",
                        "--show-error",
                        "--max-time",
                        "20",
                        "--upload-file",
                        path,
                        f"ftp://127.0.0.1:{port}/DOOM1.WAD",
                    ],
                    check=True,
                )
            elif mode == "repeat":
                for step in ("quit", "complete", "complete"):
                    with ftplib.FTP(timeout=16) as ftp:
                        ftp.connect("127.0.0.1", port)
                        upload(ftp, path.read_bytes(), step)
                    if step == "quit":
                        port = int(process.stdout.readline())
                    elif process.stdout.readline().strip() != b"verified":
                        raise RuntimeError("Transfer did not complete")
                    else:
                        line = process.stdout.readline()
                        if line:
                            port = int(line)
                if process.wait(timeout=5):
                    raise RuntimeError("Could not reuse receiver")
                print(mode, "OK", flush=True)
                return
            else:
                with ftplib.FTP(timeout=16) as ftp:
                    ftp.connect("127.0.0.1", port)
                    upload(ftp, path.read_bytes(), mode)
            output = process.communicate(timeout=5)[0]
            accepted = mode in ("complete", "curl", "duplicate", "delayed", "heretic")
            if process.returncode != (0 if accepted else 1) or (b"verified" in output) != accepted:
                raise RuntimeError(f"Bad result for {mode}")
            print(mode, "OK", flush=True)
        finally:
            if process.poll() is None:
                process.terminate()


if __name__ == "__main__":
    for mode in (
        "quit",
        "line",
        "complete",
        "heretic",
        "duplicate",
        "repeat",
        "cancel",
        "busy",
        "timeout",
        "half",
        "short",
        "long",
        "wrong",
        "reset",
        "stall",
        "delayed",
    ):
        check(sys.argv[1], Path(sys.argv[2]), mode)
    for case in ("deadline", "peer"):
        check(sys.argv[3], Path(sys.argv[2]), case)
    if shutil.which("curl"):
        check(sys.argv[1], Path(sys.argv[2]), "curl")
