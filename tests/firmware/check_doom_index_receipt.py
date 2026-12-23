"""Exercise indexed Doom result publication without guest binaries."""

import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from check_doom_index import (
    CURRENT,
    FRAME_COUNT,
    NATIVE_GOLDEN,
    RESULTS,
    file_digest,
    frame_intervals,
    publish_results,
    verify_receipt,
)
from clock_compare import compare_clocks


class FrameIntervalTest(unittest.TestCase):
    def test_legacy_intervals_keep_their_columns(self):
        self.assertEqual(frame_intervals("100,50\n120,64\n", 2, 1), [(2, 20, 14)])

    def test_texel_intervals_subtract_warmup_and_keep_grant_owners(self):
        markers = "100,50,30,15,5,25,10,25\n120,64,40,31,9,28,12,32\n145,70,58,33,20,32,16,48\n"
        self.assertEqual(
            frame_intervals(markers, 3, 1, True),
            [(2, 20, 14, 10, 16, 4, 3, 2, 7), (3, 25, 6, 18, 2, 11, 4, 4, 16)],
        )
        self.assertEqual(frame_intervals(markers, 3, 2, True), [(3, 25, 6, 18, 2, 11, 4, 4, 16)])

    def test_tp1_overlapping_setup_and_pixel_work(self):
        first = "100,50,30,15,5,25,10,25,20,22"
        last = "120,64,40,31,9,28,12,32,27,28"
        self.assertEqual(
            frame_intervals(f"{first}\n{last}\n", 2, 1, True, True),
            [(2, 20, 14, 10, 16, 4, 3, 2, 7, 7, 6)],
        )
        with self.assertRaisesRegex(ValueError, "setup/pixel"):
            frame_intervals(f"{first}\n{last[:-2]}23\n", 2, 1, True, True)

    def test_texel_rejects_bad_marker_shape_or_invalid_counters(self):
        first = "100,50,30,15,5,25,10,25"
        for last in (
            "120,64,40,31,9,28,12",  # Missing TP0 grant count.
            "120,64,55,31,9,28,12,32",  # Too many busy clocks.
            "120,64,40,36,9,28,12,32",  # Too many fence-wait clocks.
            "120,64,40,31,16,28,12,32",  # Stalled longer than TP0 was busy.
            "120,64,40,31,4,28,12,32",  # The stall counter went backwards.
            "120,64,40,31,9,28,9,32",  # A grant counter went backwards.
            "120,64,40,31,9,34,17,32",  # More grants than SRAM edges.
            "120,64,40,31,9,28,12,36",
        ):  # TP0 grants exceed TP0 busy clocks.
            with self.subTest(last=last), self.assertRaisesRegex(ValueError, "[Tt]exel"):
                frame_intervals(f"{first}\n{last}\n", 2, 1, True)
        with self.assertRaisesRegex(ValueError, "frame 1"):
            frame_intervals("100,50,30,15,5,25,10,31\n120,64,40,31,9,28,12,36\n", 2, 1, True)

    def test_texel_rejects_stall_overlapping_fence_beyond_frame(self):
        with self.assertRaisesRegex(ValueError, "[Tt]exel"):
            frame_intervals("100,50,30,15,5,25,10,25\n120,64,50,31,15,28,12,32\n", 2, 1, True)


class ReceiptTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="doom-receipt-", dir=Path.cwd())
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.output = self.root / "results"
        self.output.mkdir()

    def stage(self, name):
        staging = self.root / name
        staging.mkdir(exist_ok=True)
        for filename in RESULTS:
            (staging / filename).write_text(f"{filename} from {name}\n", encoding="utf-8")
        return staging

    def clock_run(self, profile, cycles, rom="shared", retired=500000, digest="same"):
        output = self.root / profile
        output.mkdir(exist_ok=True)
        stage = self.stage("incoming")
        (stage / "intervals.csv").write_text(
            "frame,cycles,retired_instructions\n"
            + "".join(f"{i},{cycles},{retired}\n" for i in range(2, FRAME_COUNT + 1))
        )
        (stage / "frames.sha256").write_text(
            "".join(f"{digest}  frame-{i}.idx\n" for i in range(1, FRAME_COUNT + 1))
        )
        request = {
            "profile": profile,
            "frames": FRAME_COUNT,
            "warmup": 1,
            "memory_model": "one-cycle-rom-sram",
            "input_sha256": {"rom": rom, "sim": profile},
        }
        publish_results(stage, output, request, NATIVE_GOLDEN.read_text().splitlines()[-1], True)
        return profile, output

    def test_clock_tradeoff(self):
        stock = self.clock_run("stock", 1_000_000)
        slower = self.clock_run("slower", 1_250_000)
        table = compare_clocks([stock, slower], [52, 65])
        self.assertIn("| slower | 1,250,000.0 | 500,000.0 | 2.500 | 65.00 | 41.60 | 52.00 |", table)
        for field, error in (
            ({"rom": "other"}, "inputs differ"),
            ({"digest": "other"}, "Frame hashes differ"),
            ({"retired": 499999}, "Retired instructions differ"),
        ):
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, error):
                compare_clocks([stock, self.clock_run("slower", 1_250_000, **field)], [52])

    def test_failed_run_preserves_previous_receipt(self):
        previous = {"profile": "rd32i-index-bench"}
        requested = {"profile": "rd32imd-index-bench"}
        publish_results(self.stage("previous"), self.output, previous, "digest", True)
        staged = self.stage("incoming")
        (staged / RESULTS[1]).unlink()
        with self.assertRaises(FileNotFoundError):
            publish_results(staged, self.output, requested, "digest", True)
        verify_receipt(self.output, previous)
        with self.assertRaisesRegex(ValueError, "No matching successful benchmark receipt"):
            verify_receipt(self.output, requested)

    def test_failed_parity_preserves_previous_receipt(self):
        request = {"frames": 40}
        baseline = self.stage("baseline")
        expected = tuple(file_digest(baseline / name) for name in RESULTS)
        publish_results(baseline, self.output, request, "digest", True, expected_outputs=expected)
        previous_receipt = verify_receipt(self.output, request, expected)
        incoming = self.stage("incoming")
        with self.assertRaisesRegex(ValueError, r"intervals\.csv SHA-256"):
            publish_results(
                incoming, self.output, request, "digest", True, expected_outputs=expected
            )
        self.assertEqual(verify_receipt(self.output, request, expected), previous_receipt)

    def test_interrupted_pointer_update_preserves_previous_generation(self):
        previous = {"frames": 8}
        incoming = {"frames": 40}
        publish_results(self.stage("previous"), self.output, previous, "digest", False)
        previous_receipt = verify_receipt(self.output, previous)
        replace = Path.replace

        def interrupt_before_switch(path, destination):
            if path.name == CURRENT:
                raise OSError("interrupted")
            return replace(path, destination)

        with (
            patch.object(Path, "replace", interrupt_before_switch),
            self.assertRaisesRegex(OSError, "interrupted"),
        ):
            publish_results(self.stage("incoming"), self.output, incoming, "digest", True)
        self.assertEqual(verify_receipt(self.output, previous), previous_receipt)
        publish_results(self.stage("incoming"), self.output, incoming, "digest", True)
        self.assertNotEqual(verify_receipt(self.output, incoming), previous_receipt)

    def test_interrupted_legacy_migration_preserves_result_paths(self):
        for name in RESULTS:
            (self.output / name).write_text(f"legacy {name}")
        replace = Path.replace

        def interrupt_second_alias(path, destination):
            if destination == self.output / RESULTS[1]:
                raise OSError("interrupted")
            return replace(path, destination)

        with (
            patch.object(Path, "replace", interrupt_second_alias),
            self.assertRaisesRegex(OSError, "interrupted"),
        ):
            publish_results(self.stage("incoming"), self.output, {}, "digest", True)
        for name in RESULTS:
            self.assertEqual((self.output / name).read_text(), f"legacy {name}")
        publish_results(self.stage("incoming"), self.output, {}, "digest", True)
        verify_receipt(self.output, {})

    def test_reader_pins_generation_during_publication_and_rejects_corruption(self):
        previous = {"frames": 8}
        incoming = {"frames": 40}
        publish_results(self.stage("previous"), self.output, previous, "digest", False)
        previous_receipt = verify_receipt(self.output, previous)
        staged = self.stage("incoming")

        def publish_during_read(path):
            if path == previous_receipt.parent / RESULTS[0]:
                publish_results(staged, self.output, incoming, "digest", True)
            return file_digest(path)

        with patch("check_doom_index.file_digest", publish_during_read):
            self.assertEqual(verify_receipt(self.output, previous), previous_receipt)
        verify_receipt(self.output, incoming)
        (self.output / RESULTS[0]).write_bytes((previous_receipt.parent / RESULTS[0]).read_bytes())
        with self.assertRaisesRegex(ValueError, "intervals.csv does not match"):
            verify_receipt(self.output, incoming)


if __name__ == "__main__":
    unittest.main()
