"""Run the standalone Arty DDR3L benchmark and validate the FPGA's cycle counts."""

from datetime import datetime, timezone
import hashlib
from pathlib import Path
from statistics import mean, median
from struct import Struct
import time
from typing import NamedTuple

import results


TARGET = Path(__file__).resolve().parents[2] / "build/targets/arty-a7-100t-ddr3"
FRAME = Struct("<4s4B4I16s")
BURST_BYTES = 16
BURSTS = 1 << 24
BYTES_PER_DIRECTION = 2 * BURSTS * BURST_BYTES
SCATTERED_READS = 1 << 16
CYCLE_NS = 12
PHASES = (
    "idle",
    "write",
    "verify",
    "write inverted",
    "verify inverted",
    "scattered reads",
    "pass",
    "data mismatch",
    "progress timeout",
    "calibration lost",
    "protocol or counter error",
    "byte masks",
)


class Snapshot(NamedTuple):
    phase: int
    debug: int
    calibrated: int
    run_id: int
    write_cycles: int
    read_cycles: int
    latency_cycles: int
    fail_addr: int
    fail_xor: int


def snapshot(port):
    port.write(b"?")
    data = port.read(FRAME.size)
    if len(data) != FRAME.size or data[:4] != b"DDR1" or port.in_waiting:
        raise RuntimeError(f"Expected one DDR1 snapshot on {port.name}, got {data!r}")
    _, *fields, xor = FRAME.unpack(data)
    state = Snapshot(*fields, int.from_bytes(xor, "little"))
    if (
        state.phase >= len(PHASES)
        or state.debug > 31
        or state.calibrated > 1
        or state.fail_addr >= BURSTS
    ):
        raise RuntimeError(f"Invalid DDR1 snapshot {data.hex()}")
    if state.phase == 7:
        raise RuntimeError(
            f"DDR3 mismatch at byte offset 0x{state.fail_addr * BURST_BYTES:08x}, "
            f"burst XOR 0x{state.fail_xor:032x}"
        )
    if 8 <= state.phase <= 10:
        raise RuntimeError(f"DDR3 {PHASES[state.phase]} (controller state {state.debug})")
    return state


def wait_for(port, run_id=None):
    deadline = time.monotonic() + (10 if run_id is None else 60)
    previous = None
    while True:
        state = snapshot(port)
        if run_id is None:
            if state.phase not in (0, 6):
                raise RuntimeError("DDR3 test already running, reset the board first")
            if state.calibrated:
                return state
            status = f"calibrating (controller state {state.debug})"
        else:
            if state.run_id != run_id or not state.phase or not state.calibrated:
                raise RuntimeError(
                    f"Expected calibrated DDR3 run {run_id}, got run {state.run_id} "
                    f"in {PHASES[state.phase]} (controller state {state.debug})"
                )
            if state.phase == 6:
                if state != snapshot(port):
                    raise RuntimeError("DDR3 final snapshots disagree")
                return state
            status = f"run {run_id} {PHASES[state.phase]}"
        if status != previous:
            print(f"DDR3 {status}", flush=True)
            previous = status
        if time.monotonic() >= deadline:
            raise RuntimeError(f"Timed out waiting for DDR3 while {status}")
        time.sleep(0.05)


def measurement(state):
    # One controller cycle can transfer at most one complete 16-byte burst.
    if (
        state.fail_addr
        or state.fail_xor
        or min(state.write_cycles, state.read_cycles) < 2 * BURSTS
        or state.latency_cycles < SCATTERED_READS
    ):
        raise RuntimeError(f"Inconsistent DDR3 pass for run {state.run_id}")
    return {
        "run_id": state.run_id,
        "write_cycles": state.write_cycles,
        "read_cycles": state.read_cycles,
        "latency_cycles": state.latency_cycles,
        "write_MB_s": BYTES_PER_DIRECTION * 1000 / (state.write_cycles * CYCLE_NS),
        "read_MB_s": BYTES_PER_DIRECTION * 1000 / (state.read_cycles * CYCLE_NS),
        "mean_latency_ns": state.latency_cycles * CYCLE_NS / SCATTERED_READS,
    }


def run(port, count=None, *, hardware=None):
    if hardware is None:
        bit = TARGET / "arty-a7-100t-ddr3.bit"
        hardware = {
            "target": bit.stem,
            "bit_sha256": hashlib.sha256(bit.read_bytes()).hexdigest(),
            "programming_verified": False,
        }
    path = TARGET / "hardware-ddr3.json"
    with results.Run(TARGET / "hardware-ddr3", hardware, receipt=path) as run:
        report = measure(port, 3 if count is None else count)
        run.publish(report)
    for t in report["trials"]:
        print(
            f"DDR3 run {t['run_id']} passed, write {t['write_MB_s']:.2f} MB/s, "
            f"read {t['read_MB_s']:.2f} MB/s, mean scattered read {t['mean_latency_ns']:.2f} ns"
        )
    print(
        f"DDR3 median write {report['median_write_MB_s']:.2f} MB/s, "
        f"median read {report['median_read_MB_s']:.2f} MB/s, "
        f"mean scattered read {report['mean_latency_ns']:.2f} ns"
    )
    print(f"Saved {path}")


def measure(port, count):
    # Opening UART B can reset the board via JP2.
    time.sleep(0.15)
    port.reset_input_buffer()
    state = wait_for(port)
    trials = []
    for _ in range(count):
        port.write(b"D")
        state = wait_for(port, (state.run_id + 1) & 0xFF)
        trials.append(measurement(state))

    # Publish only after all full-memory checks pass. UART time is excluded.
    return {
        "utc": datetime.now(timezone.utc).isoformat(),
        "uart": port.name,
        "cycle_ns": CYCLE_NS,
        "bytes_per_direction": BYTES_PER_DIRECTION,
        "scattered_reads": SCATTERED_READS,
        "trials": trials,
        "median_write_MB_s": median(t["write_MB_s"] for t in trials),
        "median_read_MB_s": median(t["read_MB_s"] for t in trials),
        "mean_latency_ns": mean(t["mean_latency_ns"] for t in trials),
    }
