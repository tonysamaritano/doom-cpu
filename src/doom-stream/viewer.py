"""Serve a local player and an optional paired phone from one native decoder."""

import argparse
import asyncio
from contextlib import AsyncExitStack
from http import HTTPStatus
from ipaddress import IPv4Address, IPv4Interface, IPv4Network
from pathlib import Path
import secrets

from websockets.exceptions import ConnectionClosed
from websockets.legacy.server import serve

from relay import CONTROL, Relay

HERE = Path(__file__).resolve().parent
CLIENT = HERE.parents[1] / "build/targets/doom-stream/doom-stream"
PORT = 5029
FRAME = 4 + 512 + 320 * 200
FILES = {
    "": ("viewer.html", "text/html; charset=utf-8"),
    "touch.css": ("touch.css", "text/css"),
    "touch.js": ("touch.js", "text/javascript"),
}


def lan_address(value):
    address = IPv4Interface(value)
    private = ("192.168.0.0/16", "172.16.0.0/12", "10.0.0.0/8")
    if (
        address.network.prefixlen > 30
        or address.ip in (address.network.network_address, address.network.broadcast_address)
        or address.network.overlaps(IPv4Network("10.0.0.0/30"))
        or not any(address.network.subnet_of(IPv4Network(net)) for net in private)
    ):
        raise argparse.ArgumentTypeError(
            "Use the Wi-Fi IPv4 address and prefix, e.g. 192.168.1.8/24"
        )
    return address


class Endpoint:
    def __init__(self, address, phone):
        self.address = address
        self.name = "phone" if phone else "desktop"
        self.host = f"{address.ip}:{PORT}"
        self.origin = f"http://{self.host}"
        self.path = f"/{secrets.token_urlsafe(16)}/" if phone else "/"

    async def resource(self, path, headers):
        if headers.get_all("Host") == [self.host] and path.startswith(self.path):
            name = path[len(self.path) :]
            if name == "video" and headers.get_all("Origin") == [self.origin]:
                return None
            if name in FILES:
                file, mime = FILES[name]
                return (
                    HTTPStatus.OK,
                    [
                        ("Content-Type", mime),
                        ("Cache-Control", "no-store"),
                        ("X-Frame-Options", "DENY"),
                        ("Referrer-Policy", "no-referrer"),
                    ],
                    (HERE / file).read_bytes(),
                )
        return HTTPStatus.NOT_FOUND, [], b""

    async def listen(self, stack, game):
        async def connect(ws):
            if IPv4Address(ws.remote_address[0]) not in self.address.network:
                await ws.close(1008, "Local network only")
                return
            await game.connect(ws, self.name)

        await stack.enter_async_context(
            serve(
                connect,
                str(self.address.ip),
                PORT,
                process_request=self.resource,
                origins=[self.origin],
                compression=None,
                max_size=CONTROL.size,
                max_queue=4,
                close_timeout=1,
                ping_interval=4,
                ping_timeout=4,
            )
        )
        print(f"Open {self.name} {self.origin}{self.path}", flush=True)


class Game:
    def __init__(self, replay):
        self.replay = replay
        self.lock = asyncio.Lock()
        self.relay = None

    async def start(self):
        args = ("--replay", self.replay) if self.replay else ("doom://10.0.0.1",)
        self.proc = await asyncio.create_subprocess_exec(
            CLIENT, "--pipe", *args, stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE
        )
        self.relay = Relay(self.proc.stdin)
        self.source = asyncio.create_task(self.decode())

    async def decode(self):
        loop = asyncio.get_running_loop()
        deadline = loop.time()
        while True:
            frame = await self.proc.stdout.readexactly(FRAME)
            if self.replay:
                await asyncio.sleep(max(0, deadline - loop.time()))
                deadline = max(deadline + 1 / 35, loop.time())
            for viewer in self.relay.viewers.values():
                viewer.offer(frame)

    async def pictures(self, ws, viewer):
        previous = None
        while True:
            frame = await viewer.frames.get()
            role = "live" if self.relay.player is viewer else "watch"
            if self.replay:
                role = "replay"
            if role != previous:
                await ws.send(role)
                previous = role
            await ws.send(frame)

    async def controls(self, ws, viewer):
        async for state in ws:
            if self.replay or not isinstance(state, bytes) or len(state) != CONTROL.size:
                await ws.close(1003, "Expected a live control state")
                return
            try:
                self.relay.control(viewer, state)
            except ValueError:
                await ws.close(1003, "Unknown control")
                return
            await self.proc.stdin.drain()

    async def connect(self, ws, name):
        async with self.lock:
            if self.relay is None:
                await self.start()
            if name in self.relay.viewers:
                await ws.close(1013, "Viewer already open")
                return
            viewer = self.relay.join(name)

        tasks = [asyncio.create_task(job(ws, viewer)) for job in (self.pictures, self.controls)]
        try:
            done, _ = await asyncio.wait([*tasks, self.source], return_when=asyncio.FIRST_COMPLETED)
            for task in done:
                task.result()
        except (
            ConnectionClosed,
            asyncio.IncompleteReadError,
            BrokenPipeError,
            ConnectionResetError,
        ):
            pass
        finally:
            for task in tasks:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)
            async with self.lock:
                self.relay.leave(name)
                if not self.relay.viewers:
                    self.source.cancel()
                    await asyncio.gather(self.source, return_exceptions=True)
                    if self.proc.returncode is None:
                        self.proc.terminate()
                    await self.proc.communicate()
                    self.relay = None


async def main(replay, lan):
    game = Game(replay)
    async with AsyncExitStack() as stack:
        await Endpoint(IPv4Interface("127.0.0.1/32"), False).listen(stack, game)
        if lan:
            await Endpoint(lan, True).listen(stack, game)
        await asyncio.Future()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--replay", type=Path, help="Play recorded MII traffic offline")
    parser.add_argument(
        "--lan",
        type=lan_address,
        metavar="IP/PREFIX",
        help="Pair a phone on this trusted Wi-Fi subnet over plain HTTP",
    )
    args = parser.parse_args()
    if not CLIENT.is_file():
        parser.error("Build the doom-stream target first")
    if args.replay and not args.replay.is_file():
        parser.error("Missing recording")
    try:
        asyncio.run(main(args.replay, args.lan))
    except KeyboardInterrupt:
        pass
