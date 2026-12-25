"""Check Arty image provenance and run history without an FPGA or UART."""

import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools/arty"))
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

    def table_rows(self, notes):
        # Each later pair of output rows supplies the guests for the following runs.
        guests = {}
        rows = {}
        for line in notes.splitlines():
            cells = [cell.strip(" `") for cell in line.split("|")[1:-1]]
            if len(cells) >= 6 and cells[1].startswith("arty-a7-100t-"):
                guests[cells[0].split()[0]] = cells[5]
            if len(cells) != 9 or cells[0].count(":") != 2:
                continue
            utc, prefix, output, guest_or_mode = cells[:4]
            self.assertNotIn(prefix, rows)
            panel = cells[-1].lower()
            if guest_or_mode in ("Verify", "Timed"):
                guest = guests[output]
                rows[prefix] = (utc, guest, "unknown" if panel == "—" else panel, None)
            else:
                note = None if panel == "unknown" else panel
                rows[prefix] = (utc, guest_or_mode, None, note)
        return rows

    def test_december_demo1(self):
        directory = Path(__file__).resolve().parents[2] / "docs/results"
        records = json.loads((directory / "arty-demo1-2026-12-23-24.json").read_text())
        self.assertEqual(len(records), 23)
        rows = self.table_rows((directory / "arty.md").read_text())
        self.assertEqual(len({r["receipt_sha256"][:12] for r in records}), len(records))
        missing = []
        for record in records:
            prefix = record["receipt_sha256"][:12]
            with self.subTest(receipt=prefix):
                self.assertEqual(
                    rows[prefix],
                    (
                        record["utc"][11:19],
                        record["image_sha256"][:12],
                        record["panel_visibility"],
                        record["panel_in_notes"],
                    ),
                )
                self.assertEqual(record["frames"], 5026)
                self.assertFalse(record.keys() - self.fields)
                if "frame_clocks" in record:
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
