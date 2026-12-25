"""Check Arty image provenance and run history without an FPGA or UART."""

import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools/arty"))
import archive
import bitstream
import results


class ArchiveTests(unittest.TestCase):
    fields = set(
        """receipt_sha256 utc mode frames verified_digests measured_intervals elapsed_s fps
        lcd_mode lcd_speed image_sha256 bit_sha256 configuration_sha256 boot_mem_sha256
        netlist_sha256 route_sha256 route_seed git_commit git_dirty playback_commit
        playback_dirty frame_sha256 digests_sha256 panel_visibility panel_in_notes
        checkpoint_sha256 frame_clocks""".split()
    )

    def export_fixture(self):
        temp = tempfile.TemporaryDirectory(dir=".")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.source = self.root / "run"
        self.source.mkdir()
        self.destination = self.root / "copies"
        self.serial = "210319PRIVATE"
        self.receipt = self.source / "result.json"
        self.frame = self.source / "frame.idx"
        self.frame.write_bytes(b"final")
        first = self.source / "frame-1.idx"
        first.write_bytes(b"first")
        pins = {"frame-1.idx": bitstream.sha(b"first"), "frame-40.idx": bitstream.sha(b"final")}
        override = patch.dict(archive.demo1.PINS["native"], pins)
        override.start()
        self.addCleanup(override.stop)
        record = dict.fromkeys(archive.HASHES, "a" * 64)
        record.update(
            utc="2026-12-25T04:00:00+00:00",
            programming_verified=True,
            target="arty-a7-100t-lcd",
            uart="/dev/" + self.serial,
            lcd_mode="classic",
            lcd_speed="fast",
            run_revision=dict(git_commit="b" * 40, git_dirty=False, git_untracked=[self.serial]),
            git_commit="a" * 40,
            git_dirty=False,
            git_untracked=[self.serial],
            route_seed=4,
            clocks_mhz=dict.fromkeys(
                ("clk", "cpu_clk", "gfx_clk"), dict(achieved=90, constraint=65)
            ),
            frames=40,
            raw_frames=[1, 40],
            verified_digests=40,
            mode="verify",
            frame_sha256=pins["frame-40.idx"],
            digests_sha256="d" * 64,
        )
        self.receipt.write_text(json.dumps(record))
        return record

    def test_future_run_archive(self):
        self.export_fixture()
        output = archive.archive(self.source, self.destination)
        self.assertNotIn(self.serial, output.read_text())
        public = json.loads(output.read_text())
        self.assertFalse(public.keys() - self.fields)
        self.assertEqual(public["panel_visibility"], "unknown")
        self.assertEqual(public["receipt_sha256"], bitstream.sha(self.receipt.read_bytes()))
        private = output.parent / "private"
        self.assertEqual(
            (private / "SHA256SUMS").read_text().splitlines(),
            [f"{bitstream.sha(p.read_bytes())}  {p.name}" for p in sorted(self.source.iterdir())],
        )
        for original in self.source.iterdir():
            self.assertEqual((private / original.name).read_bytes(), original.read_bytes())
        with self.assertRaises(FileExistsError):
            archive.archive(self.source, self.destination)

    def test_failed_archive_is_retryable(self):
        self.export_fixture()
        with patch.object(archive, "write_json", side_effect=OSError("disk full")):
            with self.assertRaisesRegex(OSError, "disk full"):
                archive.archive(self.source, self.destination)
        self.assertFalse(list(self.destination.iterdir()))
        self.assertTrue(archive.archive(self.source, self.destination).is_file())

    def test_export_recomputes_clock_statistics(self):
        record = self.export_fixture()
        raw = b"".join((i * 1_000_000).to_bytes(4, "little") for i in range(40))
        stats = archive.demo1.frame_stats(raw, 40, 500000, 30)
        for field in ("digests_sha256", "lcd_mode", "lcd_speed"):
            record.pop(field)
        record.update(
            mode="timed",
            target="arty-a7-100t-game",
            frames=40,
            raw_frames=[40],
            verified_digests=0,
            measured_intervals=39,
            elapsed_s=0.6,
            fps=65,
            baud=500000,
            frame_clocks=stats,
        )
        (self.source / "frame-1.idx").rename(self.root / "unused")
        self.receipt.write_text(json.dumps(record))
        samples = self.source / "frame_clocks.bin"
        samples.write_bytes(raw[:-1] + bytes([raw[-1] ^ 1]))
        with self.assertRaises(ValueError):
            archive.archive(self.source, self.destination)
        samples.write_bytes(raw)
        for change in (dict(fps=66), dict(elapsed_s=1.2, fps=32.5)):
            self.receipt.write_text(json.dumps(record | change))
            with self.subTest(fields=change.keys()), self.assertRaises((ValueError, RuntimeError)):
                archive.archive(self.source, self.destination)
        self.receipt.write_text(json.dumps(record))
        path = archive.archive(self.source, self.destination)
        self.assertEqual(json.loads(path.read_text())["frame_clocks"], stats)

    def test_export_rejects_unknown_fields_and_bad_companions(self):
        record = self.export_fixture()
        for changes in (
            dict(error="loader failed on " + self.serial),
            dict(future=True),
            dict(programming_verified=False),
            dict(frame_sha256="a" * 64),
            dict(panel_visibility=self.serial),
            dict(run_revision=dict(record["run_revision"], serial=self.serial)),
            dict(lcd_mode=self.serial),
            dict(image_sha256=self.serial),
        ):
            self.receipt.write_text(json.dumps(record | changes))
            with self.subTest(fields=changes.keys()), self.assertRaises(ValueError):
                archive.archive(self.source, self.destination)
        self.receipt.write_text(json.dumps(record))
        latest = self.root / "latest"
        latest.symlink_to(self.source.resolve())
        with self.assertRaises(ValueError):
            archive.archive(latest, self.destination)
        first = self.source / "frame-1.idx"
        first.write_bytes(b"wrong")
        with self.assertRaises(ValueError):
            archive.archive(self.source, self.destination)
        first.write_bytes(b"first")
        extra = self.source / "frame-40.idx"
        extra.write_bytes(b"final")
        with self.assertRaises(ValueError):
            archive.archive(self.source, self.destination)
        full = dict(record, frames=5026, raw_frames=[1, 40, 5026], verified_digests=5026)
        self.receipt.write_text(json.dumps(full))
        with patch.dict(archive.demo1.PINS["native"], {"frame-5026.idx": record["frame_sha256"]}):
            with self.assertRaisesRegex(ValueError, "native digest stream"):
                archive.archive(self.source, self.destination)
        self.receipt.write_text(json.dumps(record))
        extra.rename(self.root / "unused")
        self.frame.write_bytes(b"first")
        with self.assertRaises(ValueError):
            archive.archive(self.source, self.destination)
        moved = self.root / "moved"
        self.frame.rename(moved)
        with self.assertRaises(ValueError):
            archive.archive(self.source, self.destination)
        moved.write_bytes(b"final")
        self.frame.symlink_to(moved.resolve())
        with self.assertRaises(ValueError):
            archive.archive(self.source, self.destination)
        self.assertFalse(self.destination.exists())

    def check_ledger(self, notes, records):
        # Each image row covers a verification and timing pair. The first
        # seven receipts predate image metadata and cite separate build notes.
        images = {}
        verified = {}
        runs = {r["receipt_sha256"][:12]: r for r in records}
        self.assertEqual(len(runs), len(records))
        rows = [[v.strip(" `") for v in line.split("|")[1:-1]] for line in notes.splitlines()]
        counters = [r for r in rows if r and r[0].startswith("Arty counter")]
        self.assertCountEqual(
            counters,
            [
                self.counter_row(prefix, r["frame_clocks"])
                for prefix, r in runs.items()
                if "frame_clocks" in r
            ],
        )
        builds = {r[0]: r[1] for r in rows if len(r) == 6 and r[0].startswith("arty-a7-100t-")}
        for cells in rows:
            if len(cells) >= 6 and cells[1].startswith("arty-a7-100t-"):
                images[cells[0].split()[0]] = cells
            if len(cells) != 9 or cells[0].count(":") != 2:
                continue
            utc, prefix, output, field, count, frames, seconds, rate, panel = cells
            self.assertIn(prefix, runs)
            record = runs.pop(prefix)
            self.assertEqual(utc, record["utc"][11:19])
            if record["mode"] == "timed":
                self.assertEqual(seconds, f"{record['elapsed_s']:.3f}")
                self.check_rate(rate, record["fps"])
            elif seconds != "—":
                # Verification seconds come only from the printed host log.
                self.check_rate(rate, (record["frames"] - 1) / float(seconds))
            else:
                self.assertEqual(rate, "—")

            if "bit_sha256" not in record:
                self.assertEqual(
                    (field, frames), (record["image_sha256"][:12], record["mode"].title())
                )
                self.assertIsNone(record["panel_visibility"])
                self.assertEqual(panel.lower(), record["panel_in_notes"] or "unknown")
                bit = "Unknown"
                if output.startswith("Headless"):
                    bit = builds["arty-a7-100t-e1m1"]
                elif output.endswith("revised"):
                    bit = builds["arty-a7-100t-lcd"]
                self.assertEqual(count, bit)
                continue

            self.assertIsNone(record.get("panel_in_notes"))
            self.assertEqual(
                "unknown" if panel == "—" else panel.lower(), record["panel_visibility"]
            )
            self.assertEqual(field, record["mode"].title())
            self.assertEqual(count, f"{record['verified_digests']:,}")
            self.assertEqual(frames, ", ".join(sorted(record["checkpoint_sha256"], key=int)))
            self.assertIn(output, images)
            image = images[output]
            self.check_image(image, output, record)
            if field == "Verify":
                self.assertNotIn(output, verified)
                verified[output] = record
            else:
                self.assertIn(output, verified)
                pair = verified.pop(output)
                identity = """bit_sha256 configuration_sha256 netlist_sha256 boot_mem_sha256
                              route_sha256 image_sha256 frame_sha256 lcd_mode lcd_speed""".split()
                for key in identity:
                    self.assertEqual(record.get(key), pair.get(key), (prefix, key))
                if len(image) == 8:
                    self.assertEqual(image[-1], rate)
        self.assertFalse(verified)
        self.assertFalse(runs)

    @staticmethod
    def counter_row(prefix, counter):
        return [
            f"Arty counter {prefix}",
            f"{counter['total_clocks']:,}",
            *(f"{counter[k]:.3f}" for k in ("fps", "mean_ms", "p95_ms", "p99_ms")),
            f"{counter['worst_ms']:.3f} ({counter['worst_frame']:,})",
            str(counter["late_frames"]),
        ]

    def check_image(self, image, output, record):
        lcd = "lcd_mode" in record
        self.assertIn(len(image), (6, 8))
        self.assertEqual(output, "LCD" if lcd else "Headless")
        if lcd:
            self.assertEqual(image[0], f"LCD {record['lcd_mode']}, {record['lcd_speed']}")
        self.assertEqual(image[1], "arty-a7-100t-lcd" if lcd else "arty-a7-100t-game")
        self.assertEqual(
            image[2:6],
            [
                str(record["route_seed"]),
                record["bit_sha256"][:12],
                record["configuration_sha256"][:12],
                record["image_sha256"][:12],
            ],
        )

    def check_rate(self, printed, fps):
        self.assertIn(printed, (f"{fps:.2f}", f"{fps:.3f}"))

    def test_december_demo1(self):
        directory = Path(__file__).resolve().parents[2] / "docs/results"
        original = directory / "arty-demo1-2026-12-23-24.json"
        records = json.loads(original.read_text())
        self.assertEqual(len(records), 23)
        self.assertEqual(sum("bit_sha256" not in r for r in records), 7)
        self.assertEqual(sum("frame_clocks" in r for r in records), 1)
        for path in sorted(directory.glob("arty-demo1-*.json")):
            if path != original:
                batch = json.loads(path.read_text())
                self.assertTrue(batch and all("bit_sha256" in r for r in batch))
                records.extend(batch)
        self.check_ledger((directory / "arty.md").read_text(), records)
        missing = []
        for record in records:
            prefix = record["receipt_sha256"][:12]
            with self.subTest(receipt=prefix):
                self.assertEqual(record["frames"], 5026)
                self.assertFalse(record.keys() - self.fields)
                if "frame_clocks" in record:
                    self.assertEqual(record["mode"], "timed")
                    stats = record["frame_clocks"]
                    archive.demo1.check_duration(stats, record["elapsed_s"])
                    self.assertAlmostEqual(
                        stats["fps"],
                        record["measured_intervals"] * stats["cpu_hz"] / stats["total_clocks"],
                    )
                    self.assertEqual(
                        set(record["frame_clocks"]),
                        set(
                            """sha256 cpu_hz total_clocks fps mean_ms p95_ms p99_ms
                            worst_frame worst_ms late_frames""".split()
                        ),
                    )
                if record["panel_visibility"] is not None:
                    for revision in ("git", "playback"):
                        self.assertRegex(record[revision + "_commit"], r"^[0-9a-f]{40}$")
                        self.assertIsInstance(record[revision + "_dirty"], bool)
                for key, value in record.items():
                    if key.endswith("_sha256") and key != "checkpoint_sha256":
                        self.assertRegex(value, r"^[0-9a-f]{64}$")
                verified = record["mode"] == "verify"
                self.assertEqual(record["verified_digests"], 5026 if verified else 0)
                self.assertEqual("digests_sha256" in record, verified)
                if not verified:
                    self.assertEqual(record["mode"], "timed")
                    self.assertEqual(record["measured_intervals"], 5025)
                    self.assertAlmostEqual(record["fps"], 5025 / record["elapsed_s"])
                frames = record["checkpoint_sha256"]
                self.assertEqual(set(frames), {"1", "40", "5026"} if verified else {"5026"})
                for number, digest in frames.items():
                    if digest is None:
                        missing.append((prefix, number))
                    else:
                        self.assertRegex(digest, r"^[0-9a-f]{64}$")
                        if number == "5026":
                            self.assertEqual(digest, record["frame_sha256"])
        self.assertEqual(missing, [("1903dbf242a3", "5026")])


class ResultTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(dir=".")
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        self.bit = root / "arty-a7-100t-lcd.bit"
        self.route = root / "route.json"
        self.netlist = root / "netlist.json"
        self.netlist.write_bytes(b'{"modules":{}}')
        self.out = root / "hardware"
        self.latest = self.out / "latest"
        self.guest = hashlib.sha256(b"same guest").hexdigest()

    @staticmethod
    def encoded(payload, time=b"18:50:45"):
        header = b"\x00\x09" + b"\x0f\xf0" * 4 + b"\x00\x00\x01"
        for tag, value in zip(b"abcd", [b"design", b"part", b"2026/12/23", time]):
            header += bytes([tag]) + (len(value) + 1).to_bytes(2, "big") + value + b"\x00"
        return header + b"e" + len(payload).to_bytes(4, "big") + payload

    def test_stable_configuration_digest(self):
        first, a = self.package(b"same")
        second, b = self.package(b"same", time=b"19:02:57")
        self.assertNotEqual(first, second)
        self.assertNotEqual(a["bit_sha256"], b["bit_sha256"])
        self.assertEqual(a["configuration_sha256"], b["configuration_sha256"])
        with self.assertRaises(ValueError):
            bitstream.configuration(first.read_bytes()[:-1])

    def package(self, payload, seed=1, time=b"18:50:45"):
        data = self.encoded(payload, time)
        self.bit.write_bytes(data)
        clocks = {"cpu_clk": {"constraint": 65.0, "achieved": 66.0 + seed}}
        self.route.write_text(json.dumps({"fmax": clocks}))
        target, part = self.bit.stem, "xc7a100tcsg324-1"
        built = {"git_commit": "a" * 40, "git_dirty": False}
        runner = {"git_commit": "b" * 40, "git_dirty": True}
        with patch.object(bitstream, "revision", return_value=built):
            bitstream.package(self.bit, target, part, seed, self.netlist)
        manifest = json.loads(self.bit.with_name("image.json").read_text())
        with patch.object(results, "revision", return_value=runner):
            snapshot, hardware = results.snapshot(self.bit)
        self.assertEqual(hardware, {**manifest, "run_revision": runner})
        self.assertEqual(hardware["git_commit"], built["git_commit"])
        self.assertFalse(hardware["git_dirty"])
        self.assertEqual(snapshot.read_bytes(), data)
        self.assertEqual(hardware["configuration_sha256"], hashlib.sha256(payload).hexdigest())
        self.assertEqual(hardware["bit_sha256"], hashlib.sha256(data).hexdigest())
        self.assertEqual(
            hardware["netlist_sha256"], hashlib.sha256(self.netlist.read_bytes()).hexdigest()
        )
        self.assertEqual(hardware["target"], target)
        self.assertEqual(hardware["part"], part)
        self.assertEqual(hardware["route_seed"], seed)
        self.assertEqual(hardware["clocks_mhz"], clocks)
        self.assertEqual(
            hardware["route_sha256"], hashlib.sha256(self.route.read_bytes()).hexdigest()
        )
        return snapshot, hardware

    def publish(self, hardware, frame, ask_panel=False):
        with results.Run(self.out, hardware, ask_panel=ask_panel) as run:
            run.publish({"image_sha256": self.guest}, {"frame.idx": frame})
        self.assertTrue(self.latest.is_symlink())
        directory = self.latest.resolve(strict=True)
        self.assertEqual(directory.parent, (self.out / "runs").resolve())
        self.check_latest(directory, frame)
        return directory

    def check_latest(self, directory, frame):
        self.assertEqual(self.latest.resolve(strict=True), directory)
        self.assertTrue((self.out / "receipt.json").samefile(directory / "result.json"))
        self.assertTrue((self.out / "frame.idx").samefile(directory / "frame.idx"))
        self.assertEqual((self.out / "frame.idx").read_bytes(), frame)

    def test_revision_separates_untracked_paths(self):
        names = b" local file \0captures/frame\n1.idx\0"
        for status in (b"", b"M  staged.v\n", b" M unstaged.v\n"):
            outputs = {
                ("rev-parse", "HEAD"): b"a" * 40 + b"\n",
                (
                    "status",
                    "--porcelain",
                    "--untracked-files=no",
                    "--ignore-submodules=untracked",
                ): status,
                ("ls-files", "--others", "--exclude-standard", "-z"): names,
            }
            with (
                self.subTest(status=status),
                patch.object(Path, "exists", return_value=True),
                patch.object(
                    bitstream.subprocess,
                    "check_output",
                    side_effect=lambda args, cwd: outputs[tuple(args[1:])],
                ),
            ):
                revision = results.revision()
                self.assertEqual(revision["git_commit"], "a" * 40)
                self.assertIs(revision["git_dirty"], bool(status))
                self.assertEqual(
                    revision["git_untracked"], [" local file ", "captures/frame\n1.idx"]
                )

    def test_revision_without_checkout_is_unknown(self):
        with patch.object(Path, "exists", return_value=False):
            self.assertEqual(
                results.revision(),
                {"git_commit": None, "git_dirty": None, "git_untracked": None},
            )

    def test_panel_retries_typo(self):
        with patch("builtins.input", side_effect=["paas", " PASS "]) as prompt:
            directory = self.publish({}, b"frame", ask_panel=True)
        self.assertEqual(prompt.call_count, 2)
        receipt = json.loads((directory / "result.json").read_text())
        self.assertEqual(receipt["panel_visibility"], "pass")

    def test_panel_eof_is_unknown(self):
        with patch("builtins.input", side_effect=EOFError):
            directory = self.publish({}, b"frame", ask_panel=True)
        receipt = json.loads((directory / "result.json").read_text())
        self.assertEqual(receipt["panel_visibility"], "unknown")

    def test_same_guest_different_hardware(self):
        original, first = self.package(b"bit A")
        a = self.publish(first, b"frame A")
        updated, second = self.package(b"bit B", 3)
        with patch("builtins.input", return_value="pass"):
            b = self.publish(second, b"frame B", ask_panel=True)
        self.assertNotEqual(a, b)
        self.assertNotEqual(original, updated)
        self.assertEqual(original.read_bytes(), self.encoded(b"bit A"))
        self.assertEqual((a / "frame.idx").read_bytes(), b"frame A")
        for directory, hardware, panel in [(a, first, "unknown"), (b, second, "pass")]:
            receipt = json.loads((directory / "result.json").read_text())
            self.assertEqual(receipt["image_sha256"], self.guest)
            self.assertEqual(receipt["panel_visibility"], panel)
            for key, value in hardware.items():
                self.assertEqual(receipt[key], value)

    def test_failure_preserves_latest(self):
        _, hardware = self.package(b"bit")
        good = self.publish(hardware, b"good")
        receipt = (good / "result.json").read_bytes()
        with self.assertRaisesRegex(RuntimeError, "UART disconnected"):
            with results.Run(self.out, hardware, ask_panel=False) as run:
                run.publish({"image_sha256": self.guest}, {"frame.idx": b"partial"})
                raise RuntimeError("UART disconnected")
        self.check_latest(good, b"good")
        with patch("builtins.input", return_value="fail"), self.assertRaises(RuntimeError):
            self.publish(hardware, b"black screen", ask_panel=True)
        self.check_latest(good, b"good")
        self.assertEqual((good / "result.json").read_bytes(), receipt)
        failures = [json.loads(path.read_text()) for path in good.parent.glob("*/failure.json")]
        self.assertCountEqual(
            [failure["panel_visibility"] for failure in failures], ["fail", "unknown"]
        )

    def test_snapshot_rejects_replaced_bitstream(self):
        self.package(b"bit A")
        self.bit.write_bytes(b"bit B")
        with self.assertRaises(RuntimeError):
            results.snapshot(self.bit)

    def test_snapshot_rejects_replaced_route(self):
        self.package(b"bit A")
        self.route.write_text(json.dumps({"fmax": {"cpu_clk": {"constraint": 65, "achieved": 70}}}))
        with self.assertRaises(RuntimeError):
            results.snapshot(self.bit)

    def test_preserves_flat_receipt_and_frame(self):
        _, hardware = self.package(b"bit")
        self.out.mkdir()
        old = b'{"fps":12.5}\n'
        (self.out / "receipt.json").write_bytes(old)
        (self.out / "frame.idx").write_bytes(b"legacy frame")
        current = self.publish(hardware, b"new frame")
        (previous,) = [entry for entry in current.parent.iterdir() if entry != current]
        self.assertEqual((previous / "result.json").read_bytes(), old)
        self.assertEqual((previous / "frame.idx").read_bytes(), b"legacy frame")


if __name__ == "__main__":
    unittest.main()
