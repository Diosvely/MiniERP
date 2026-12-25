import {
  AmbientLight, BoxGeometry, CanvasTexture, Color, CylinderGeometry, DirectionalLight, ExtrudeGeometry, Group, HemisphereLight,
  InstancedMesh, MathUtils, Matrix4, Mesh, MeshPhysicalMaterial, MeshStandardMaterial, NeutralToneMapping, PCFSoftShadowMap,
  PerspectiveCamera, PlaneGeometry, PMREMGenerator, Quaternion, Raycaster, Scene, ShadowMaterial, Shape, SphereGeometry,
  SRGBColorSpace, Euler, Vector2, Vector3, WebGLRenderer,
} from 'three'
import { OrbitControls } from 'three/addons/controls/OrbitControls.js'
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js'
import { RoomEnvironment } from 'three/addons/environments/RoomEnvironment.js'
import { CASH, LEAVES, RESULT } from '../balance3d'

// v1.1.0 · LA MAQUETA DEL BALANCE (ADR 0112): un balancín con dos torres. Solo dibuja lo que le da balance3d.js; no hace
// cuentas ni sabe de idiomas. Se descarga al pulsar «Ver en 3D», nunca antes.
//   createBalanceScene({ canvas, labels, signs, onPick }) → { show, dispose }
//   show({ model, view, flow, tags }): tags = [{ id, codes | mass | hole | wc, side, name, amount, alert }]
const MASS_COLOR = { AC: '#ffc21a', ANC: '#12b5a6', PN: '#9be04a', PNC: '#ffa3b4', PC: '#f0402f' }
const LEAF_COLOR = {
  'AC.VI': '#ffd012', 'AC.V': '#ffffff', 'AC.IV': '#ffe58a', 'AC.III': '#ffe58a', 'AC.II.1': '#ff9a1f', 'AC.II.2': '#ffb65c',
  'AC.II.3': '#ffcf94', 'AC.I': '#f56200', 'ANC.VI': '#bdeee8', 'ANC.V': '#7fdcd1', 'ANC.IV': '#5fd0c4', 'ANC.III': '#0d8f84',
  'ANC.II': '#12b5a6', 'ANC.I': '#3fd3c5', 'PC.V': '#ffb9ae', 'PC.IV.2': '#c92318', 'PC.IV.1': '#f0402f', 'PC.III': '#ff9b8c',
  'PC.II.3': '#ff8d7d', 'PC.II.2': '#ff7a68', 'PC.II.1': '#ff7a68', 'PC.I': '#a81c13', 'PNC.V': '#ffe3e9', 'PNC.IV': '#ffd0da',
  'PNC.III': '#ffbcc9', 'PNC.II.3': '#ffb0bf', 'PNC.II.2': '#ff93a8', 'PNC.II.1': '#ffa3b4', 'PNC.I': '#f58ba0',
  'PN.A1.I': '#c8f560', 'PN.A1.II': '#b4e850', 'PN.A1.VI': '#a5dc48', 'PN.A1.III': '#6fc03a', 'PN.A1.V': '#5bb03a',
  'PN.A2': '#4aa83c', 'PN.A1.VII': '#86d63a',
}
const PIVOT = 1.15, X = 3.3, WIDTH = 3.1, DEPTH = 2.3, BASE = 0.2, HEIGHT = 6.5, COINS = 26
const V = (x, y, z) => new Vector3(x, y, z)
const SHOTS = {
  all: { aim: V(0, 4.1, 0), dir: V(-0.2, 0.13, 1), w: 21, h: 9.6 },
  sim: { aim: V(1.4, 4.1, 0), dir: V(-0.12, 0.13, 1), w: 23, h: 10.2 },
}
const ease = (k) => (k < 0.5 ? 4 * k * k * k : 1 - (-2 * k + 2) ** 3 / 2)

export function createBalanceScene({ canvas, labels, signs, onPick }) {
  const calm = matchMedia('(prefers-reduced-motion:reduce)').matches
  const renderer = new WebGLRenderer({ canvas, antialias: true })
  renderer.setPixelRatio(Math.min(devicePixelRatio, 2))
  renderer.shadowMap.enabled = true
  renderer.shadowMap.type = PCFSoftShadowMap
  renderer.toneMapping = NeutralToneMapping
  const scene = new Scene()
  scene.background = new Color('#1257b8')
  const pmrem = new PMREMGenerator(renderer), room = new RoomEnvironment()
  const envMap = pmrem.fromScene(room, 0.04)
  scene.environment = envMap.texture
  scene.environmentIntensity = 0.7
  room.dispose(); pmrem.dispose()
  const camera = new PerspectiveCamera(28, 1, 0.5, 200)
  const controls = new OrbitControls(camera, canvas)
  Object.assign(controls, { enableDamping: true, enablePan: false, minDistance: 6, maxDistance: 90, maxPolarAngle: 1.52 })
  const sun = new DirectionalLight('#fff3dc', 2.7)
  sun.position.set(-8, 17, 14); sun.castShadow = true; sun.shadow.mapSize.set(2048, 2048)
  Object.assign(sun.shadow.camera, { left: -15, right: 15, top: 13, bottom: -11, near: 1, far: 60 })
  Object.assign(sun.shadow, { bias: -0.0004, normalBias: 0.03, radius: 5 })
  scene.add(sun, new HemisphereLight('#dfeaff', '#1257b8', 0.7), new AmbientLight('#ffffff', 0.05))

  const mat = (color, roughness = 0.6, extra = {}) => new MeshStandardMaterial({ color, roughness, ...extra })
  const M = { floor: mat('#0f55bd', 0.9), line: mat('#6fa4ee', 0.9), white: mat('#ffffff', 0.45), navy: mat('#0c2148', 0.5),
    teal: mat('#12b5a6', 0.45), steel: mat('#c6d0de', 0.25, { metalness: 0.85 }), glass: mat('#15284a', 0.1, { metalness: 0.4 }) }
  const add = (geo, material, x, y, z, parent = scene) => {
    const m = new Mesh(geo, material)
    m.position.set(x, y, z); m.castShadow = m.receiveShadow = true; parent.add(m)
    return m
  }
  const box = (w, h, d, r = 0.05) => new RoundedBoxGeometry(w, h, d, 3, Math.min(r, w / 2.1, h / 2.1, d / 2.1))
  const rod = (a, b, h, n = 40) => new CylinderGeometry(a, b, h, n)
  const outline = (pts) => new Shape(pts.map(([x, y]) => new Vector2(x, y)))
  function sign(text, w, h, x, y, z, parent, px = 100) {
    const c = document.createElement('canvas'); c.width = 640; c.height = Math.round((640 * h) / w)
    const g = c.getContext('2d')
    Object.assign(g, { fillStyle: '#fff', textAlign: 'center', textBaseline: 'middle', font: `800 ${px}px system-ui, "Segoe UI", sans-serif` })
    g.fillText(text, 320, c.height / 2 + px * 0.05, 600)
    const map = new CanvasTexture(c); map.colorSpace = SRGBColorSpace; map.anisotropy = 8
    const m = new Mesh(new PlaneGeometry(w, h), new MeshStandardMaterial({ map, transparent: true, roughness: 0.6 }))
    m.position.set(x, y, z); parent.add(m)
  }
  const ground = new Mesh(new PlaneGeometry(240, 240), new ShadowMaterial({ color: '#04204f', opacity: 0.5 }))
  ground.rotation.x = -Math.PI / 2; ground.position.y = -0.3; ground.receiveShadow = true; scene.add(ground)
  add(box(25, 0.3, 12, 0.14), M.floor, 0, -0.15, -0.6)
  add(new BoxGeometry(22.5, 0.012, 0.09), M.line, 0, 0.004, 3.2).castShadow = false

  // Al fondo, la empresa (lo que tiene) y el banco (uno de los que ponen el dinero)
  const firm = new Group(); firm.position.set(-9, 0, -4); firm.rotation.y = 0.25; scene.add(firm)
  add(box(4, 2.2, 2.6, 0.06), M.white, 0, 1.1, 0, firm); add(box(4.3, 0.22, 2.9, 0.06), M.teal, 0, 2.3, 0, firm)
  add(box(1.9, 1.5, 0.08, 0.03), M.steel, -0.7, 0.76, 1.3, firm)
  for (let i = 1; i < 5; i++) add(new BoxGeometry(1.9, 0.02, 0.1), M.navy, -0.7, i * 0.3, 1.31, firm)
  add(box(0.8, 0.7, 0.08, 0.03), M.glass, 1.15, 1.1, 1.3, firm)
  add(box(3.1, 0.62, 0.14, 0.05), M.navy, 0, 2.75, 1.2, firm); sign(signs.firm, 2.9, 0.55, 0, 2.75, 1.29, firm, 92)
  const bank = new Group(); bank.position.set(9, 0, -4); bank.rotation.y = -0.25; scene.add(bank)
  add(box(4.2, 0.3, 3, 0.04), M.steel, 0, 0.15, 0, bank); add(box(3.3, 1.7, 2, 0.04), M.white, 0, 1.15, -0.2, bank)
  for (const x of [-1.4, -0.47, 0.47, 1.4]) add(rod(0.15, 0.17, 1.7, 24), M.white, x, 1.15, 1.1, bank)
  add(box(4, 0.55, 2.8, 0.05), M.navy, 0, 2.28, 0, bank); sign(signs.bank, 2.4, 0.5, 0, 2.28, 1.41, bank, 105)
  add(new ExtrudeGeometry(outline([[-2, 0], [2, 0], [0, 0.85]]), { depth: 2.6, bevelEnabled: false }), M.white, 0, 2.55, -1.3, bank)

  // El balancín: lo que pesa va dentro del grupo y se inclina con él
  add(new ExtrudeGeometry(outline([[-1.05, 0], [1.05, 0], [0.16, PIVOT - 0.1], [-0.16, PIVOT - 0.1]]),
    { depth: 1.8, bevelEnabled: true, bevelSize: 0.05, bevelThickness: 0.05 }), M.teal, 0, 0.03, -0.9)
  const lamp = new MeshStandardMaterial({ emissiveIntensity: 1.1 })
  add(new SphereGeometry(0.2, 28, 20), lamp, 0, 0.42, 1).castShadow = false
  const beam = new Group(); beam.position.y = PIVOT; scene.add(beam)
  add(box(11.6, 0.2, 2.9, 0.08), M.white, 0, 0, 0, beam)
  for (const s of [-1, 1]) add(box(WIDTH + 0.5, 0.1, 2.75, 0.04), M.navy, s * X, 0.14, 0, beam)
  add(rod(0.17, 0.17, 3.1, 28), M.steel, 0, -0.02, 0, beam).rotation.x = Math.PI / 2

  const cube = box(WIDTH, 1, DEPTH, 0.07)
  const blocks = LEAVES.map(({ code, mass, side }) => {
    const own = new Color(LEAF_COLOR[code] ?? MASS_COLOR[mass])
    const mesh = add(cube, new MeshPhysicalMaterial({ color: own, roughness: 0.28, clearcoat: 0.7, clearcoatRoughness: 0.15 }), side * X, 0, 0, beam)
    mesh.userData.code = code
    return { code, mass, side, own, mesh, v: 0, from: 0, to: 0, t0: 0, d: 0, y: 0, fresh: false }
  })
  const byCode = Object.fromEntries(blocks.map((b) => [b.code, b]))
  // Los huecos: lo que se han comido las pérdidas o lo que falta para llegar a lo que se debe. Cristal rojo, sin peso
  const holeMat = new MeshPhysicalMaterial({ color: '#ff4b3e', emissive: '#ff2a1c', emissiveIntensity: 0.45, transparent: true, opacity: 0.5, roughness: 0.2, depthWrite: false })
  const holes = [-1, 1].map((side) => {
    const mesh = add(cube, holeMat, side * X, 0, 0, beam); mesh.castShadow = false
    return { side, mesh, v: 0, to: 0, y: 0 }
  })
  const wcBar = add(box(0.5, 1, 0.5, 0.1), new MeshPhysicalMaterial({ color: '#c8f560', roughness: 0.25, clearcoat: 1 }), 0, 0, 0.6, beam)
  const guides = [0, 1].map(() => { const g = add(new BoxGeometry(1, 0.05, 0.05), M.white, 0, 0, 1.18, beam); g.castShadow = false; return g })
  const coins = new InstancedMesh(box(0.3, 0.3, 0.3, 0.06), new MeshPhysicalMaterial({ color: '#ffd012', roughness: 0.2, clearcoat: 1 }), COINS)
  coins.frustumCulled = false; coins.castShadow = true; beam.add(coins)

  let W = 1, H = 1, flight = null, shot = SHOTS.all, shift = null, clock = 0, tView = 0, last = 0, frameId = 0
  let model = null, view = 'sides', tags = [], trips = [], tTrip = 0, tilt = 0, speed = 0, wcV = 0, unit = 1, unitTo = 1, tagsFrom = 0, touching = false
  const narrow = () => W / H < 0.9

  /* ---------- Cámara ---------- */
  function goal(s) {
    const n = narrow(), tan = Math.tan((camera.fov * Math.PI) / 360), w = n ? 11.6 : s.w
    const dist = Math.max(s.h / 2 / tan / (n ? 0.5 : 0.68), w / 2 / tan / (W / H) / 0.94)
    const aim = s.aim.clone(); if (n) aim.x = 0
    return { aim, pos: aim.clone().addScaledVector(s.dir.clone().normalize(), dist) }
  }
  function frameShot(s, seconds) {
    shot = s; const g = goal(s)
    if (!seconds || calm) { camera.position.copy(g.pos); controls.target.copy(g.aim); flight = null; return }
    flight = { p0: camera.position.clone(), a0: controls.target.clone(), ...g, t0: clock, d: seconds }
  }
  function lift(k) {   // sube la maqueta para dejar sitio al rótulo
    const y = narrow() ? (shot === SHOTS.sim ? -0.04 : 0.1) : shot === SHOTS.sim ? 0.13 : 0.1
    shift = shift === null ? y : shift + (y - shift) * k
    camera.setViewOffset(W, H, 0, H * shift, W, H)
  }
  function resize() {
    W = innerWidth; H = innerHeight
    renderer.setSize(W, H, false); camera.aspect = W / H
    frameShot(shot, 0); shift = null; lift(1)
  }

  /* ---------- Colores ---------- */
  const off = new Color('#2f6bc4'), massColor = Object.fromEntries(Object.entries(MASS_COLOR).map(([k, c]) => [k, new Color(c)]))
  const lime = new Color('#c8f560'), red = new Color('#ff4b3e')
  function colorOf(b) {
    if (view === 'sides') return b.side < 0 ? massColor.AC : massColor.PN
    if (view === 'assets') return b.side < 0 ? massColor[b.mass] : off
    if (view === 'origin') return b.side > 0 ? massColor[b.mass] : off
    if (view === 'wc') return b.mass === 'AC' || b.mass === 'PC' ? massColor[b.mass] : off
    if (view === 'result') return b.code === RESULT || b.code === CASH ? b.own : off
    return b.own
  }

  /* ---------- Etiquetas (HTML encima del lienzo) ---------- */
  const chips = new Map()
  function chip(tag) {
    let c = chips.get(tag.id)
    if (!c) {
      const el = document.createElement('button'); el.type = 'button'
      el.append(document.createElement('span'), document.createElement('b'))
      el.addEventListener('click', () => onPick(c.tag))
      labels.append(el); c = { el }; chips.set(tag.id, c)
    }
    if (c.tag !== tag) {
      c.tag = tag
      c.el.className = `b3d-eti${tag.alert ? ' mal' : ''}${tag.pick ? ' toca' : ''}`; c.el.disabled = !tag.pick
      const code = tag.codes?.length === 1 && tag.codes[0], tone = code ? LEAF_COLOR[code] ?? MASS_COLOR[code.split('.')[0]] : MASS_COLOR[tag.mass]
      c.el.style.setProperty('--tono', tag.alert ? 'transparent' : tone ?? 'transparent')   // la raya del color de su bloque
      c.el.firstChild.textContent = tag.name; c.el.lastChild.textContent = tag.amount ?? ''
    }
    return c
  }
  const massSpan = (key) => {
    const bs = blocks.filter((b) => b.mass === key), end = bs.at(-1)
    return [bs[0].y, end.y + end.v * unit]
  }
  function tagY(tag) {
    if (tag.wc) return Math.max(massSpan('AC')[1], massSpan('PC')[1]) + 0.42
    if (tag.hole) { const h = holes.find((x) => x.side === tag.side); return h.y + (h.v * unit) / 2 }
    if (tag.mass) { const [a, b] = massSpan(tag.mass); return (a + b) / 2 }
    if (tag.codes) { const bs = tag.codes.map((c) => byCode[c]); return bs.reduce((s, b) => s + b.y + (b.v * unit) / 2, 0) / bs.length }
    return Math.max(0.5, blocks.reduce((s, b) => s + (b.side === tag.side ? b.v * unit : 0), 0) / 2)
  }
  const p = V(0, 0, 0)
  function placeLabels() {
    const seen = new Set(), n = narrow(), placed = []
    if (clock > tagsFrom) for (const tag of tags) {
      const c = chip(tag); seen.add(tag.id)
      p.set(tag.side * (n ? X : X + WIDTH / 2 + 0.12), tagY(tag) + BASE, tag.side ? DEPTH / 2 : 0.9)
      beam.localToWorld(p).project(camera)
      placed.push({ c, side: tag.side, x: ((p.x + 1) / 2) * W, y: ((1 - p.y) / 2) * H, w: c.el.offsetWidth, h: c.el.offsetHeight + 4 })
    }
    for (const side of [-1, 1]) {   // si dos etiquetas se pisan, se separan
      const s = placed.filter((x) => x.side === side).sort((a, b) => a.y - b.y)
      for (let k = 0; k < 60; k++) for (let i = 1; i < s.length; i++) {
        const f = (s[i].h + s[i - 1].h) / 2 - (s[i].y - s[i - 1].y)
        if (f > 0) { s[i].y += f / 2; s[i - 1].y -= f / 2 }
      }
    }
    for (const q of placed) {
      let x = q.side === 0 || n ? q.x - q.w / 2 : q.side < 0 ? q.x - q.w : q.x
      x = Math.max(6, Math.min(W - q.w - 6, x))
      q.c.el.style.transform = `translate(${x}px,${q.y - q.h / 2}px)`
    }
    for (const [id, c] of chips) c.el.classList.toggle('ver', seen.has(id))
  }

  /* ---------- Bucle ---------- */
  const m4 = new Matrix4(), q4 = new Quaternion(), eu = new Euler(), a3 = V(0, 0, 0), b3 = V(0, 0, 0), c3 = V(0, 0, 0), size = V(1, 1, 1)
  function drawCoins() {
    for (let i = 0; i < COINS; i++) {
      let s = 0
      const f = trips[i % (trips.length || 1)], k = (clock - tTrip - i * 0.045) / 0.95
      if (f && k > 0 && k < 1) {
        const a = byCode[f[0]], b = byCode[f[1]], u = ease(k), arc = Math.sin(Math.PI * u)
        a3.set(a.side * X, BASE + a.y + (a.v * unit) / 2, DEPTH / 2); b3.set(b.side * X, BASE + b.y + (b.v * unit) / 2, DEPTH / 2)
        c3.lerpVectors(a3, b3, u); c3.z += arc * 1.5 + 0.1; c3.y += arc * (a.side === b.side ? 0.2 : 1.1)
        if (a.side === b.side) c3.x += arc * 1.2 * -a.side
        s = Math.min(1, k * 6, (1 - k) * 6)
      }
      m4.compose(c3, q4.setFromEuler(eu.set(clock * 3 + i, clock * 2 + i, 0)), size.setScalar(Math.max(s, 0.0001))); coins.setMatrixAt(i, m4)
    }
    coins.instanceMatrix.needsUpdate = true
  }
  function step(dt) {
    clock += dt
    const T = clock - tView, near = (k) => (calm ? 1 : 1 - Math.exp(-dt * k))
    if (flight) {
      const k = Math.min(1, (clock - flight.t0) / flight.d), s = ease(k)
      camera.position.lerpVectors(flight.p0, flight.pos, s); controls.target.lerpVectors(flight.a0, flight.aim, s); if (k === 1) flight = null
    }
    lift(near(3))
    controls.autoRotate = !flight && !calm && !touching; controls.autoRotateSpeed = 0.4 * Math.cos(T * 0.22)
    controls.update(dt)
    if (!model) return
    unit += (unitTo - unit) * near(4)

    // Cada bloque ocupa la altura de sus euros y empuja a los de encima
    const high = { [-1]: 0, 1: 0 }
    for (const b of blocks) {
      const k = b.d ? MathUtils.clamp((clock - b.t0) / b.d, 0, 1) : 1, s = ease(k)
      b.v = k === 1 ? b.to : b.from + (b.to - b.from) * s; b.y = high[b.side]
      const h = b.v * unit; high[b.side] += h
      b.mesh.visible = h > 0.0005; b.mesh.scale.set(1, Math.max(h - 0.025, 0.012), 1)
      b.mesh.position.set(b.side * (X + (b.fresh ? (1 - s) * 3.4 : 0)), BASE + b.y + h / 2, 0)
      b.mesh.material.color.lerp(colorOf(b), near(5))
    }
    for (const h of holes) {
      h.v += (h.to - h.v) * near(4); h.y = high[h.side]
      const t = h.v * unit; h.mesh.visible = t > 0.004
      h.mesh.scale.set(1, Math.max(t - 0.025, 0.012), 1); h.mesh.position.y = BASE + h.y + t / 2
    }
    // La inclinación depende de lo que falta por moverse y, si el informe no cuadra, de su diferencia
    const pending = blocks.reduce((s, b) => s + -b.side * (b.v - b.to), 0) + model.gap
    const lean = Math.abs(pending) < 0.005 ? 0 : MathUtils.clamp((pending / (model.top || 1)) * 0.32, -0.12, 0.12)
    if (calm) tilt = lean; else { speed += ((lean - tilt) * 60 - speed * 7) * dt; tilt += speed * dt }
    beam.rotation.z = tilt
    lamp.color.copy(lean ? red : lime); lamp.emissive.copy(lamp.color)

    wcV += ((view === 'wc' && (calm || T > 0.8) ? 1 : 0) - wcV) * near(4)
    const ac = massSpan('AC')[1], pc = massSpan('PC')[1], bar = Math.max(0.01, Math.abs(ac - pc) * wcV), on = wcV > 0.02
    wcBar.visible = on; wcBar.scale.y = bar; wcBar.position.y = BASE + Math.min(ac, pc) + bar / 2
    wcBar.material.color.copy(ac < pc ? red : lime)
    guides.forEach((g, i) => {
      const long = X - WIDTH / 2
      g.visible = on; g.scale.x = Math.max(long * wcV, 0.01); g.position.set((i ? -1 : 1) * (long - (long * wcV) / 2), BASE + (i ? ac : pc), 1.18)
    })
    drawCoins()
  }
  function render() { renderer.render(scene, camera); placeLabels() }
  function loop(ms) {
    frameId = requestAnimationFrame(loop)
    step(Math.min(0.05, (ms - last) / 1000 || 0.016)); last = ms
    render()
  }

  // Tocar un bloque es lo mismo que tocar su etiqueta
  const ray = new Raycaster(), mouse = new Vector2()
  let down = null
  const onDown = (e) => { down = [e.clientX, e.clientY] }
  const onUp = (e) => {
    if (!down || Math.hypot(e.clientX - down[0], e.clientY - down[1]) > 6) return
    mouse.set((e.clientX / W) * 2 - 1, 1 - (e.clientY / H) * 2); ray.setFromCamera(mouse, camera)
    const hit = ray.intersectObjects(blocks.map((b) => b.mesh).filter((m) => m.visible))[0]
    const tag = hit && tags.find((t) => t.pick && t.codes?.includes(hit.object.userData.code))
    if (tag) onPick(tag)
  }
  const onStart = () => { touching = true; flight = null }, onEnd = () => { touching = false }
  canvas.addEventListener('pointerdown', onDown); canvas.addEventListener('pointerup', onUp)
  controls.addEventListener('start', onStart); controls.addEventListener('end', onEnd)
  addEventListener('resize', resize)
  resize(); frameId = requestAnimationFrame(loop)

  return {
    show({ model: next, view: v, flow = [], tags: list }) {
      const first = !model, changed = next !== model, from = new Set(flow.map((f) => f[0]))
      const solid = Object.fromEntries(next.blocks.map((b) => [b.code, b.solid]))
      if (changed) {
        for (const b of blocks) {   // primero se mueve el origen y después el destino
          b.from = b.v; b.to = solid[b.code] ?? 0; b.fresh = b.from < 0.005 && !first && !calm
          b.t0 = clock + (calm ? 0 : first ? 0.15 + (b.side > 0 ? 0.25 : 0) : !flow.length || from.has(b.code) ? 0.2 : 1.1); b.d = calm ? 0 : 1.1
        }
        for (const h of holes) h.to = next.holes.filter((x) => x.side === h.side).reduce((s, x) => s + x.amount, 0)
        trips = calm ? [] : flow; tTrip = clock + 0.7
        unitTo = next.top > 0 ? HEIGHT / next.top : 1; if (first) unit = unitTo
      }
      if (v !== view || first) { frameShot(v === 'sim' ? SHOTS.sim : SHOTS.all, first ? 0 : 1.4); tView = clock }
      tagsFrom = clock + (calm ? 0 : first ? 1.3 : v !== view ? 0.35 : 0)
      model = next; view = v; tags = list
    },
    dispose() {
      cancelAnimationFrame(frameId)
      canvas.removeEventListener('pointerdown', onDown); canvas.removeEventListener('pointerup', onUp)
      removeEventListener('resize', resize)
      controls.dispose()
      scene.traverse((o) => { o.geometry?.dispose(); for (const m of [o.material].flat()) { m?.map?.dispose(); m?.dispose() } })
      coins.dispose(); envMap.dispose(); renderer.dispose()
      for (const c of chips.values()) c.el.remove()
    },
  }
}
