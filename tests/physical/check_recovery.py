"""Exercise physical build recovery with local fixtures and a loopback HTTP server."""

import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile
from threading import Thread
from time import monotonic
import unittest
from zipfile import ZipFile


HERE = Path(__file__).resolve().parent
CMAKE, NINJA = sys.argv[1:3]
del sys.argv[1:3]


class RecoveryTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(dir=Path.cwd(), prefix="physical-recovery-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.upstream = self.root / "upstream"
        self.upstream.mkdir()
        self.build = self.root / "build"
        self.cache = self.build / "downloads" / "nangate45"
        self.assets = {"LIBERTY": "typical.lib", "TECH_LEF": "tech.lef", "CELL_LEF": "cells.lef"}
        manifest = [
            "set(platform_asset_roles LIBERTY TECH_LEF CELL_LEF)",
            "set(platform_asset_lef_roles TECH_LEF CELL_LEF)",
            f'set(platform_base_url "{self.upstream.as_uri()}")',
        ]
        for role, filename in self.assets.items():
            contents = f"fixture {role}\n".encode()
            digest = hashlib.sha256(contents).hexdigest()
            (self.upstream / filename).write_bytes(contents)
            manifest.extend(
                [
                    f"set(platform_asset_{role}_path {filename})",
                    f"set(platform_asset_{role}_sha256 {digest})",
                ]
            )
        (self.root / "assets.cmake").write_text("\n".join(manifest) + "\n")
        (self.root / "mapped.v").write_text("module fixture; endmodule\n")
        (self.root / "link.log").write_text("Checked fixture netlist\n")
        (self.root / "constraints.sdc").write_text("# fixture constraints\n")
        (self.root / "settings.cmake").write_text(
            'set(constraints "${CMAKE_CURRENT_LIST_DIR}/constraints.sdc")\n'
            'set(die_area "0 0 20 20")\nset(core_area "2 2 18 18")\nset(placement_density 0.4)\n'
        )
        (self.root / "timing-settings.cmake").write_text(
            'include("${CMAKE_CURRENT_LIST_DIR}/settings.cmake")\n'
            'set(macro_lib "${CMAKE_CURRENT_LIST_DIR}/macro.lib")\n'
            'set(extraction_rules "${CMAKE_CURRENT_LIST_DIR}/rcx.rules")\n'
        )
        (self.root / "macro.lib").write_text("fixture macro Liberty\n")
        self.rcx = self.root / "rcx.rules"
        self.rcx.write_text("fixture extraction rules\n")
        self.timing_control = self.root / "timing-control"
        self.timing_control.write_text("ok\n")
        self.timing_report = self.root / "timing-report"
        self.set_timing_report()
        stub = self.root / "openroad"
        stub.write_text(
            "#!/bin/sh\n"
            'case "$5" in\n'
            "    route.tcl)\n"
            '        echo "OpenROAD fixture route"\n'
            '        echo "fixture DEF" > viewer/fixture.def\n'
            '        echo "fixture ODB" > layout.odb\n'
            "        : > drc.rpt\n"
            "        ;;\n"
            "    verify-route.tcl)\n"
            '        test -f viewer/fixture.def && echo "OpenROAD fixture verify"\n'
            "        ;;\n"
            "    closure.tcl)\n"
            "        test -f layout.odb && test -f macro.lib && test -f rcx_patterns.rules || exit 2\n"
            '        echo "OpenROAD fixture extraction"\n'
            '        printf \'*SPEF "ieee 1481-1999"\\n*DESIGN "fixture"\\n\' > design.spef\n'
            f'        test "$(cat {shlex.quote(str(self.timing_control))})" = ok || exit 2\n'
            f"        cat {shlex.quote(str(self.timing_report))}\n"
            "        ;;\n"
            "    *) exit 1 ;;\n"
            "esac\n"
        )
        stub.chmod(0o755)
        self.run_command(
            CMAKE,
            "-S",
            HERE,
            "-B",
            self.build,
            "-G",
            "Ninja",
            f"-DCMAKE_MAKE_PROGRAM={NINJA}",
            f"-DFIXTURES={self.root}",
            f"-DDOOM_CPU_OPENROAD_EXECUTABLE={stub}",
        )

    def run_command(self, *command, succeeds=True):
        result = subprocess.run(
            command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=30
        )
        self.assertEqual(result.returncode == 0, succeeds, result.stdout)
        return result.stdout

    def build_target(self, target, **options):
        return self.run_command(CMAKE, "--build", self.build, "--target", target, **options)

    def test_platform_download(self):
        # Exercise the real CMake transport on loopback. Only the missing
        # technology file may be requested, even after an interrupted build.
        self.build_target("nangate45_platform")
        cached = self.cache / self.assets["TECH_LEF"]
        expected = cached.read_bytes()
        cached.unlink()
        requests = []
        replies = []

        class Source(BaseHTTPRequestHandler):
            def do_GET(self):
                requests.append(self.path)
                body = replies.pop(0) if replies else None
                self.send_response(503 if body is None else 200)
                self.end_headers()
                if body is not None:
                    self.wfile.write(body)

        with HTTPServer(("127.0.0.1", 0), Source) as server:
            manifest = self.root / "assets.cmake"
            manifest.write_text(
                manifest.read_text().replace(
                    self.upstream.as_uri(), f"http://127.0.0.1:{server.server_port}"
                )
            )
            thread = Thread(target=server.serve_forever)
            thread.start()
            try:
                start = monotonic()
                failure = self.build_target("nangate45_platform", succeeds=False)
                self.assertIn("HTTP 503", failure)
                self.assertIn("Could not download", failure)
                self.assertGreaterEqual(monotonic() - start, 3)
                self.assertEqual(requests, ["/tech.lef"] * 3)
                self.assertFalse(cached.exists())
                self.assertFalse((self.cache / "tech.lef.part").exists())

                requests.clear()
                replies.extend([b"wrong bytes", None, expected])
                self.assertIn("SHA-256", self.build_target("nangate45_platform", succeeds=False))
                self.assertEqual(requests, ["/tech.lef"])
                self.assertFalse(cached.exists())

                requests.clear()
                self.build_target("nangate45_platform")
                self.assertEqual(requests, ["/tech.lef"] * 2)
                self.assertEqual(cached.read_bytes(), expected)
            finally:
                server.shutdown()
                thread.join()

        self.build_target("nangate45_platform")

    def test_platform_cache(self):
        self.build_target("nangate45_platform")
        upstream = self.upstream / self.assets["LIBERTY"]
        cached = self.cache / upstream.name
        staged = cached.with_suffix(".lib.part")
        expected = upstream.read_bytes()
        self.assertEqual(cached.read_bytes(), expected)

        cached.write_bytes(b"corrupt cached copy")
        staged.write_bytes(b"interrupted transfer")
        upstream.write_bytes(b"corrupt upstream copy")
        failure = self.build_target("nangate45_platform", succeeds=False)
        self.assertIn("The fetched platform file", failure)
        self.assertEqual(cached.read_bytes(), b"corrupt cached copy")
        self.assertFalse(staged.exists())

        upstream.write_bytes(expected)
        self.build_target("nangate45_platform")
        self.assertEqual(cached.read_bytes(), expected)

        staged.write_bytes(b"interrupted transfer left beside a valid file")
        upstream.unlink()
        published = cached.stat()
        self.build_target("nangate45_platform")
        self.assertFalse(staged.exists())
        self.assertEqual(cached.stat().st_mtime_ns, published.st_mtime_ns)

    def test_package_retry(self):
        output = self.build / "targets" / "fixture-route"
        bundle = output / "fixture-route-viewer.zip"
        self.build_target("fixture-route")
        self.assert_bundle(bundle)
        previous_bundle = bundle.read_bytes()

        # Force packaging with the old ZIP present, then fail after verification
        # has already recreated the missing declared output.
        (output / "openroad-verify.log").unlink()
        staging = bundle.with_suffix(".zip.tmp")
        staging.mkdir()
        failure = self.build_target("fixture-route", succeeds=False)
        self.assertIn("OpenROAD fixture verify", failure)
        self.assertNotIn("OpenROAD fixture route", failure)
        self.assertEqual(bundle.read_bytes(), previous_bundle)
        staging.rmdir()

        retried = self.build_target("fixture-route")
        self.assertIn("OpenROAD fixture verify", retried)
        self.assertNotIn("OpenROAD fixture route", retried)
        self.assert_bundle(bundle)

        warm_build = self.build_target("fixture-route")
        self.assertNotIn("OpenROAD fixture", warm_build)

    def set_timing_report(self, **overrides):
        fields = {
            "clock_count": 1,
            "constraints_ok": 1,
            "constrained_endpoints_ok": 1,
            "setup_worst_slack": 0.1,
            "setup_total_negative_slack": 0,
            "setup_violating_endpoints": 0,
            "hold_worst_slack": 0.05,
            "hold_total_negative_slack": 0,
            "hold_violating_endpoints": 0,
            "max_slew_violations": 0,
            "max_capacitance_violations": 0,
        }
        fields.update(overrides)
        groups = ("reg_reg", "input_reg", "reg_output", "macro_read", "macro_write", "overall")
        self.timing_report.write_text(
            "[INFO RCX-0434] Defined process_corner MinMax0\n time 1ns\n"
            + "".join(f"CHAR {group} period 2.2 slack 0.1 achieved 2.1\n" for group in groups)
            + f"worst slack min {float(fields['hold_worst_slack']):.2f}\n"
            + "".join(f"CLOSURE {name} {value}\n" for name, value in fields.items())
        )

    def test_timing_receipt(self):
        output = self.build / "targets" / "fixture-timing"
        receipt_path = output / "timing-receipt.json"
        self.build_target("fixture-timing")
        receipt = json.loads(receipt_path.read_text())
        self.assertTrue(receipt["closed"])
        self.assertEqual(receipt["corner"]["extraction"], "MinMax0")
        self.assertEqual(receipt["clock"], {"name": "core_clock", "count": 1, "period_ns": 2.2})
        self.assertEqual(
            receipt["sha256"]["inputs"]["layout.odb"], self.hash(output / "fixture.odb")
        )
        self.assertEqual(
            receipt["sha256"]["inputs"]["library.lib"], self.hash(self.cache / "typical.lib")
        )
        self.assertEqual(
            receipt["sha256"]["inputs"]["macro.lib"], self.hash(self.root / "macro.lib")
        )
        self.assertEqual(
            receipt["geometry"]["provenance_sha256"], self.hash(output / "physical-provenance.txt")
        )
        for name, digest in receipt["sha256"]["outputs"].items():
            self.assertEqual(digest, self.hash(output / name))

        for metrics in (
            {"constraints_ok": 0, "constrained_endpoints_ok": 0},
            {
                "hold_worst_slack": -0.06,
                "hold_total_negative_slack": -0.09,
                "hold_violating_endpoints": 2,
            },
            {"max_capacitance_violations": 3},
        ):
            with self.subTest(metrics=metrics):
                self.set_timing_report(**metrics)
                receipt_path.unlink()
                self.assert_extracted_only(self.build_target("fixture-timing"))
                result = json.loads(receipt_path.read_text())
                self.assertFalse(result["closed"])
                self.assertTrue(result["geometry"]["verified"])

    def test_timing_retry(self):
        output = self.build / "targets" / "fixture-timing"
        receipt = output / "timing-receipt.json"
        spef = output / "work/design.spef"
        log = output / "timing.log"
        bundle = output / "fixture-timing-viewer.zip"
        self.build_target("fixture-timing")

        spef.unlink()
        self.assert_extracted_only(self.build_target("fixture-timing"))
        self.assertNotIn("OpenROAD fixture", self.build_target("fixture-timing"))
        previous = {path: path.read_bytes() for path in (receipt, spef, log, bundle)}

        self.rcx.write_text("updated extraction rules\n")
        self.timing_control.write_text("fail after staging SPEF\n")
        self.assert_extracted_only(self.build_target("fixture-timing", succeeds=False))
        self.assertEqual(previous, {path: path.read_bytes() for path in previous})
        self.timing_control.write_text("ok\n")
        self.set_timing_report(hold_worst_slack="NaN")
        malformed = self.build_target("fixture-timing", succeeds=False)
        self.assert_extracted_only(malformed)
        self.assertIn("Timing values must be finite", malformed)
        self.assertEqual(previous, {path: path.read_bytes() for path in previous})

        self.set_timing_report()
        self.timing_report.write_text(
            self.timing_report.read_text().replace("CLOSURE hold_worst_slack 0.05\n", "")
        )
        missing_hold = self.build_target("fixture-timing", succeeds=False)
        self.assert_extracted_only(missing_hold)
        self.assertIn("Missing or unexpected timing metrics", missing_hold)
        self.assertEqual(previous, {path: path.read_bytes() for path in previous})

        self.set_timing_report()
        self.timing_report.write_text(
            self.timing_report.read_text().replace(
                "CHAR overall period 2.2 slack 0.1 achieved 2.1",
                "CHAR overall period 2.2 slack -0.34 achieved 2.54",
            )
        )
        contradictory = self.build_target("fixture-timing", succeeds=False)
        self.assert_extracted_only(contradictory)
        self.assertIn("Setup worst slack disagrees with the overall path", contradictory)
        self.assertEqual(previous, {path: path.read_bytes() for path in previous})

        self.set_timing_report()
        self.assert_extracted_only(self.build_target("fixture-timing"))
        self.assertEqual(bundle.read_bytes(), previous[bundle])
        updated = json.loads(receipt.read_text())
        self.assertEqual(updated["sha256"]["inputs"]["rcx_patterns.rules"], self.hash(self.rcx))
        self.assertNotIn("OpenROAD fixture", self.build_target("fixture-timing"))

    def assert_extracted_only(self, output):
        self.assertIn("OpenROAD fixture extraction", output)
        self.assertNotIn("OpenROAD fixture route", output)
        self.assertNotIn("OpenROAD fixture verify", output)

    @staticmethod
    def hash(path):
        return hashlib.sha256(path.read_bytes()).hexdigest()

    def assert_bundle(self, bundle):
        with ZipFile(bundle) as archive:
            self.assertEqual(archive.namelist(), ["fixture.def", "tech.lef", "cells.lef"])
            self.assertEqual(archive.read("fixture.def"), b"fixture DEF\n")
            for role in ("TECH_LEF", "CELL_LEF"):
                filename = self.assets[role]
                self.assertEqual(archive.read(filename), (self.upstream / filename).read_bytes())


if __name__ == "__main__":
    unittest.main()
