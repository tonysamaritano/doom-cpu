"""Exercise physical build recovery without a network, Docker, or an OpenROAD installation."""

import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile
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
            manifest.extend([
                f"set(platform_asset_{role}_path {filename})",
                f"set(platform_asset_{role}_sha256 {digest})",
            ])
        (self.root / "assets.cmake").write_text("\n".join(manifest) + "\n")
        (self.root / "mapped.v").write_text("module fixture; endmodule\n")
        (self.root / "link.log").write_text("Checked fixture netlist\n")
        (self.root / "constraints.sdc").write_text("# fixture constraints\n")
        (self.root / "settings.cmake").write_text(
            'set(constraints "${CMAKE_CURRENT_LIST_DIR}/constraints.sdc")\n'
            'set(die_area "0 0 20 20")\nset(core_area "2 2 18 18")\nset(placement_density 0.4)\n'
        )
        stub = self.root / "openroad"
        stub.write_text(
            '#!/bin/sh\n'
            'case "$5" in\n'
            '    route.tcl)\n'
            '        echo "OpenROAD fixture route"\n'
            '        echo "fixture DEF" > viewer/fixture.def\n'
            '        echo "fixture ODB" > layout.odb\n'
            '        : > drc.rpt\n'
            '        ;;\n'
            '    verify-route.tcl)\n'
            '        test -f viewer/fixture.def && echo "OpenROAD fixture verify"\n'
            '        ;;\n'
            '    *) exit 1 ;;\n'
            'esac\n'
        )
        stub.chmod(0o755)
        self.run_command(
            CMAKE, "-S", HERE, "-B", self.build, "-G", "Ninja",
            f"-DCMAKE_MAKE_PROGRAM={NINJA}", f"-DFIXTURES={self.root}", f"-DDOOM_CPU_OPENROAD_EXECUTABLE={stub}",
        )

    def run_command(self, *command, succeeds=True):
        result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=30)
        self.assertEqual(result.returncode == 0, succeeds, result.stdout)
        return result.stdout

    def build_target(self, target, **options):
        return self.run_command(CMAKE, "--build", self.build, "--target", target, **options)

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

    def assert_bundle(self, bundle):
        with ZipFile(bundle) as archive:
            self.assertEqual(archive.namelist(), ["fixture.def", "tech.lef", "cells.lef"])
            self.assertEqual(archive.read("fixture.def"), b"fixture DEF\n")
            for role in ("TECH_LEF", "CELL_LEF"):
                filename = self.assets[role]
                self.assertEqual(archive.read(filename), (self.upstream / filename).read_bytes())


if __name__ == "__main__":
    unittest.main()
