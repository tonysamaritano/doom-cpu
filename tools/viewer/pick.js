"use strict";

// Picking against the layout instead of the GPU meshes, so every mode and
// material picks the same things. A screen point becomes a ray through the
// near and far clip planes (valid for either lens and their blend), meets a
// horizontal plane, and the hit point is looked up in a grid of footprints.
function layoutPicker(layout, stack, bin = 5) {
  const grid = new Map();
  const key = (i, j) => i + "," + j;
  layout.cells.forEach(([, , x, y, w, h], index) => {
    for (let i = Math.floor(x / bin); i <= Math.floor((x + w) / bin); ++i)
      for (let j = Math.floor(y / bin); j <= Math.floor((y + h) / bin); ++j) {
        if (!grid.has(key(i, j))) grid.set(key(i, j), []);
        grid.get(key(i, j)).push(index);
      }
  });
  const ray = new THREE.Ray();
  const plane = new THREE.Plane(new THREE.Vector3(0, 1, 0), 0);
  function layoutHit(camera, ndcX, ndcY, height) {
    const start = new THREE.Vector3(ndcX, ndcY, -1).unproject(camera);
    const end = new THREE.Vector3(ndcX, ndcY, 1).unproject(camera);
    ray.set(start, end.sub(start).normalize());
    plane.constant = -height;
    const hit = ray.intersectPlane(plane, new THREE.Vector3());
    return hit && [hit.x + stack.centerX, stack.centerY - hit.z];
  }
  return {
    layoutHit,
    // The cell under a screen point on the plane at `height`, or -1.
    cell(camera, ndcX, ndcY, height, accept) {
      const hit = layoutHit(camera, ndcX, ndcY, height);
      if (!hit) return -1;
      const [px, py] = hit;
      for (const index of grid.get(key(Math.floor(px / bin), Math.floor(py / bin))) ?? []) {
        const [, , x, y, w, h] = layout.cells[index];
        if (px >= x && px <= x + w && py >= y && py <= y + h && (!accept || accept(index)))
          return index;
      }
      return -1;
    },
  };
}
