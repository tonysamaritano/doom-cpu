"""Exercise the production standalone game through simulated MII and panel pins."""

from contextlib import contextmanager
from pathlib import Path
import csv
import re
import struct
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import Peer, checksum, wire, CLIENT, SERVER, require
import stream_wire
from check_console_panel import COLORS, panel_digest

# RGB565 digests of native E1M1 frame.idx scaled by picture() with PLAYPAL 0.
OPENING = {"pico": 3346808181, "tft": 2995004944}


def startup_pixel(x, y):
    if not 27 <= x < 453:
        return 0
    x -= 27
    if x < 16 and y < 16:
        return 0xFFFF if 4 <= x < 12 and 4 <= y < 12 else 0
    return COLORS[sum(x >= edge for edge in (53, 107, 160, 213, 266, 319, 373))]


def startup(mirror):
    if mirror == "tft":
        return panel_digest(startup_pixel(x, y) for y in range(320) for x in range(480))
    return panel_digest([0] * (240 * 240))


def picture(mirror, pixels, colors):
    # Reconstruct the scan window from the actual Ethernet payload.
    if mirror == "tft":
        return panel_digest(
            colors[pixels[y * 200 // 320 * 320 + x * 320 // 426]]
            for y in range(320)
            for x in range(426)
        )
    return panel_digest(
        colors[pixels[(y - 30) * 200 // 180 * 320 + x * 320 // 240]] if 30 <= y < 210 else 0
        for y in range(240)
        for x in range(240)
    )


class Viewer(Peer):
    def __init__(self, proc, mirror):
        super().__init__(proc, 5026)
        self.frames = []
        self.mirror = mirror
        self.panels = [startup(mirror)]
        self.session = 0x12345678
        self.fin = False
        self.echo = False
        self.part = 0
        self.pixels = bytearray()

    def raw_packet(self, packet=b""):
        self.proc.stdin.write(wire(packet) + b"\n")
        self.proc.stdin.flush()
        line = self.proc.stdout.readline()
        require(line.startswith(b"MII "), f"Expected MII response, got {line[:80]!r}")
        return bytes.fromhex(line[4:].decode())

    def step(self, packet=b""):
        raw = self.raw_packet(packet)
        if not raw:
            return False
        if raw[20:22] == b"\x08\x00" and raw[31] == 17:
            frame, part, body = stream_wire.packet(raw, self.session)
            require((frame, part) == (len(self.frames), self.part), "Video loss")
            if part == 50:
                self.frames.append(bytes(self.pixels))
                colors = struct.unpack("!256H", body)
                self.panels.append(picture(self.mirror, self.pixels, colors))
                print("Video", frame, len(self.pixels), flush=True)
                self.pixels.clear()
                self.part = 0
            else:
                self.pixels.extend(body)
                self.part += 1
            return True
        require(wire(raw[8:-4]) == raw.hex().encode(), "Bad FCS")
        if raw[31] == 6:
            flags, data = self.check_segment(self.ip_payload(raw[20:-4], 6))
            require(not data, "Unexpected data during disconnect")
            self.fin = bool(flags & 1)
            return
        # An ICMP response must get a packet slot during a video burst.
        echo = self.ip_payload(raw[20:-4], 1)
        require(
            checksum(echo) == 0 and echo[:2] == bytes(2) and echo[4:] == self.probe[4:],
            "Bad interleaved ICMP response",
        )
        self.echo = True

    def input(self, number, held, toggles, yaw=0):
        body = struct.pack("!4sIIIII", b"INP1", self.session, number, held, toggles, yaw)
        length = len(body) + 8
        udp = struct.pack("!4H", 55001, 5028, length, 0) + body
        check = checksum(CLIENT + SERVER + struct.pack("!BBH", 0, 17, length) + udp)
        return self.ip(17, udp[:6] + struct.pack("!H", check or 65535) + body)

    def connect(self, split=False):
        self.segment(self.tcp(2, b""), syn=True)
        print("TCP ready", flush=True)
        token = struct.pack("!I", self.session)
        hello = b"DCS1" + token
        if split:
            _, response = self.segment(self.tcp(24, hello[:3]))
            require(not response, "Accepted a partial handshake")
            hello = hello[3:]
        _, response = self.segment(self.tcp(24, hello))
        for _ in range(8):
            if len(response) >= 8:
                break
            _, data = self.segment(b"")
            response += data
        require(response == b"IDX1" + token, f"Bad stream reply {response!r}")
        print("Handshake passed", flush=True)
        self.step(self.tcp(16, b""))

    def reconnect(self, *, silent=False):
        if not silent:
            self.step(self.tcp(17, b""))
        for _ in range(600):
            if self.fin:
                break
            self.step()
        require(self.fin, "Missing server FIN after input stopped")
        self.step(self.tcp(17 if silent else 16, b""))
        require(not self.part, "Disconnect tore a frame")
        for _ in range(4):
            require(not self.step(), "Video after disconnect")
        last = len(self.frames)
        self.session += 1
        self.port += 1
        self.ack = 0
        self.connect(split=True)
        self.step(self.input(0, 0, 0))
        for _ in range(80):
            if len(self.frames) > last:
                break
            self.step()
        require(len(self.frames) == last + 1, "No video under new session ID")
        print("Disconnect, partial hello and reconnect verified", flush=True)

    def run(self, tap):
        self.ping()
        self.connect()
        self.probe = b"\x08" + bytes(7) + bytes(range(48))
        self.probe = self.probe[:2] + struct.pack("!H", checksum(self.probe)) + self.probe[4:]
        for i in range(500):
            if len(self.frames) >= 6:
                break
            if i in (0, 53, 106, 159, 212, 265, 318):
                self.step(self.input(i, 0, 128 if tap and i >= 53 else 0))
            elif i == 138:
                self.step(self.ip(1, self.probe))
            else:
                self.step()
        require(
            len(self.frames) == 6 and all(len(frame) == 64000 for frame in self.frames),
            "Missing video",
        )
        require(self.echo, "Missing interleaved ICMP reply")


@contextmanager
def network(
    game,
    simulator,
    rom,
    trace,
    pcs,
    mirror,
    link="--mii",
    dialog=None,
    pins=None,
    *,
    options=(),
    cycles=None,
):
    entry, *_ = pcs
    cmd = [
        simulator,
        *options,
        link,
        "--console",
        game,
        "--preload",
        *(["--pins", pins] if pins else []),
        *(["--dialog", dialog] if dialog else []),
        "--events",
        trace,
        ",".join(pcs),
        "--frame-pc",
        entry,
        "--stop-after-frames",
        "1",
        "--cycles",
        str(cycles or (440000000 if pins else 260000000)),
    ]
    with subprocess.Popen(cmd, cwd=rom, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as proc:
        try:
            while True:
                line = proc.stdout.readline()
                require(line, "MII did not start")
                # A launcher can stop at the prompt, before UART sends a newline.
                if line.endswith(b"MII ready\n"):
                    break
            viewer = Viewer(proc, mirror)
            yield viewer
            proc.stdin.write(b"quit\n")
            proc.stdin.flush()
            require(proc.wait(timeout=10) == 0, "Verilator failed")
        finally:
            if proc.poll() is None:
                proc.kill()


@contextmanager
def simulate(game, simulator, rom, trace, pcs, mirror, link="--mii"):
    with network(game, simulator, rom, trace, pcs, mirror, link) as viewer:
        yield viewer

    # Match every complete raster to the preceding guest request. Only a
    # panel-only write can account for a picture absent from the wire.
    end = "tft_end" if mirror == "tft" else "lcd_end"
    pending = 0  # The startup fill is checked against viewer.panels[0].
    shared = local = 0
    resumed = False
    period = None
    with trace.open() as handle:
        for row in csv.DictReader(handle):
            event, value = row["event"], int(row["value"])
            if event == "stream_present":
                require(pending is None and value in (0, 1), "Overlapping or invalid PRESENT")
                pending = value
            elif event == "lcd_half_period":
                require(period is None and value == 1, "Unexpected SPI clock")
                period = value
            elif event in ("lcd_end", "tft_end"):
                require(event == end and pending is not None, "Unrequested panel frame")
                require(period == (1 if mirror == "pico" else None), "Missing SPI rate")
                if pending:
                    if local == 0:
                        require(value == OPENING[mirror], "Wrong local opening frame")
                    if shared > 1:
                        resumed = True
                    local += 1
                else:
                    if shared > 0:
                        require(local, "No local frames before first viewer")
                    require(
                        shared < len(viewer.panels) and value == viewer.panels[shared],
                        f"Panel and Ethernet disagree at picture {shared}",
                    )
                    shared += 1
                pending = period = None
    require(
        shared == len(viewer.panels) and local and pending is None and period is None,
        f"Incomplete {mirror} scanout: {shared} shared, {local} local",
    )
    if viewer.fin:
        require(resumed, "Panel did not resume local play between sessions")
    print(
        f"Verified LCD startup and {len(viewer.frames)} mirrored frames on {mirror}, {local} local"
    )


def run(game, simulator, rom, pcs, tap, mirror, link="--mii"):
    entry, command = pcs
    suffix = ".slow" if link == "--mii-10" else ""
    trace = game.with_suffix(f".{mirror}{suffix}.{'tap' if tap else 'idle'}.csv")
    with simulate(game, simulator, rom, trace, pcs, mirror, link) as viewer:
        viewer.run(tap)
        if tap and link == "--mii":
            viewer.reconnect()
    with trace.open() as handle:
        rows = list(csv.DictReader(handle))
    arrivals = [int(r["count"]) for r in rows if r["event"] == "mii_in" and r["value"] == "78"]
    finishes = [int(r["count"]) for r in rows if r["event"] == "mii_out" and r["value"] == "580"]
    require(
        len(arrivals) >= 2 and len(finishes) == len(viewer.frames) >= 6, "Missing MII timestamps"
    )
    calls = [r for r in rows if r["event"] == "retire"]
    costs = [
        int(b["count"]) - int(a["count"])
        for a, b in zip(calls, calls[1:])
        if int(a["pc"]) == int(entry, 16) and int(b["pc"]) == int(command, 16)
    ]
    require(len(costs) >= 5, "Missing control service samples")
    print("Control service clocks before TryRunTics", costs)
    return viewer.frames[:6], arrivals[1], finishes[:6]


def input_cost(trace, pcs, period):
    # The worker runs between two yields on this scene. Include switching,
    # and count a receive interrupt in that window only once.
    service, interrupts, work = [], [], []
    start, command, handler, worker, switch = (int(pc, 16) for pc in pcs)
    dispatch = previous = irq = poll = trap = sample = None
    pictures = 0
    with trace.open() as handle:
        for row in csv.DictReader(handle):
            tick, event, pc = int(row["count"]), row["event"], int(row["pc"])
            # The last panel transaction can run into another input tic.
            # End the sampling window at the original MII boundary.
            if event == "mii_out" and row["value"] == "580":
                pictures += 1
                if pictures == 48:
                    break
            if event == "stream_present":
                # Only a mirrored picture belongs to the input benchmark.
                if row["value"] == "0":
                    require(sample is not None, "Mirrored frame without input service")
                    service.append(sample)
                sample = None
            elif event == "trap":
                trap = tick
            elif event == "resume" and irq is not None:
                interrupts.append((irq, tick))
                irq = None
            elif event == "retire":
                if pc == start:
                    dispatch = tick
                elif pc == command and dispatch is not None:
                    require(sample is None, "Multiple input samples before PRESENT")
                    sample = (dispatch, tick)
                    dispatch = None
                elif pc == handler:
                    irq = trap
                elif pc == worker:
                    poll = previous
                elif pc == switch:
                    if poll is not None:
                        work.append((poll, tick))
                        poll = None
                    previous = tick

    require(pictures == len(service) == 48, "Unexpected number of input samples")
    lo, hi = service[2][0], service[-1][0]
    windows = service[2:-1]
    for spans in (interrupts, work):
        samples = [(a, b) for a, b in spans if lo <= a < hi]
        require(len(samples) == 45 // period, "Missing receive interrupt or worker")
        windows.extend(samples)
    total, end = 0, lo
    for a, b in sorted(windows):
        require(a < b <= hi, "Incomplete input service interval")
        total += max(0, b - max(end, a))
        end = max(end, b)
    print(
        f"Simulated input every {period} picture(s), {total} of {hi - lo} clocks "
        f"({100 * total / (hi - lo):.3f}%) over 45 tics"
    )


def measure(game, simulator, rom, pcs, period, mirror):
    trace = game.with_suffix(f".{mirror}.period-{period}.csv")
    with simulate(game, simulator, rom, trace, pcs, mirror) as viewer:
        viewer.ping()
        viewer.connect()
        last = None
        for _ in range(4000):
            frame = len(viewer.frames)
            if frame == 48:
                break
            if frame != last and frame % period == 0:
                viewer.step(viewer.input(frame, 0, 0))
                last = frame
            else:
                viewer.step()
        require(len(viewer.frames) == 48, "Missing pictures under control traffic")
    input_cost(trace, pcs, period)
    return viewer.frames


def symbols_for(objdump, game):
    symbols = subprocess.check_output([objdump, "-t", game.with_suffix(".elf")], text=True)

    def address(name):
        (pc,) = re.findall(rf"^([0-9a-f]+).*\b{name}$", symbols, re.M)
        return pc

    return address


def main(objdump, game, simulator, rom, mirror="pico", link="--mii"):
    require(mirror in ("pico", "tft"), "Unknown panel")
    require(link in ("--mii", "--mii-10"), "Unknown MII mode")
    game = Path(game)
    address = symbols_for(objdump, game)
    pcs = [address("remote_command"), address("TryRunTics")]
    idle, _, _ = run(game, simulator, rom, pcs, False, mirror, link)
    active, start, ends = run(game, simulator, rom, pcs, True, mirror, link)
    changed = [i for i, (a, b) in enumerate(zip(idle, active)) if a != b]
    require(
        changed and changed[0] > 0 and ends[changed[0]] > start,
        "No visible response to remote menu tap",
    )
    clocks = ends[changed[0]] - start
    print(
        f"Simulated MII input to changed video frame {changed[0]}: {clocks} clocks, {clocks / 65000:.3f} ms"
    )

    if link == "--mii-10":
        print(f"Simulated 10 Mb/s, {65000000 * 5 / (ends[-1] - ends[0]):.2f} mirrored FPS")
        return
    pcs.extend(map(address, ("rx_interrupt", "netdev_upper_rxpoll_work", "sched_yield")))
    steady = measure(game, simulator, rom, pcs, 1, mirror)
    quiet = measure(game, simulator, rom, pcs, 3, mirror)
    require(steady == quiet, "Neutral input rate changed the game")


if __name__ == "__main__":
    main(*sys.argv[1:])
