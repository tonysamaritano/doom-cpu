"""Check both the generated file list and model output across in-place RTL edits."""

import json
from pathlib import Path
import subprocess
import sys
import time

cmake, directory, *options = sys.argv[1:]
work = Path(directory)
work.mkdir(exist_ok=True, parents=True)
source = work / "fixture.v"
header = work / "values.vh"
module = """module fixture(input clk, input [31:0] n, output reg [31:0] q);
`include "values.vh"
endmodule
"""
build = [cmake, "--build", work, "--parallel", "2"]


def check(value):
    subprocess.run(build, check=True)
    configured = set((work / "sources").read_text().split(";"))
    report = next(work.rglob("Vfixture.json"))
    emitted = json.loads(report.read_text())["sources"]
    groups = ("classes_fast", "classes_slow", "support_fast", "support_slow")
    expected = {p for kind in groups for p in emitted.get(kind, [])}
    if configured != expected:
        sys.exit(f"Stale Verilator sources: {sorted(configured ^ expected)}")
    actual = subprocess.check_output([work / "run_model"], text=True)
    if int(actual) != value:
        sys.exit(f"Expected {value}, got {actual}")
    return len(expected)


source.write_text(module)
header.write_text("always @(posedge clk) q <= n;\n")
subprocess.run(
    [cmake, "-G", "Ninja", "-S", Path(__file__).parent, "-B", work, *options], check=True
)
initial = check(5)
# The driver clocks 3 then 5. A long chain forces another translation unit.
header.write_text(
    "always @(posedge clk) begin\nq <= n;\n"
    + "".join(f"if (n == {i}) q <= q + {i};\n" for i in range(5, 105))
    + "end\n"
)
if check(8) <= initial:
    sys.exit("Header edit did not grow the model")
source.write_text(module.replace('`include "values.vh"', "always @(posedge clk) q <= n + 2;"))
if check(7) != initial:
    sys.exit("Source edit did not shrink the model")
source.write_text("module fixture(\n")
if subprocess.run(build).returncode == 0:
    sys.exit("Invalid RTL compiled")
source.write_text(module)
check(8)

# On hosts with whole-second change times, two same-size edits can look
# identical to the generator. Generate the first without a slow C++ build.
driver = next(work.rglob("Vfixture.json")).with_suffix(".cpp")
coarse_time = sys.platform == "darwin"
for _ in range(10):
    if coarse_time:
        time.sleep(1 - time.time() % 1)
    source.write_text(module.replace('`include "values.vh"', "always @(posedge clk) q <= n + 4;"))
    start = int(source.stat().st_ctime)
    subprocess.run([*build, "--target", driver], check=True)
    source.write_text(module.replace('`include "values.vh"', "always @(posedge clk) q <= n + 6;"))
    if not coarse_time or int(source.stat().st_ctime) == start:
        break
else:
    sys.exit("Could not exercise two RTL edits in one second")
check(11)
