"""Serve a single local browser using the same decoder as the SDL client."""

import argparse
import asyncio
from http import HTTPStatus
from pathlib import Path

from websockets.exceptions import ConnectionClosed
from websockets.legacy.server import serve

HERE = Path(__file__).resolve().parent
CLIENT = HERE.parents[1] / "build/targets/doom-stream/doom-stream"
HOST = "127.0.0.1"
PORT = 5029
ORIGIN = f"http://{HOST}:{PORT}"
FRAME = 4 + 512 + 320 * 200


async def resource(path, headers):
    # Don't let another site or interface connect to the game.
    if headers.get_all("Host") == [f"{HOST}:{PORT}"]:
        if path == "/video" and headers.get_all("Origin") == [ORIGIN]:
            return None
        if path == "/":
            return (
                HTTPStatus.OK,
                [
                    ("Content-Type", "text/html; charset=utf-8"),
                    ("Cache-Control", "no-store"),
                    ("X-Frame-Options", "DENY"),
                    ("Referrer-Policy", "no-referrer"),
                ],
                (HERE / "viewer.html").read_bytes(),
            )
    return HTTPStatus.NOT_FOUND, [], b""


async def controls(ws, writer):
    async for state in ws:
        if not isinstance(state, bytes) or len(state) != 12:
            await ws.close(1003, "Expected a control state")
            return
        writer.write(state)
        await writer.drain()


async def pictures(ws, reader, replay):
    loop = asyncio.get_running_loop()
    deadline = None
    while True:
        frame = await reader.readexactly(FRAME)
        if deadline is None:
            # Announce the source only once the decoder has a real picture.
            await ws.send("replay" if replay else "live")
            deadline = loop.time()
        if replay:
            await asyncio.sleep(max(0, deadline - loop.time()))
            deadline = max(deadline + 1 / 35, loop.time())
        await ws.send(frame)


async def session(ws, replay):
    args = ("--replay", replay) if replay else ("doom://10.0.0.1",)
    proc = await asyncio.create_subprocess_exec(
        CLIENT, "--pipe", *args, stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE
    )
    tasks = []
    try:
        tasks.append(asyncio.create_task(pictures(ws, proc.stdout, replay)))
        tasks.append(asyncio.create_task(controls(ws, proc.stdin)))
        done, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
        for task in done:
            task.result()
    except (ConnectionClosed, asyncio.IncompleteReadError, BrokenPipeError, ConnectionResetError):
        pass
    finally:
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
        if proc.returncode is None:
            proc.terminate()
        await proc.communicate()


async def main(replay):
    slot = asyncio.Lock()

    async def viewer(ws):
        if slot.locked():
            await ws.close(1013, "Viewer already open")
            return
        async with slot:
            await session(ws, replay)

    async with serve(
        viewer,
        HOST,
        PORT,
        process_request=resource,
        origins=[ORIGIN],
        compression=None,
        max_size=12,
        max_queue=4,
        close_timeout=1,
    ):
        print(f"Open {ORIGIN}/", flush=True)
        await asyncio.Future()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--replay", type=Path, help="Play recorded MII traffic offline")
    args = parser.parse_args()
    if not CLIENT.is_file():
        parser.error("Build the doom-stream target first")
    if args.replay and not args.replay.is_file():
        parser.error("Missing recording")
    try:
        asyncio.run(main(args.replay))
    except KeyboardInterrupt:
        pass
