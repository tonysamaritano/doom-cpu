"use strict";

// The same die pass is used by the orbit viewer, films and multi-chip shots.
// Colour grading here is display-referred, matching the compositing canvas.
const PACKAGE_VERTEX = `
attribute vec4 detail;
attribute float signalID;
uniform sampler2D levels;
uniform vec2 signalSize;
varying vec4 signalState;
varying vec3 P,N,Q;
varying vec4 D;
uniform float lift;
void main(){
  vec2 pixel=vec2(mod(signalID,signalSize.x),floor(signalID/signalSize.x));
  signalState=texture2D(levels,(pixel+.5)/signalSize);
  vec3 p=position;
  #ifdef USE_INSTANCING
    p=(instanceMatrix*vec4(p,1.)).xyz;
    D=detail;
  #else
    D=detail;
  #endif
  Q=p;
  p.y+=D.z*lift;
  if(D.x==9.)p.y+=position.y*D.w*lift;
  P=(modelMatrix*vec4(p,1.)).xyz;
  N=mat3(modelMatrix)*normal;
  gl_Position=projectionMatrix*viewMatrix*vec4(P,1.);
}`;
const PACKAGE_FRAGMENT = `
varying vec4 signalState;
uniform vec3 hue;
uniform float time,span,lift,ignite;
varying vec3 P,N,Q;
varying vec4 D;
float sq(float t){return t*t;}
float strip(float x,float w){return exp(-sq(x/w));}
float grid(float x,float w){
  return (1.-smoothstep(0.,w,abs(fract(x+.5)-.5)))*(1.-smoothstep(.2,.55,fwidth(x)));
}
void main(){
  vec3 v=normalize(cameraPosition-P),n=normalize(N),r=reflect(-v,n);
  vec3 gold=vec3(1.,.61,.23),ice=vec3(.55,.78,1.);
  float sky=.5+.5*n.y;
  float rim=pow(1.-abs(dot(n,v)),3.);
  float s=sin(time*.86)*.42;
  float lamp=strip(r.x+.49*r.z-s,.18)+.66*strip(r.z+.58*r.x+.7+s,.12);
  float bar=strip(r.x+r.y*.26-.38+s,.028)+strip(r.z-r.x*.71+.76-s,.046);
  float edge=strip(r.y-.12,.17);
  vec3 refl=ice*(.07+.19*lamp+edge*.17+bar*.44)+hue*strip(r.z-.4,.36)*.34;
  float a=D.y, k=mod(D.x,16.);
  float flow=Q.x*.69+Q.z*.36;
  float high=signalState.r, activity=signalState.g;
  float toggle=activity*(1.-.69*signalState.b);
  vec3 accent=span<1000.?vec3(.12,.93,1.):vec3(1.,.70,.22);
  float sweep=strip(mod(flow/span-time*.32+.9,1.8)-.9,.045);
  float sparkle=strip(mod(flow/span-time*.32+.9,1.8)-.9,.006);
  vec3 c;
  if(k==9.){
    c=(ice*.2+hue*(.35+.5*lift))*lift;
  }else if(k<.5){
    c=vec3(.052,.064,.085)*sky+refl*(.24+rim*.47)*(.55+a*.65);
    c+=hue*.085*strip(Q.y+1.,15.);
  }else if(k<1.5 || k>9.5){
    float light=.46+.4*dot(n,normalize(vec3(-.6,.74,.26)));
    c=gold*(.18+.38*light+.52*lamp+.19*edge)*(.55+.42*a)+vec3(1.,.85,.63)*bar*.97;
    c+=ice*(.34*rim+.13*lamp)+hue*edge*.42;
    if(k>9.5){
      // A traveling glint marks a sampled edge on this pad. Path time is theatrical.
      float spark=strip(D.w-signalState.a,.24)*step(.01,activity)*(1.-step(.995,signalState.a));
      c+=vec3(1.,.76,.37)*(.45*strip(r.y-.7,.2)+.23*sweep);
      c=mix(c,accent,.78*toggle+.14*high);
      c+=(accent+.5)*spark+accent*.23*high;
    }else c=mix(c,accent*1.2,toggle*.9);
  }else if(k<2.5){
    c=hue*(a+.24*lamp+.3*sweep)+vec3(.16,.18,.19)*bar;
  }else if(k<3.5){
    vec3 oil=.5+.5*cos(vec3(1.3,3.2,5.1)+Q.x*.009+Q.z*.006+v.y*8.);
    c=vec3(.045,.044,.074)+refl*.24+oil*.128;
    c+=hue*(.11*grid(Q.x/19.,.075)+.09*grid(Q.z/19.,.04)+sweep*.28);
  }else if(k<4.5){
    float lane=grid(Q.z/6.,.24)+.36*grid(Q.x/4.,.17);
    float rib=grid(Q.x/32.,.08);
    c=(.045+.14*a+.12*lane)*(hue+ice*.4)+refl*.29;
    c+=hue*(lane*.26+rib*.17+.35*sweep)*sky;
    c*=.74+.26*n.y;
    c+=accent*(.21*high+.55*toggle);
  }else if(k<5.5){
    c=mix(gold,vec3(1.,.94,.74),.18+.62*lamp)*(.43+sky*.38+sparkle*.5+.23*bar);
  }else if(k<6.5){
    c=(.16+.69*a)*mix(hue,ice,.28)*(.35+.58*n.y)+refl*.41;
    c+=hue*(sweep*.78+sparkle*.67);
    if(D.w>.5)c+=gold*.24;
  }else{

    c=mix(hue,ice,.32)*(.09+.32*a+.16*n.y)+refl*.24;
    if(k>7.5)c=gold*.24+refl*.26;
    c+=hue*(.17*sweep+.04*lift);
  }

  if(D.x>=16.){
    vec3 ember=vec3(1.,.22,.045);
    c=mix(c,ember*(.48+a*.51)+c*.49+vec3(.52,.29,.04)*sweep,ignite);
  }
  if(k>5.5&&k<9.5){
    vec3 signalTint=mix(accent,vec3(1.,.95,.82),.24);
    c+=.13*hue*high;
    c=mix(c,signalTint,min(.96,toggle*.95));
    c+=signalTint*toggle*.66;
  }
  if(k>=3.&&k<=8.&&k!=5.) c*=1.17;
  // Lift the midtones before compositing. Empty pixels keep their original black.
  c+=.31*max(vec3(0.),c*(1.-c));
  gl_FragColor=vec4(c,1.);
}`;

function drawPackage(root, mat, data, margin) {
  const T = THREE,
    V = (...v) => new T.Vector3(...v);
  const w = data.width,
    u = w / 800;
  let seed = 5;
  function rnd() {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
    return seed / 4294967296;
  }
  const parts = [];
  // Everything batch-instanced, including the polygons of the original metal10 artwork.
  function box(x, y, z, b, h, d, kind = 0, tint = 0.6, raise = 0, dir = 0, net = 0) {
    parts.push([x, y, z, b, h, d, kind, tint, raise, dir, net]);
  }
  function border(x, y, z, b, d, t, h, kind = 1, tint = 0.9, raise = 0) {
    for (const side of [-1, 1]) {
      box(x, y, z + (side * (d - t)) / 2, b, h, t, kind, tint, raise);
      box(x + (side * (b - t)) / 2, y, z, t, h, d - 2 * t, kind, tint, raise);
    }
  }
  function flush() {
    const g = new T.BoxGeometry(1, 1, 1),
      m = new T.InstancedMesh(g, mat, parts.length),
      m4 = new T.Matrix4();
    const detail = new Float32Array(parts.length * 4),
      ids = new Float32Array(parts.length);
    parts.forEach(([x, y, z, b, h, d, ...p], i) => {
      m.setMatrixAt(i, m4.makeScale(b, h, d).setPosition(x, y, z));
      ids[i] = p.pop();
      detail.set(p, i * 4);
    });
    g.setAttribute("detail", new T.InstancedBufferAttribute(detail, 4));
    g.setAttribute("signalID", new T.InstancedBufferAttribute(ids, 1));
    m.frustumCulled = false;
    root.add(m);
    parts.length = 0;
  }
  // Stepped ceramic carrier, machined edge, light leaking through the seam.
  const apron = margin,
    size = w + 2 * apron;
  box(0, -86, 0, size, 65, size);
  box(0, -126, 0, size - 42, 15, size - 42);
  box(0, -139, 0, size - 80, 11, size - 80);
  border(0, -118, 0, size + 1, size + 1, 3, 3, 1);
  border(0, -123, 0, size - 40, size - 40, 5, 4, 2, 0.98);
  border(0, -53, 0, size - 12, size - 12, 3, 1, 1, 0.55);
  border(0, -51, 0, size - 21, size - 21, 4, 3, 0);
  border(0, -51, 0, size - 32, size - 32, 1.3, 1, 2, 0.56);
  border(0, -51, 0, w + 44, w + 44, 5, 4, 0);
  border(0, -50, 0, w + 25, w + 25, 2, 1, 1, 0.75);
  box(0, -29, 0, w, 58, w, 3);
  border(0, -7, 0, w + 1, w + 1, 4, 3, 2, 0.74);
  border(0, 1, 0, w - 6, w - 6, 2.7, 3, 1);
  border(0, 1, 0, w - 12, w - 12, 1.8, 3, 2, 0.42);
  border(0, 2, 0, w - 213, w - 213, 7, 5, 0);
  border(0, 5, 0, w - 216, w - 216, 1.2, 1, 1);
  const tubes = [],
    normals = [],
    indices = [],
    bondIDs = [],
    bondDetails = [];
  function wire(start, end, slot, inbound) {
    const c = start.clone().lerp(end, 0.19),
      d = start.clone().lerp(end, 0.65);
    c.y = 78;
    d.y = 64;
    const curve = new T.CubicBezierCurve3(start, c, d, end);
    const g = new T.TubeGeometry(curve, 28, 1.85, 10, false),
      base = tubes.length / 3;
    tubes.push(...g.attributes.position.array);
    normals.push(...g.attributes.normal.array);
    for (let i = 0; i < g.attributes.uv.count; i++) {
      const u = g.attributes.uv.getX(i);
      bondDetails.push(10, 0.6, 0, inbound ? 1 - u : u);
      bondIDs.push(slot);
    }
    for (const i of g.index.array) indices.push(base + i);
    g.dispose();
  }
  for (const [a, b, s, t, slot, inbound] of data.pads) {
    const x = a,
      z = b,
      side = Math.abs(x) > Math.abs(z),
      sign = Math.sign(side ? x : z);
    const far = sign * (size / 2 - 65),
      ex = side ? far : x * 1.1,
      ez = side ? z * 1.1 : far;
    box(x, 3, z, s + 5, 6, t + 5);
    box(x, 6, z, s, 2, t, 1, 0.94, 0, 0, slot);
    box(ex, -51, ez, side ? 70 : 20, 6, side ? 20 : 70, 1, 0.83, 0, 0, slot);
    box(ex, -47, ez, 11, 4, 11, 1);
    box(x, 9, z, 9, 5, 9, 1);
    wire(V(x, 11, z), V(ex, -43, ez), slot, inbound);
    for (let j = 0; j < 5; j++) {
      const o = (j - 2) * 4;
      box(
        x + (side ? -sign * 47 : o),
        1,
        z + (side ? o : -sign * 47),
        side ? 44 : 1,
        2,
        side ? 1 : 44,
        2,
        j % 2 ? 0.21 : 0.58,
      );
    }
  }
  const g = new T.BufferGeometry();
  g.setAttribute("position", new T.Float32BufferAttribute(tubes, 3));
  g.setAttribute("normal", new T.Float32BufferAttribute(normals, 3));
  g.setAttribute("signalID", new T.Float32BufferAttribute(bondIDs, 1));
  g.setAttribute("detail", new T.Float32BufferAttribute(bondDetails, 4));
  g.setIndex(indices);
  root.add(new T.Mesh(g, mat));
  for (const [a, b, s, t, tp, slot] of data.ram) {
    const x = a,
      z = b,
      h = s < 40 ? 10 : 17;
    box(x, h / 2, z, s, h, t);
    box(x, h, z, s - 3, 2, t - 3, 4 + 16 * tp, rnd(), 0, 0, slot);
    border(x, h + 1, z, s - 1, t - 1, 1.1, 1.1, 1, 0.41);
    if (s > 40) {
      for (let i = 0; i < 8; i++) {
        const p = x + s * ((i + 0.5) / 8 - 0.5);
        box(p, h + 1.5, z, s / 8 - 2, 1, t - 12, 4, 0.17 + 0.53 * rnd(), 0, 0, slot);
        box(p, h + 2, z + t / 2 - 3, s / 8 - 3, 1, 1.65, 2, rnd());
      }
    }
  }
  flush();
  for (const [a, b, s, t, ff, tp, slot] of data.cells) {
    const q = rnd(),
      h = 2 + q * 6 + ff * 6;
    box(a, h / 2, b, s * 0.88, h, t * 0.85, 6 + 16 * tp, q, 0, ff, slot);
  }
  flush();
  for (const [k, x, z, b, d, power, tp, slot] of data.metal) {
    box(x, 13 + k * 1.7, z, b, 0.56, d, 7 + power + 16 * tp, rnd(), k * 31 * u, +(d > b), slot);
  }
  flush();
  for (const [k, x, y, slot] of data.vias) {
    box(x, 13 + (k + 0.5) * 1.7, y, 0.78, 1.7, 0.78, 9, rnd(), (k + 0.5) * 31 * u, 31 * u, slot);
  }
  if (!data.plate) {
    flush();
    return;
  }
  const [x, z, s, t] = data.plate,
    up = 258 * u;
  box(x, 30, z, s + 4, 6, t + 4, 0, 0.2, up);
  border(x, 33, z, s + 2, t + 2, 1.1, 1, 1, 0.8, up);
  border(x, 33, z, s - 3, t - 3, 0.8, 1, 2, 0.42, up);
  for (const [a, b, s, t] of data.art) box(a, 35, b, s, 4, t, 5, 1, up);
  flush();
}

// Indexed by the shared net owners, followed by observed I/O and RAM pins.
// Sample rather than accumulate. Seeking backwards must reproduce the same image.
function packageSignals(data, tables) {
  const w = 512,
    h = Math.ceil((data.signalCount + 1) / w);
  const bytes = new Uint8Array(w * h * 4);
  const texture = new THREE.DataTexture(bytes, w, h);
  let last,
    pins = [];
  function paint(slot, value, age, clock = false) {
    const i = slot * 4;
    bytes[i] = value === 1 ? 255 : 0;
    bytes[i + 1] = Math.round(255 * Math.exp(-age / 1.65));
    bytes[i + 2] = clock ? 255 : 0;
    bytes[i + 3] = Math.round(255 * Math.min(1, age / 1.5));
  }
  function sample(activity, tick) {
    bytes.fill(0);
    if (last !== activity) {
      last = activity;
      pins = data.readouts.map((name) => activity?.source?.readouts?.[name]);
    }
    for (const n of activity?.nets ?? []) {
      if (n.owner === undefined) continue;
      const { value, changed } = netValue(n, tick);
      paint(n.owner + 1, value, changed === null ? Infinity : tick - changed, n.clock);
    }
    pins.forEach((pin, i) => {
      if (!pin) return;
      const edge = pin.events[eventIndex(pin, tick)];
      paint(
        data.signalCount - pins.length + i + 1,
        edge ? edge[1] : pin.initial,
        edge ? tick - edge[0] : Infinity,
      );
    });
    if (!activity) {
      const texels = tables.netGlow.image.data;
      for (let i = 0; i < data.signalCount - data.readouts.length; i++)
        if (texels[4 * i + 3]) paint(i + 1, 1, 0);
    }
    texture.needsUpdate = true;
  }
  return { sample, texture, size: new THREE.Vector2(w, h) };
}

function packagePost() {
  const T = THREE;
  const target = new T.WebGLRenderTarget(1, 1, {
    generateMipmaps: true,
    minFilter: T.LinearMipmapLinearFilter,
  });
  target.texture.generateMipmaps = true;
  target.depthTexture = new T.DepthTexture(1, 1);
  const screen = new T.Scene(),
    ortho = new T.OrthographicCamera(-1, 1, 1, -1, 0, 1);
  const compose = new T.ShaderMaterial({
    uniforms: {
      clips: { value: new T.Vector2() },
      bloomGain: { value: 1 },
      focus: { value: 0 },
      aperture: { value: 0 },
      depth: { value: target.depthTexture },
      frame: { value: target.texture },
      fade: { value: 1 },
    },
    vertexShader: `varying vec2 coord;void main(){coord=uv;gl_Position=vec4(position.xy,0.,1.);}`,
    fragmentShader: `
    uniform sampler2D frame;
    uniform float fade,focus,aperture,bloomGain;
    uniform vec2 clips;
    uniform sampler2D depth;
    varying vec2 coord;
    void main(){
      vec2 d=coord-.5;
      float z=clips.x/(1.-texture2D(depth,coord).r*(1.-clips.x/clips.y));
      float blur=clamp(abs(1.-focus/z)*aperture-.42,0.,3.8);
      vec3 base=texture2D(frame,coord,blur).rgb;
      vec3 bloom=texture2D(frame,coord,2.).rgb*.29+texture2D(frame,coord,4.).rgb*.36+texture2D(frame,coord,6.).rgb*.35;
      vec3 result=base*.94+bloomGain*(pow(bloom,vec3(2.))*.48+bloom*.08);
      result=smoothstep(vec3(.008),vec3(1.12),result)*.49+result*.55;
      result*=1.-dot(d,d)*.56;
      result+=vec3(.008,.015,.027);
      result+=.008*(fract(sin(dot(gl_FragCoord.xy,vec2(12.97,3.74)))*3707.)-.5);
      gl_FragColor=vec4(result*fade,1.);
    }`,
  });
  screen.add(new T.Mesh(new T.PlaneGeometry(2, 2), compose));

  const u = compose.uniforms;
  return {
    render(renderer, scene, camera, { fade = 1, strength = 1, focus = 0, aperture = 0 }) {
      u.clips.value.set(camera.near, camera.far);
      u.fade.value = fade;
      u.bloomGain.value = strength;
      u.focus.value = focus;
      u.aperture.value = aperture;
      renderer.setRenderTarget(target);
      renderer.render(scene, camera);
      renderer.setRenderTarget(null);
      renderer.render(screen, ortho);
    },
    resize(w, h) {
      target.setSize(w, h);
    },
    dispose() {
      target.dispose();
      disposeMeshTree(screen);
    },
  };
}

function buildPackageScene(model, tables, context) {
  if (!model.package) return buildManufacturedScene(model, tables, context);
  const data = packageDetail(model),
    signals = packageSignals(data, tables);
  const scene = new THREE.Scene(),
    content = new THREE.Group();
  scene.background = new THREE.Color(0x020407);
  scene.add(content);
  const uniforms = {
    time: { value: 0 },
    ignite: { value: 0 },
    lift: { value: 0 },
    span: { value: data.width },
    hue: { value: new THREE.Vector3(...(data.hasTexel ? [0.015, 0.77, 1] : [1, 0.31, 0.064])) },
    levels: { value: signals.texture },
    signalSize: { value: signals.size },
  };
  const mat = new THREE.ShaderMaterial({
    vertexShader: PACKAGE_VERTEX,
    fragmentShader: PACKAGE_FRAGMENT,
    uniforms,
  });
  drawPackage(content, mat, data, model.package.margin);
  const post = packagePost();
  post.resize(context.width, context.height);
  return {
    silicon: { scene, content, uniforms },
    hasTexel: data.hasTexel,
    pickHeight: 6,
    resize: post.resize,
    view({ explode = 0, texel = 0, dieLight = 0 }) {
      uniforms.lift.value = explode;
      uniforms.ignite.value = texel;
      uniforms.time.value = (dieLight * 2 * Math.PI) / 0.86;
      return 1;
    },
    render(camera, settings) {
      signals.sample(settings.activity, settings.tick ?? 0);
      post.render(context.renderer, scene, camera, settings);
    },
    dispose() {
      signals.texture.dispose();
      disposeMeshTree(content);
      post.dispose();
    },
  };
}
