"""Check the sweep reader against both 40-frame RD32IMD benchmark receipts."""

from pathlib import Path
import sys
import unittest

from check_doom_index import file_digest
from microarch_sweep import checked_receipt


class SweepReceiptTest(unittest.TestCase):
    def test_pinned_interval_formats(self):
        for path, digest, first_interval in (
            (
                texel,
                "fc43fb25d77f09f51eff84135bdd5ab42753a0c342a371b72f18084b680a8370",
                (804589, 525202),
            ),
            (
                ordinary,
                "338b006d3ff7493a026f5c2383e00efdb1d9ea0bd529fd00515f6b1162ab9283",
                (1142041, 842979),
            ),
        ):
            with self.subTest(receipt=path):
                receipt, intervals, _ = checked_receipt(path, None, 40, complete=True)
                self.assertEqual(file_digest(receipt.with_name("intervals.csv")), digest)
                self.assertEqual(intervals[2], first_interval)


if __name__ == "__main__":
    texel, ordinary = map(Path, sys.argv[1:])
    unittest.main(argv=sys.argv[:1])
