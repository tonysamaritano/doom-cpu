"""Exercise indexed Doom result publication without guest binaries."""

from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from check_doom_index import CURRENT, RECEIPT, RESULTS, file_digest, publish_results, verify_receipt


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
            publish_results(incoming, self.output, request, "digest", True, expected_outputs=expected)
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

        with patch.object(Path, "replace", interrupt_before_switch), self.assertRaisesRegex(
                OSError, "interrupted"):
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

        with patch.object(Path, "replace", interrupt_second_alias), self.assertRaisesRegex(
                OSError, "interrupted"):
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
