import {
  BoxGeometry, Color, Euler, ExtrudeGeometry, Group, InstancedMesh, MathUtils, Matrix4, MeshPhysicalMaterial, MeshStandardMaterial,
  Quaternion, SphereGeometry,
} from 'three'
import { CASH, LEAVES, RESULT } from '../balance3d'
import { V, createStage, ease } from './stage'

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
const SHOTS = {
  all: { aim: V(0, 4.1, 0), dir: V(-0.2, 0.13, 1), w: 21, h: 9.6, y: 0.1, wm: 11.6, ym: 0.1 },
  sim: { aim: V(1.4, 4.1, 0), dir: V(-0.12, 0.13, 1), w: 23, h: 10.2, y: 0.13, wm: 11.6, ym: -0.04 },
}

export function createBalanceScene({ canvas, labels, signs, onPick }) {
  // Una partida con nombre propio lleva su color; una masa, el suyo
  const toneOf = ({ codes, mass }) => (codes?.length === 1 ? LEAF_COLOR[codes[0]] ?? MASS_COLOR[codes[0].split('.')[0]] : MASS_COLOR[mass])
  const stage = createStage({ canvas, labels, onPick, shot: SHOTS.all, toneOf })
  const { calm, scene, camera, M, gloss, add, box, rod, outline, sign, chip, narrow, frameShot } = stage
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
    const mesh = add(cube, gloss(own), side * X, 0, 0, beam)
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

  let clock = 0, tView = 0
  let model = null, view = 'sides', tags = [], trips = [], tTrip = 0, tilt = 0, speed = 0, wcV = 0, unit = 1, unitTo = 1, tagsFrom = 0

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
    const seen = new Set(), n = narrow(), placed = [], [W, H] = stage.size()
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
    stage.showOnly(seen)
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
  function step(dt, near, now) {
    clock = now
    const T = clock - tView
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
  stage.run({ step, place: placeLabels, viewTime: () => clock - tView, meshes: () => blocks.map((b) => b.mesh),
    tag: (mesh) => tags.find((t) => t.pick && t.codes?.includes(mesh.userData.code)) })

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
    dispose() { coins.dispose(); stage.dispose() },
  }
}
