"use strict";

// Keyframed cameras. A shot's `camera` list holds keys at time `t`; each
// property interpolates across only the keys that set it. Positions follow a
// Catmull-Rom spline, eased per span so moves settle into holds and
// accelerate out of them. Keys are in layout space: [DEF x, DEF y, height].
function cameraKeys(keys) {
  const smooth = smoother;
  function segment(list, t) {
    let i = list.findLastIndex(k => k.t <= t);
    if (i < 0) i = 0;
    if (i >= list.length - 1) return [list.length - 1, list.length - 1, 0];
    return [i, i + 1, (t - list[i].t) / (list[i + 1].t - list[i].t)];
  }
  function scalar(name, t, fallback) {
    const list = keys.filter(k => name in k);
    if (!list.length) return fallback;
    const [i, j, u] = segment(list, t);
    return THREE.MathUtils.lerp(list[i][name], list[j][name], list[i].ease === false ? clamp01(u) : smooth(clamp01(u)));
  }
  // Per-stage arrays interpolate element by element.
  function vector(name, t, fallback) {
    const list = keys.filter(k => name in k);
    if (!list.length) return fallback;
    const [i, j, u] = segment(list, t), e = list[i].ease === false ? clamp01(u) : smooth(clamp01(u));
    return list[i][name].map((v, k) => THREE.MathUtils.lerp(v, list[j][name][k], e));
  }
  function spline(name, t) {
    const list = keys.filter(k => name in k);
    const [i, j, u] = segment(list, t);
    const p = k => new THREE.Vector3(...list[Math.min(list.length - 1, Math.max(0, k))][name]);
    const s = list[i].ease === false ? clamp01(u) : smooth(clamp01(u));
    const [p0, p1, p2, p3] = [p(i - 1), p(i), p(j), p(j + 1)];
    if (list[i].anchor || list[j].anchor) {
      if (name === "pos" && list[i].anchor && list[i].anchor === list[j].anchor &&
          list[i].targetHeight === list[j].targetHeight) {
        const target = new THREE.Vector3(...list[i].look);
        const a = list[i], b = list[j], rad = Math.PI / 180;
        const yaw = (a.azimuth ?? 0) * rad, turn = (b.azimuth ?? 0) * rad - yaw;
        const angle = yaw + s * Math.atan2(Math.sin(turn), Math.cos(turn));
        const pitch = THREE.MathUtils.lerp(a.elevation ?? 55, b.elevation ?? 55, s) * rad;
        const radius = Math.exp(THREE.MathUtils.lerp(Math.log(a.distance), Math.log(b.distance), s));
        return target.add(new THREE.Vector3(Math.cos(pitch) * Math.sin(angle),
          -Math.cos(pitch) * Math.cos(angle), Math.sin(pitch)).multiplyScalar(radius));
      }
      return p1.lerp(p2, s);
    }
    const s2 = s * s, s3 = s2 * s;
    return p1.clone().multiplyScalar(2)
      .add(p2.clone().sub(p0).multiplyScalar(s))
      .add(p0.clone().multiplyScalar(2).sub(p1.clone().multiplyScalar(5)).add(p2.clone().multiplyScalar(4)).sub(p3).multiplyScalar(s2))
      .add(p1.clone().multiplyScalar(3).sub(p0).sub(p2.clone().multiplyScalar(3)).add(p3).multiplyScalar(s3))
      .multiplyScalar(0.5);
  }
  const step = (name, t, fallback) => keys.findLast(key => key.t <= t && name in key)?.[name] ?? fallback;
  return { scalar, vector, spline, step };
}

// Place a perspective camera on the keyed path at time t. `world` maps a
// layout-space point to the scene (stack.world).
function poseCamera(camera, keys, t, world) {
  const toScene = v => new THREE.Vector3(...world(v.x, v.y, v.z));
  const eye = toScene(keys.spline("pos", t)), look = toScene(keys.spline("look", t));
  camera.position.copy(eye);
  // Near-vertical views keep die north up instead of rolling with the path.
  const pitch = Math.abs(look.clone().sub(eye).normalize().y);
  camera.up.set(0, 1 - pitch * pitch, -pitch * pitch).normalize();
  camera.lookAt(look);
  camera.fov = keys.scalar("fov", t, 40);
}

// Clip planes that follow the camera's height above the die.
function fitClipPlanes(camera) {
  camera.near = Math.max(0.01, Math.min(1, Math.abs(camera.position.y) * 0.004));
  camera.updateProjectionMatrix();
  camera.updateMatrixWorld();
}
