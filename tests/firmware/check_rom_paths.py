"""Keep checkout and build locations out of every linked Doom ROM."""

import os
from pathlib import Path
import sys

source, build, *roms = sys.argv[1:]
if not roms:
    sys.exit("No Doom firmware registered")
prefixes = [os.fsencode(path.rstrip("/") + "/") for path in (source, build)]
for name in roms:
    data = Path(name).read_bytes()
    if any(prefix in data for prefix in prefixes):
        sys.exit(f"{name} contains an absolute source or build path")
