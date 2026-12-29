// La scène 3D : un seul système, une caméra qui voyage d'un monde à l'autre.
import * as T from './vendor/three.module.js';
import {RoundedBoxGeometry} from './vendor/RoundedBoxGeometry.js';

const V = (x = 0, y = 0, z = 0) => new T.Vector3(x, y, z);
const std = (color, o = {}) => new T.MeshPhysicalMaterial({color, metalness: .6, roughness: .24, clearcoat: 1, clearcoatRoughness: .18, ...o});
const put = (p, g, m, x = 0, y = 0, z = 0) => { const o = new T.Mesh(g, m); o.position.set(x, y, z); p.add(o); return o; };
const basic = (color, opacity = 1) => new T.MeshBasicMaterial({color, transparent: opacity < 1, opacity});
const ease = x => x < .5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2;
const clamp = (x, a = 0, b = 1) => Math.max(a, Math.min(b, x));
export const COLORS = ['#c4532d', '#d8a066', '#9b7a55', '#e8d3b4', '#b8432a', '#6d5646', '#d47a52', '#a98f6b'];

const HOME = {systeme: V(), puce: V(), memoire: V(-6.1, -.5, -4.5), stockage: V(6.1, .2, -4.5), energie: V(.4, 1.4, -11), thermique: V(7.4, 1.5, -11)};
const VIEW = {
  systeme: {t: V(.1, .2, -2), pos: V(0, 11.6, 18.6), off: 175, y: 14},
  puce: {t: V(0, 0, .3), pos: V(0, 9.9, 9.6), off: 165, y: -36},
  memoire: {t: HOME.memoire, pos: V(0, 2.4, 13.8), off: 150, y: -30},
  stockage: {t: HOME.stockage, pos: V(0, 6.2, 12), off: 185, y: -30},
  energie: {t: HOME.energie, pos: V(0, 1.8, 11), off: 170, y: -10},
  thermique: {t: HOME.thermique, pos: V(0, 1.6, 13.4), off: 160, y: -30},
};

export function createWorld(canvas, labelsEl, {onPick, calm, blocked}) {
  const renderer = new T.WebGLRenderer({canvas, antialias: true, alpha: true, powerPreference: 'low-power'});
  renderer.toneMapping = T.ACESFilmicToneMapping;
  const scene = new T.Scene(), camera = new T.PerspectiveCamera(35, 1.6, .1, 200);
  const picks = [];
  const pickable = (o, go) => { o.userData.go = go; picks.push(o); return o; };
  const world = {};
  for (const k in HOME) { world[k] = new T.Group(); world[k].position.copy(HOME[k]); scene.add(world[k]); }

  {
    const p = [];
    for (let i = 0; i < 700; i++) { const r = 14 + ((i * 7919) % 100) / 3, a = i * 2.39996; p.push(Math.cos(a) * r, ((i * 3571) % 200 - 100) / 8, Math.sin(a) * r - 6); }
    const g = new T.BufferGeometry(); g.setAttribute('position', new T.Float32BufferAttribute(p, 3));
    scene.add(new T.Points(g, new T.PointsMaterial({size: .05, color: '#c98a5e', transparent: true, opacity: .6})));
  }
  const links = new T.Group(); scene.add(links);
  for (const k of ['memoire', 'stockage', 'energie', 'thermique']) {
    const c = new T.QuadraticBezierCurve3(V(), HOME[k].clone().multiplyScalar(.5).add(V(0, 2, 0)), HOME[k]);
    const l = new T.Line(new T.BufferGeometry().setFromPoints(c.getPoints(60)), new T.LineDashedMaterial({color: '#a8704a', dashSize: .14, gapSize: .2, transparent: true, opacity: .45}));
    l.computeLineDistances(); links.add(l);
  }

  // Le Mac et ses apps
  const sun = new T.Group(); world.systeme.add(sun);
  pickable(put(sun, new T.SphereGeometry(1.15, 64, 48), std('#eadac4', {metalness: .95, roughness: .13})), 'puce');
  put(sun, new T.SphereGeometry(1.34, 64, 48), std('#fff', {metalness: .1, roughness: 0, transparent: true, opacity: .13, iridescence: .6, depthWrite: false}));
  const sphere = new T.SphereGeometry(1, 48, 32);
  const planets = new Map();

  function makePlanet(app, slot) {
    const R = 2.35 + slot * .4, color = COLORS[slot % COLORS.length];
    const ring = put(world.systeme, new T.TorusGeometry(R, .006, 6, 200), basic('#a8704a', .3)); ring.rotation.x = Math.PI / 2;
    const group = new T.Group(); world.systeme.add(group);
    const ball = pickable(put(group, sphere, std(color, {emissive: color, emissiveIntensity: .07})), 'app:' + app.id);
    const moons = new T.Group(); group.add(moons); moons.scale.setScalar(0);
    const kids = [0, 1, 2].map(i => {
      const h = new T.Group(); h.rotation.set(.25 - i * .18, 0, .1 * i); moons.add(h);
      const track = put(h, new T.TorusGeometry(1, .002, 6, 120), basic('#a8704a', .45)); track.rotation.x = Math.PI / 2;
      return {h, track, ball: put(h, sphere, std(i % 2 ? '#e8d3b4' : color)), orbit: 1, r: .1};
    });
    return {id: app.id, slot, R, color, ring, group, ball, moons, kids, r: .2, angle: (slot * 2.39996 + 2.9) % (Math.PI * 2), app};
  }
  function dropPlanet(p) {
    world.systeme.remove(p.ring, p.group);
    picks.splice(picks.indexOf(p.ball), 1);
    p.group.traverse(o => { if (o.material) o.material.dispose(); if (o.geometry && o.geometry !== sphere) o.geometry.dispose(); });
    p.ring.geometry.dispose(); p.ring.material.dispose();
  }
  /* Une planète garde son orbite tant que son app reste parmi les plus lourdes. */
  function syncPlanets(apps) {
    const keep = new Set(apps.slice(0, 11).map(a => a.id));
    for (const [id, p] of planets) if (!keep.has(id) && !(focusApp === id && apps.some(a => a.id === id))) { dropPlanet(p); planets.delete(id); }
    for (const a of apps.slice(0, 8)) {
      if (planets.has(a.id) || planets.size >= 8) continue;
      const used = new Set([...planets.values()].map(p => p.slot));
      let slot = 0; while (used.has(slot)) slot++;
      planets.set(a.id, makePlanet(a, slot));
    }
    if (focusApp && !planets.has(focusApp)) {
      const a = apps.find(a => a.id === focusApp);
      if (a) planets.set(a.id, makePlanet(a, planets.size));
    }
    const largest = Math.max(1, ...[...planets.values()].map(p => apps.find(a => a.id === p.id)?.memory || 0));
    for (const p of planets.values()) {
      p.app = apps.find(a => a.id === p.id) || p.app;
      p.r = .16 + .42 * Math.sqrt(p.app.memory / largest);
      p.kids.forEach((k, i) => {
        const proc = p.app.processes[i];
        k.h.visible = !!proc && p.app.count > 1;
        if (!proc) return;
        k.proc = proc;
        k.r = p.r * (.14 + .2 * Math.sqrt(proc.memory / Math.max(1, p.app.memory)));
        k.orbit = p.r * (2 + i);
        k.ball.scale.setScalar(k.r); k.track.scale.setScalar(k.orbit);
      });
    }
  }

  // La puce : un plan en relief
  const chip = world.puce; chip.scale.setScalar(.001);
  put(chip, new RoundedBoxGeometry(6.9, .24, 5.5, 3, .1), std('#3a2a22', {metalness: .7, roughness: .35}), 0, -.16, 0);
  put(chip, new RoundedBoxGeometry(7.1, .08, 5.7, 3, .04), std('#c9a277', {metalness: 1, roughness: .3}), 0, -.32, 0);
  const pin = std('#c9a277', {metalness: 1});
  for (let i = 0; i < 26; i++) for (const z of [-3, 3]) put(chip, new T.BoxGeometry(.1, .05, .3), pin, -3.25 + i * .26, -.3, z);
  let cols = [], layout = '';
  const columns = new T.Group(); chip.add(columns);
  function column(x, z, w, d) {
    put(columns, new RoundedBoxGeometry(w + .12, .05, d + .12, 2, .02), std('#6b4a37', {metalness: .5}), x, -.02, z);
    const m = std('#ead9bd', {metalness: .35, emissive: '#000'}), g = new T.BoxGeometry(w, 1, d); g.translate(0, .5, 0);
    const o = put(columns, g, m, x, 0, z); o.scale.y = .05;
    cols.push({o, m, x, z, load: 0});
  }
  function syncChip(s) {
    const P = s.cpu.performance.length, E = s.cpu.efficiency.length, key = P + ':' + E;
    if (key !== layout) {
      layout = key;
      columns.traverse(o => { o.geometry?.dispose(); o.material?.dispose(); }); columns.clear(); cols = [];
      const line = (n, z, size, perRow) => {
        const rows = Math.ceil(n / perRow);
        for (let i = 0; i < n; i++) {
          const inRow = Math.min(perRow, n - Math.floor(i / perRow) * perRow), step = Math.min(size * 1.6, 4.8 / inRow);
          column((i % perRow - (inRow - 1) / 2) * step, z + (Math.floor(i / perRow) - (rows - 1) / 2) * size * 1.25, Math.min(size, step * .72), size);
        }
      };
      line(P, -1.6, .82, 6); line(E, .15, .54, 6);
      column(0, 1.75, 4.6, .9); // GPU : macOS ne donne qu'une mesure globale
    }
    [...s.cpu.performance, ...s.cpu.efficiency, s.gpu.usage].forEach((v, i) => cols[i] && (cols[i].load = v));
  }

  // La mémoire : un réservoir
  const tank = new T.Group(); world.memoire.add(tank); const TH = 4.4, TR = 1.35;
  pickable(put(tank, new T.CylinderGeometry(TR + .16, TR + .16, TH + .1, 64, 1, true), std('#fff', {metalness: 0, roughness: 0, transparent: true, opacity: .13, side: 2, depthWrite: false, iridescence: .3})), 'memoire');
  for (const y of [-TH / 2 - .16, TH / 2 + .16]) put(tank, new T.CylinderGeometry(TR + .3, TR + .3, .2, 64), std('#b08a62', {metalness: 1, roughness: .26}), 0, y, 0);
  for (let i = 0; i <= 16; i++) { const r = put(tank, new T.TorusGeometry(TR + .17, i % 4 ? .004 : .012, 6, 90), basic('#8a5a38', i % 4 ? .22 : .6), 0, -TH / 2 + i / 16 * TH, 0); r.rotation.x = Math.PI / 2; }
  const layers = ['#c4532d', '#d8a066', '#8a6f4d'].map(c => {
    const g = new T.CylinderGeometry(TR, TR, 1, 64); g.translate(0, .5, 0);
    return {o: put(tank, g, std(c, {metalness: .35, roughness: .16, transparent: true, emissive: c, emissiveIntensity: .1})), share: 0, shown: 0};
  });
  const wave = new T.RingGeometry(0, TR, 64, 10); wave.rotateX(-Math.PI / 2);
  const surf = put(tank, wave, std('#a58660', {metalness: .45, roughness: .1, side: 2}));
  const bubbles = Array.from({length: 14}, (_, i) => put(tank, sphere, std('#ffe7c8', {transparent: true, opacity: .75, metalness: .2})));
  bubbles.forEach((b, i) => b.scale.setScalar(.025 + (i % 4) * .012));

  // Le stockage : une ville de briques
  const city = new T.Group(); world.stockage.add(city); city.position.y = -.9;
  put(city, new RoundedBoxGeometry(7, .18, 3.9, 3, .07), std('#b08a62', {metalness: .85, roughness: .34}), 0, -.18, 0);
  const brickGeo = new RoundedBoxGeometry(.22, .22, .22, 1, .035), CAP = 640;
  let towers = [], cleanK = 0, down = null;
  const spots = n => {
    const back = Math.ceil(n / 2), front = n - back;
    const row = (c, z) => Array.from({length: c}, (_, i) => [(i - (c - 1) / 2) * 1.7, z]);
    return n <= 2 ? row(n, 0) : [...row(back, -.95), ...row(front, .95)];
  };
  const side = n => n > 400 ? 7 : n > 300 ? 6 : n > 180 ? 5 : 4;
  const slot = (t, i) => V(t.x + ((i % t.side) - (t.side - 1) / 2) * .235, Math.floor(i / (t.side * t.side)) * .245 + .03,
    t.z + (Math.floor(i / t.side) % t.side - (t.side - 1) / 2) * .235);
  function syncCity(list) {
    const key = list.map(t => t.id + t.bricks).join();
    if (key === towers.key) return;
    const at = spots(list.length);
    while (towers.length > list.length) { const t = towers.pop(); city.remove(t.im); picks.splice(picks.indexOf(t.im), 1); t.m.dispose(); t.im.dispose(); }
    list.forEach((d, k) => {
      let t = towers[k];
      if (!t || t.id !== d.id) {
        if (t) { city.remove(t.im); picks.splice(picks.indexOf(t.im), 1); t.m.dispose(); t.im.dispose(); }
        const free = d.id === 'free';
        const m = std(free ? '#f4e8d4' : '#fff', free ? {transparent: true, opacity: .3, metalness: .1, depthWrite: false} : {metalness: .4, transparent: true});
        const im = new T.InstancedMesh(brickGeo, m, CAP);
        for (let i = 0; i < CAP; i++) im.setColorAt(i, new T.Color(d.color));
        city.add(im); pickable(im, 'stockage');
        t = towers[k] = {id: d.id, im, m, free, fresh: true};
      }
      Object.assign(t, {color: d.color, bricks: Math.min(CAP, d.bricks), reclaim: d.reclaim || 0, x: at[k][0], z: at[k][1], side: side(d.bricks)});
    });
    towers.key = key;
  }

  // L'énergie : une capsule qui contient la batterie
  const cap = new T.Group(); world.energie.add(cap);
  const caps = (r, h) => new T.CapsuleGeometry(r, h, 16, 64);
  pickable(put(cap, caps(1.05, 2.2), std('#fff', {metalness: .05, roughness: 0, transparent: true, opacity: .18, iridescence: .4, depthWrite: false})), 'energie');
  let liquid = null, level = -1;
  function syncBattery(percent) {
    if (percent === level) return;
    level = percent;
    if (liquid) { cap.remove(liquid); liquid.geometry.dispose(); liquid.material.dispose(); }
    const h = .02 + 2.2 * percent / 100;
    liquid = put(cap, caps(.86, h), std('#d4612f', {metalness: .55, emissive: '#8a2a0c', emissiveIntensity: .35}), 0, -1.1 + h / 2, 0);
  }
  const hoops = [-1.1, 0, 1.1].map(y => { const o = put(cap, new T.TorusGeometry(1.2, .022, 8, 100), std('#a8805c', {metalness: 1}), 0, y, 0); o.rotation.x = Math.PI / 2; return o; });
  const drops = Array.from({length: 12}, (_, i) => { const d = put(cap, sphere, std('#e8a070')); d.userData.r = .05 + i % 3 * .025; return d; });

  // La thermique : une turbine entourée de thermomètres
  const rig = new T.Group(); world.thermique.add(rig);
  const brass = std('#a8805c', {metalness: 1, roughness: .28});
  pickable(put(rig, new T.TorusGeometry(1.55, .17, 24, 100), brass), 'thermique');
  put(rig, new T.CylinderGeometry(1.5, 1.5, .08, 64), std('#3a2a22', {metalness: .7, roughness: .4}), 0, 0, -.3).rotation.x = Math.PI / 2;
  const rotor = new T.Group(); rig.add(rotor);
  const bladeShape = new T.Shape(); bladeShape.moveTo(.3, -.08);
  bladeShape.quadraticCurveTo(.85, -.34, 1.34, .12); bladeShape.lineTo(1.24, .42); bladeShape.quadraticCurveTo(.8, .06, .3, .18);
  const blade = new T.ExtrudeGeometry(bladeShape, {depth: .05, bevelEnabled: true, bevelSize: .02, bevelThickness: .02, bevelSegments: 2});
  for (let i = 0; i < 11; i++) { const b = put(rotor, blade, std('#d8a066', {metalness: .9, roughness: .22})); b.rotation.z = i / 11 * Math.PI * 2; }
  const hubMaterial = std('#e8d3b4', {emissive: '#d4612f', emissiveIntensity: 0, roughness: .15});
  put(rig, sphere, hubMaterial, 0, 0, .08).scale.setScalar(.42);
  const sparks = Array.from({length: 30}, () => { const d = put(rig, sphere, std('#e8a070', {emissive: '#d4612f', emissiveIntensity: .5})); d.visible = false; return d; });
  const TUBE = 2.5, tubes = [-3.55, -2.45, 2.45, 3.55].map(x => {
    const g = new T.Group(); g.position.set(x, 0, 0); rig.add(g);
    pickable(put(g, new T.CapsuleGeometry(.24, TUBE, 8, 32), std('#fff', {metalness: 0, roughness: 0, transparent: true, opacity: .2, iridescence: .3, depthWrite: false})), 'thermique');
    const m = std('#ead9bd', {metalness: .35, emissive: '#000'});
    const geometry = new T.CylinderGeometry(.15, .15, 1, 32); geometry.translate(0, .5, 0);
    const liquid = put(g, geometry, m, 0, -TUBE / 2, 0);
    put(g, sphere, m, 0, -TUBE / 2 - .1, 0).scale.setScalar(.3);
    for (let i = 1; i < 5; i++) put(g, new T.TorusGeometry(.25, .006, 6, 40), basic('#8a5a38', .5), 0, -TUBE / 2 + i / 5 * TUBE, 0).rotation.x = Math.PI / 2;
    return {g, liquid, m, temp: 0, shown: 0};
  });
  let spin = 0, watts = 0;
  function syncSensors(t) {
    [t?.cpu, t?.gpu, t?.ssd, t?.battery].forEach((v, i) => tubes[i].temp = v || 0);
    const fan = t?.fans?.[0];
    spin = fan && fan.rpm >= 1 ? 1.5 + Math.min(1, fan.rpm / (fan.max || 6500)) * 6 : 0;
    watts = t?.systemPower || 0;
  }

  // Thèmes et reflets
  const envs = {};
  function envScene(d) {
    const e = new T.Scene();
    e.add(new T.Mesh(new T.SphereGeometry(20, 32, 24), new T.ShaderMaterial({
      side: T.BackSide, uniforms: {a: {value: new T.Color(d ? '#2a1710' : '#7a5138')}, b: {value: new T.Color(d ? '#b9775a' : '#f3e3cc')}},
      vertexShader: 'varying vec3 p;void main(){p=position;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.);}',
      fragmentShader: 'uniform vec3 a,b;varying vec3 p;void main(){gl_FragColor=vec4(mix(a,b,smoothstep(-9.,12.,p.y)),1.);}'})));
    [['#fff4e2', d ? 5 : 4, -6, 6, 5, 6], ['#ff7a40', d ? 5 : 2.2, 7, -2, 2, 5], ['#fff', d ? 3 : 4, 3, 5, 8, 2], ['#ffd9b0', d ? 3 : 1, -2, -1, 9, 3]]
      .forEach(([c, i, x, y, z, w]) => { const m = new T.Mesh(new T.CircleGeometry(w / 2, 32), new T.MeshBasicMaterial({color: new T.Color(c).multiplyScalar(i), side: 2})); m.position.set(x, y, z); m.lookAt(0, 0, 0); e.add(m); });
    return e;
  }
  const pmrem = new T.PMREMGenerator(renderer);
  function setTheme(dark) {
    envs[dark] ||= pmrem.fromScene(envScene(dark), .04).texture;
    scene.environment = envs[dark]; renderer.toneMappingExposure = dark ? 1.15 : 1;
  }

  // Caméra et vols
  let view = 'systeme', focusApp = null, flight = null, yaw = 0, pitch = 0, zoom = 1, time = 0, arrived = 0, orbit = 0, amb = 1, sunK = 1;
  let W = 1280, H = 800, highlight = {mem: -1, disk: null}, clean = false, labels = [], data = null;
  const cur = {t: VIEW.systeme.t.clone(), pos: VIEW.systeme.pos.clone(), off: VIEW.systeme.off, y: VIEW.systeme.y};
  const focus = {systeme: 1, puce: 0, memoire: 0, stockage: 0, energie: 0, thermique: 0};
  function goal() {
    const p = view === 'app' && planets.get(focusApp);
    if (p) { const d = p.r * 9 + 3.4; return {t: p.group.position, pos: V(0, d * .68, d), off: 165, y: 0}; }
    return VIEW[view] || VIEW.systeme;
  }
  // Après quelques secondes sans manipulation, la vue revient à sa position de départ.
  const REST = 5;
  let released = 0, comeback = null;
  const hold = () => { released = time; comeback = null; };
  function settle(dt) {
    if (down || time - released < REST) return;
    if (!comeback) {
      // Au plus court, même après plusieurs tours.
      yaw = Math.atan2(Math.sin(yaw), Math.cos(yaw));
      if (Math.abs(yaw) < .002 && Math.abs(pitch) < .002 && Math.abs(zoom - 1) < .002) return;
      comeback = {yaw, pitch, zoom, p: 0};
    }
    comeback.p = calm ? 1 : Math.min(1, comeback.p + dt / 1.8);
    const left = 1 - ease(comeback.p);
    yaw = comeback.yaw * left; pitch = comeback.pitch * left; zoom = 1 + (comeback.zoom - 1) * left;
    if (comeback.p >= 1) comeback = null;
  }
  function go(next, app = null) {
    comeback = null;
    view = next; focusApp = app; highlight = {mem: -1, disk: null}; clean = false; yaw = pitch = 0; zoom = 1; arrived = time;
    if (data) syncPlanets(data.apps);
    flight = calm ? null : {from: {t: cur.t.clone(), pos: cur.pos.clone(), off: cur.off, y: cur.y}, p: 0};
    if (calm) { const to = goal(); cur.t.copy(to.t); cur.pos.copy(to.pos); cur.off = to.off; cur.y = to.y; arrived = time - 9; }
  }

  function step(dt) {
    time += dt;
    settle(dt);
    if (view !== 'app' && !calm) orbit += dt;
    const near = k => Math.min(1, dt * k);
    for (const p of planets.values()) {
      const q = p.angle + orbit * (.11 / Math.sqrt(p.R - 1.4));
      p.group.position.set(Math.cos(q) * p.R, Math.sin(q * 1.7 + p.slot) * .12, Math.sin(q) * p.R);
      const sel = view === 'app' && focusApp === p.id;
      const s = p.moons.scale.x + ((sel ? 1 : 0) - p.moons.scale.x) * near(3);
      p.moons.scale.setScalar(Math.max(.001, s)); p.moons.visible = s > .02;
      p.kids.forEach((k, j) => { const w = time * .35 + j * 2.1 + .4; k.ball.position.set(Math.cos(w) * k.orbit, 0, Math.sin(w) * k.orbit); });
      const want = p.r * (view === 'app' && !sel ? .3 : 1);
      p.ball.scale.setScalar(p.ball.scale.x + (want - p.ball.scale.x) * near(3));
      p.ball.rotation.y = time * .2; p.ring.material.opacity = view === 'app' ? .12 : .3;
    }
    const to = goal();
    if (flight) {
      const p = flight.p = Math.min(1, flight.p + dt / 1.7), e = ease(p), f = flight.from;
      cur.t.lerpVectors(f.t, to.t, e); cur.pos.lerpVectors(f.pos, to.pos, e).multiplyScalar(1 + Math.sin(e * Math.PI) * .22);
      cur.off = f.off + (to.off - f.off) * e; cur.y = f.y + (to.y - f.y) * e; if (p >= 1) flight = null;
    } else if (view === 'app') { cur.t.copy(to.t); cur.pos.copy(to.pos); }
    for (const k in focus) focus[k] += ((k === view || (k === 'systeme' && view === 'app') ? 1 : 0) - focus[k]) * (calm ? 1 : near(2.6));
    amb += ((view === 'systeme' ? 1 : 0) - amb) * (calm ? 1 : near(2.6));
    for (const k of ['memoire', 'stockage', 'energie', 'thermique']) { const sc = Math.max(focus[k], .48 * amb); world[k].scale.setScalar(Math.max(.001, sc)); world[k].visible = sc > .02; }
    chip.scale.setScalar(Math.max(.001, focus.puce)); chip.visible = focus.puce > .02;
    world.systeme.scale.setScalar(Math.max(.001, focus.systeme)); world.systeme.visible = focus.systeme > .02;
    links.visible = view === 'systeme';
    const since = calm ? 99 : time - arrived, grow = d => ease(clamp((since - d) / 1.1));

    const cold = new T.Color('#ead9bd'), mid = new T.Color('#e0893f'), hot = new T.Color('#b92f18');
    if (chip.visible) cols.forEach((c, i) => {
      const h = .08 + c.load / 100 * 1.9 * (view === 'puce' ? grow(.5 + i * .04) : 1);
      c.o.scale.y += (h - c.o.scale.y) * near(5);
      const col = c.load < 45 ? cold.clone().lerp(mid, c.load / 45) : mid.clone().lerp(hot, clamp((c.load - 45) / 35));
      c.m.color.lerp(col, near(4)); c.m.emissive.copy(c.m.color).multiplyScalar(c.load / 400);
    });

    const fill = view === 'memoire' ? grow(.6) : 1; let top = -TH / 2;
    layers.forEach((l, i) => {
      l.shown += (l.share - l.shown) * near(3);
      const h = Math.max(.001, l.shown * TH * fill - .025);
      l.o.position.y = top; l.o.scale.y = h; l.base = top; l.height = h; top += l.shown * TH * fill;
      l.o.material.opacity += ((highlight.mem < 0 || highlight.mem === i ? .97 : .22) - l.o.material.opacity) * near(6);
    });
    surf.position.y = top + .015;
    const wp = wave.attributes.position;
    if (world.memoire.visible) for (let i = 0; i < wp.count; i++) { const x = wp.getX(i), z = wp.getZ(i), r = Math.hypot(x, z) / TR; wp.setY(i, calm ? 0 : (Math.sin(x * 3 + time * 2.2) + Math.cos(z * 2.6 - time * 1.7)) * .045 * (1 - r * r * r * r)); }
    wp.needsUpdate = world.memoire.visible; if (view === 'memoire') wave.computeVertexNormals();
    bubbles.forEach((b, i) => { const k = (time * .14 + i * .137) % 1, a = i * 2.4; b.position.set(Math.cos(a) * TR * 1.02, -TH / 2 + k * (top + TH / 2), Math.sin(a) * TR * 1.02); });
    tank.rotation.y = Math.sin(time * .2) * .15;

    cleanK += ((clean ? 1 : 0) - cleanK) * near(2);
    const M = new T.Matrix4(), Q = new T.Quaternion(), scale = V();
    const freeTower = towers.find(t => t.free);
    let landed = 0;
    if (world.stockage.visible) towers.forEach((t, k) => {
      for (let i = 0; i < t.bricks; i++) {
        const p = slot(t, i); let s = 1;
        if (view === 'stockage') { const g = grow(.45 + k * .09 + (i / Math.max(1, t.bricks)) * .5); p.y += (1 - g) * 3.5; s = g; }
        const up = i - (t.bricks - t.reclaim);
        if (up >= 0 && freeTower) {
          const e = ease(clamp(cleanK * 1.6 - (1 - up / t.reclaim) * .6));
          p.lerp(slot(freeTower, freeTower.bricks + landed++), e); p.y += Math.sin(e * Math.PI) * 2.2;
          t.im.setColorAt(i, new T.Color(t.color).lerp(new T.Color('#f4e8d4'), e));
        } else if (!t.free) t.im.setColorAt(i, new T.Color(t.color));
        t.im.setMatrixAt(i, M.compose(p, Q, scale.setScalar(Math.max(.001, s))));
      }
      t.im.count = t.bricks; t.im.instanceMatrix.needsUpdate = true; t.im.instanceColor.needsUpdate = true;
      t.im.boundingSphere = null;
      const o = !highlight.disk || highlight.disk === t.id ? (t.free ? .34 : 1) : (t.free ? .06 : .16);
      t.m.opacity += (o - t.m.opacity) * near(6);
    });
    city.rotation.y = calm ? 0 : Math.sin(time * .18) * .1;

    cap.rotation.set(.1, time * .22, 0);
    hoops.forEach((h, i) => h.position.y = [-1.1, 0, 1.1][i] + Math.sin(time * 1.3 + i * 1.6) * .12);
    drops.forEach((d, i) => { const w = (time * .24 + i / 12) % 1; d.position.set(Math.cos(i * 2.4 + time * .3) * 1.65, -2.1 + w * 4.2, Math.sin(i * 2.4 + time * .3) * 1.65); d.scale.setScalar(Math.max(.001, Math.sin(w * Math.PI) * d.userData.r)); });
    const heat = view === 'thermique' ? grow(.6) : 1;
    tubes.forEach((t, i) => {
      // Échelle de 20 à 105 °C.
      t.shown += (clamp((t.temp - 20) / 85) - t.shown) * near(3);
      t.liquid.scale.y = Math.max(.02, t.shown * TUBE * heat);
      const k = clamp((t.temp - 35) / 55), col = k < .5 ? cold.clone().lerp(mid, k * 2) : mid.clone().lerp(hot, k * 2 - 1);
      t.m.color.lerp(col, near(4)); t.m.emissive.copy(t.m.color).multiplyScalar(k * .3);
    });
    if (!calm) rotor.rotation.z -= dt * spin;
    hubMaterial.emissiveIntensity += (clamp(watts / 60) - hubMaterial.emissiveIntensity) * near(2);
    const lively = Math.min(sparks.length, Math.round(watts / 2));
    sparks.forEach((d, i) => {
      d.visible = i < lively;
      const a = i * 2.39996 + time * (.25 + watts / 90), r = 1.86 + (i % 3) * .09;
      d.position.set(Math.cos(a) * r, Math.sin(a) * r, .1); d.scale.setScalar(.025 + (i % 4) * .008);
    });
    rig.rotation.y = calm ? 0 : Math.sin(time * .2) * .12;

    sun.rotation.y = time * .08;
    sunK += ((view === 'app' ? .25 : 1) - sunK) * near(3); sun.scale.setScalar(sunK * (1 + Math.sin(time * 1.6) * .012));

    const off = cur.pos.clone().multiplyScalar(zoom), r = off.length();
    const ph = Math.acos(off.y / r), th = Math.atan2(off.x, off.z) + yaw + (calm ? 0 : Math.sin(time * .13) * .035);
    camera.position.setFromSphericalCoords(r, clamp(ph + pitch, .15, 1.55), th).add(cur.t); camera.lookAt(cur.t);
    camera.aspect = W / H;
    // Sur un grand écran, la scène grandit un peu sans remplir toute la hauteur.
    camera.fov = 2 * Math.atan(Math.tan(35 * Math.PI / 360) * (H > 800 ? Math.sqrt(H / 800) : H / 800)) * 180 / Math.PI;
    camera.setViewOffset(W, H, cur.off, cur.y, W, H); camera.updateProjectionMatrix(); camera.updateMatrixWorld();
  }

  // Étiquettes attachées aux objets
  function setLabels(list) {
    labels = list;
    labelsEl.replaceChildren(...list.map(l => { const e = document.createElement('div'); e.className = 'lab'; e.appendChild(document.createElement('div')); l.el = e; l.last = null; return e; }));
  }
  // Chaque étiquette cherche une place libre près de son objet ; sinon elle s'efface.
  function placeLabels() {
    const shown = calm ? 1 : clamp((time - arrived - 1.1) * 2.2);
    labelsEl.style.opacity = shown;
    scene.updateMatrixWorld();
    const focal = H / 2 / Math.tan(camera.fov * Math.PI / 360);
    const disc = (id, object, radius) => {
      const at = object.getWorldPosition(V()), far = at.distanceTo(camera.position), v = at.project(camera);
      return {id, far, x: (v.x + 1) * W / 2, y: (1 - v.y) * H / 2, r: radius * focal / far};
    };
    const discs = [];
    if (view === 'systeme' || view === 'app') {
      discs.push(disc('sun', sun, 1.3 * sun.scale.x * world.systeme.scale.x));
      for (const p of planets.values()) discs.push(disc(p.id, p.ball, p.ball.scale.x * world.systeme.scale.x));
      // Les satellites de l'app ouverte comptent aussi.
      const open = view === 'app' && planets.get(focusApp);
      if (open) open.kids.forEach((k, i) => k.h.visible && discs.push(disc('moon' + i, k.ball, k.r * open.moons.scale.x)));
    }
    const taken = blocked();
    const free = (box, own, pad) => box[0] > 8 && box[2] < W - 8 && box[1] > 36 && box[3] < H - 8
      && !taken.some(o => box[0] < o[2] + pad && box[2] > o[0] - pad && box[1] < o[3] + pad && box[3] > o[1] - pad)
      && !discs.some(d => Math.hypot(d.x - clamp(d.x, box[0], box[2]), d.y - clamp(d.y, box[1], box[3])) < d.r * (d.id === own ? .92 : .8) + pad);
    for (const l of labels) {
      const p = l.pos(), html = p ? l.html() : '';
      if (l.last !== html) { l.el.firstChild.innerHTML = l.last = html; l.w = 0; }
      if (!p || !html) { l.el.style.visibility = 'hidden'; continue; }
      if (!l.w) { l.w = l.el.offsetWidth; l.h = l.el.offsetHeight; }
      const v = p.project(camera), x = (v.x + 1) * W / 2, y = (1 - v.y) * H / 2, {w, h} = l;
      const own = discs.find(d => d.id === l.id), r = own ? own.r : 0;
      // Une planète passée derrière la puce ne garde pas son nom par-dessus.
      const sunDisc = discs[0], hidden = own && sunDisc && own.far > sunDisc.far && Math.hypot(own.x - sunDisc.x, own.y - sunDisc.y) < sunDisc.r;
      // Autour d'une planète : dessous, dessus, à droite, à gauche. Ailleurs : autour du point d'ancrage.
      const spots = own ? [[own.x - x, own.y + r + h / 2 + 1 - y], [own.x - x, own.y - r - h / 2 - 1 - y],
        [own.x + r + w / 2 + 6 - x, own.y - y], [own.x - r - w / 2 - 6 - x, own.y - y], [own.x - x, own.y + r + h * 1.4 - y]]
        : [[0, 0], [0, h * .8], [0, -h], [w * .7, 0], [-w * .7, 0], [0, h * 1.7], [0, -2 * h]];
      const box = ([dx, dy]) => [x + dx - w / 2, y + dy - h / 2, x + dx + w / 2, y + dy + h / 2];
      // On garde la place précédente tant qu'elle reste libre, pour éviter les sauts.
      let pick = free(box(spots[0]), l.id, 4) ? 0 : l.spot !== undefined && spots[l.spot] && free(box(spots[l.spot]), l.id, -1) ? l.spot : spots.findIndex(s => free(box(s), l.id, 0));
      const visible = !hidden && pick >= 0 && v.z < 1;
      if (pick < 0) pick = 0;
      l.spot = pick;
      const [tx, ty] = spots[pick];
      l.dx = l.dx === undefined || calm ? tx : l.dx + (tx - l.dx) * .3;
      l.dy = l.dy === undefined || calm ? ty : l.dy + (ty - l.dy) * .3;
      l.el.style.transform = `translate(${(x + l.dx).toFixed(1)}px,${(y + l.dy).toFixed(1)}px)`;
      l.el.style.visibility = 'visible';
      l.el.style.opacity = visible ? 1 : 0;
      if (visible) taken.push(box(spots[pick]));
    }
  }

  // Souris : tourner, zoomer, choisir
  const ray = new T.Raycaster(); down = null;
  const hit = e => {
    const r = canvas.getBoundingClientRect();
    ray.setFromCamera(new T.Vector2((e.clientX - r.left) / r.width * 2 - 1, 1 - (e.clientY - r.top) / r.height * 2), camera);
    for (const h of ray.intersectObjects(picks, false)) {
      let ok = true; for (let p = h.object; p; p = p.parent) if (!p.visible) ok = false;
      if (ok) return h.object.userData.go;
    }
  };
  canvas.addEventListener('pointerdown', e => { hold(); down = {x: e.clientX, y: e.clientY, yaw, pitch, moved: false}; canvas.setPointerCapture(e.pointerId); });
  canvas.addEventListener('pointermove', e => {
    if (down) {
      hold();
      const dx = e.clientX - down.x, dy = e.clientY - down.y;
      if (Math.hypot(dx, dy) > 5) { down.moved = true; canvas.classList.add('drag'); }
      if (down.moved) { yaw = down.yaw - dx * .006; pitch = clamp(down.pitch - dy * .004, -.7, .6); }
    } else { const h = hit(e); canvas.classList.toggle('point', !!h && h !== view); }
  });
  canvas.addEventListener('pointercancel', () => { canvas.classList.remove('drag'); hold(); down = null; });
  canvas.addEventListener('pointerup', e => { hold(); canvas.classList.remove('drag'); if (down && !down.moved) { const h = hit(e); if (h && h !== view) onPick(h); } down = null; });
  canvas.addEventListener('wheel', e => { e.preventDefault(); hold(); zoom = clamp(zoom * Math.exp(e.deltaY * (e.ctrlKey ? .01 : .0012)), .55, 1.6); }, {passive: false});

  return {
    go, setTheme, setLabels,
    setData(d) { data = d; syncSensors(d.snapshot.sensors); syncPlanets(d.apps); syncChip(d.snapshot); syncCity(d.towers); syncBattery(d.snapshot.battery?.percent ?? 100);
      const m = d.snapshot.memory; [m.app, m.wired, m.compressed].forEach((v, i) => layers[i].share = v / m.total); },
    highlight(h) { Object.assign(highlight, h); }, setClean(v) { clean = v; },
    resize(w, h, ratio) { W = w; H = h; renderer.setPixelRatio(ratio); renderer.setSize(w, h, false); },
    frame(dt) { step(dt); renderer.render(scene, camera); placeLabels(); },
    // Images par seconde utiles : 60 pour ce qui bouge vite, 15 quand rien ne presse.
    rate() {
      if (flight || comeback || down?.moved || (view === 'thermique' && spin && !calm)) return 60;
      return spin && view === 'systeme' && !calm ? 30 : 15;
    },
    // ancres pour les étiquettes
    planet: id => { const p = planets.get(id); return p && p.group.getWorldPosition(V()).add(V(0, -p.r - .4, 0)); },
    planetIds: () => [...planets.keys()],
    moon: (id, i) => { const k = planets.get(id)?.kids[i]; return k?.h.visible ? k.ball.getWorldPosition(V()).add(V(0, (i % 2 ? 1 : -1) * (k.r + .17), 0)) : null; },
    tube: i => world.thermique.localToWorld(V(tubes[i].g.position.x, -TUBE / 2 - .72, 0)),
    turbine: y => world.thermique.localToWorld(V(0, y, 0)),
    home: (k, y) => HOME[k].clone().add(V(0, y, 0)),
    chipPoint: (x, y, z) => chip.localToWorld(V(x, y, z)),
    column: i => cols[i] && chip.localToWorld(V(cols[i].x, cols[i].o.scale.y + .22, cols[i].z)),
    layer: i => { const l = layers[i]; return l?.base === undefined ? null : world.memoire.localToWorld(V(-2.35, l.base + l.height / 2, 0)); },
    tankPoint: (x, f) => world.memoire.localToWorld(V(x, -TH / 2 + f * TH, 0)),
    tower: id => { const t = towers.find(t => t.id === id); if (!t) return null;
      return city.localToWorld(t.z <= 0 ? V(t.x, Math.ceil(t.bricks / (t.side * t.side)) * .245 + .5, t.z) : V(t.x, -.28, 2.2)); },
  };
}
