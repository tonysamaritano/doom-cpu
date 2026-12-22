"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

// Exercise the same standalone script the browser loads.
const parse = vm.runInNewContext(fs.readFileSync(process.argv[2], "utf8") + "\nparseLayout");
const tech = "LAYER m1\n TYPE ROUTING ;\n WIDTH 0.1 ;\nEND m1\n";
const cells = "MACRO INV_X1\n SIZE 1 BY 2 ;\nEND INV_X1\n";
const def = `DESIGN test ;
UNITS DISTANCE MICRONS 1000 ;
DIEAREA ( 0 0 ) ( 8000 6000 ) ;
COMPONENTS 1 ;
- u0 INV_X1 + PLACED ( 1000 2000 ) E ;
END COMPONENTS
NETS 1 ;
- result + ROUTED m1 ( 1000 2000 ) ( * 4000 ) ;
END NETS
END DESIGN`;

const layout = parse(def, [cells, tech]);
assert.deepEqual(Array.from(layout.cells[0]), ["u0", "INV_X1", 1, 2, 2, 1]);
assert.deepEqual(Array.from(layout.nets[0][2][0]), [1, 1, 2, 1, 4, 0.1]);
assert.throws(() => parse(def, [tech]), /cell LEF/);
assert.throws(() => parse(def, [cells]), /technology LEF/);
assert.throws(
  () => parse(def.replace("COMPONENTS 1", "COMPONENTS 2"), [tech, cells]),
  /Incomplete DEF section/,
);
assert.throws(
  () => parse(def.replace("END COMPONENTS", ""), [tech, cells]),
  /Incomplete DEF section/,
);
assert.throws(
  () => parse(def.slice(0, def.indexOf("END COMPONENTS")), [tech, cells]),
  /Incomplete DEF/,
);

const detailed = cells.replace(
  "END INV_X1",
  ` PIN A
  PORT
   LAYER m1 ;
   POLYGON 0 0 0.1 0 0.1 0.2 0 0.2 ;
   RECT 0.3 0.4 0.5 0.6 ;
  END
 END A
 OBS
   LAYER m1 ;
   RECT 0 0 1 2 ;
 END
END INV_X1`,
);
const artwork = parse(def, [detailed, tech]);
assert.deepEqual(Array.from(artwork.orientations), ["E"]);
assert.deepEqual(JSON.parse(JSON.stringify(artwork.cellArtwork.get("INV_X1"))), [
  { layer: "m1", coords: [0, 0, 0.1, 0, 0.1, 0.2, 0, 0.2] },
  { layer: "m1", coords: [0.3, 0.4, 0.5, 0.6] },
]);

const physical = parse(def, [
  cells,
  tech.replace(" WIDTH", " HEIGHT 0.37 ;\n THICKNESS 0.14 ;\n WIDTH"),
]);
assert.equal(physical.layers[1].height, 0.37);
assert.equal(physical.layers[1].thickness, 0.14);
assert.equal(physical.layers[1].estimated, false);
assert.equal(layout.layers[1].estimated, true);

const filled = def.replace(
  "END DESIGN",
  "FILLS 1 ;\n- LAYER m1 RECT ( 1000 2000 ) ( 2000 3000 ) ;\nEND FILLS\nEND DESIGN",
);
assert.equal(JSON.stringify(parse(filled, [tech, cells]).fills), "[[1,1,2,2,3]]");
