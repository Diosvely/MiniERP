import {
  BoxGeometry, CurvePath, CylinderGeometry, DoubleSide, ExtrudeGeometry, Group, InstancedMesh, LineCurve3, Matrix4,
  MeshPhysicalMaterial, QuadraticBezierCurve3, SphereGeometry, TorusGeometry, TubeGeometry,
} from 'three'
import { DEND, DIRECT, IEND, INDIRECT } from '../cash3d'
import { V, createStage } from './stage'
import { STEP, createStairs, figures } from './stairs'

// v1.3.0 · LA MAQUETA DEL FLUJO DE EFECTIVO (ADR 0114): un depósito con tres tuberías y, en otra plataforma, las dos escaleras (el método
// directo y el indirecto). Solo dibuja lo que le da cash3d.js. Se descarga al pulsar «Ver en 3D».
//   createCashScene({ canvas, labels, signs, onPick }) → { show, dispose } · signs: { firm, funds, bank, tax, direct, indirect }
//   show({ view, level, range, pipe, amount, direct, indirect, to, tags }): view = 'tank' | 'sim' | 'direct' | 'indirect' | 'both'
const UNITS = 6, RADIUS = 2.35, GLASS = 7.6, FLOOR = 0.35, AWAY = 70, BALLS = 16
const COLOR = { neg: '#12b5a6', fin: '#ff8fa6', inv: '#ff8a1f' }, FIRST = ['DA1', 'IA1'], ENDS = [DEND, IEND]
const SPOT = { neg: V(-5, 7.3, -0.8), fin: V(5, 7.3, -0.8), inv: V(3.85, 1.9, 2.9) }   // dónde va la etiqueta de cada tubería
const TANK = { aim: V(0, 5, 0), dir: V(0.1, 0.13, 1), w: 21.5, h: 11.2, y: 0.115, wm: 13.5, hm: 0.46, ym: 0.07 }
const SIM = { ...TANK, aim: V(2, 5, 0), dir: V(0.06, 0.13, 1), w: 25, h: 11.6, ym: -0.1 }

export function createCashScene({ canvas, labels, signs, onPick }) {
  const toneOf = (tag) => (tag.zero ? null : COLOR[tag.id] ?? (tag.id === 'level' || FIRST.includes(tag.id) ? '#ffc815' : ENDS.includes(tag.id) ? '#8fc42c' : tag.plus ? '#86d63a' : '#f0402f'))
  const stage = createStage({ canvas, labels, onPick, shot: TANK, toneOf })
  const { calm, scene, M, mat, add, box, rod, outline, sign, frameShot } = stage
  const shiny = (color, extra = {}) => new MeshPhysicalMaterial({ color, roughness: 0.2, clearcoat: 1, ...extra })

  /* ---------- El depósito ---------- */
  const yard = new Group(); scene.add(yard)
  const put = (geo, material, x, y, z, parent = yard) => add(geo, material, x, y, z, parent)
  put(box(22, 0.3, 9, 0.14), M.floor, 0, -0.15, 0.6)
  put(rod(RADIUS + 0.35, RADIUS + 0.5, FLOOR, 64), M.navy, 0, FLOOR / 2, 0)
  const liquid = (color) => { const g = rod(RADIUS - 0.1, RADIUS - 0.1, 1, 64); g.translate(0, 0.5, 0); return put(g, shiny(color), 0, FLOOR, 0) }
  const gold = liquid('#ffc815'), red = liquid('#e0342a')
  const glass = put(new CylinderGeometry(RADIUS, RADIUS, GLASS, 72, 1, true),
    new MeshPhysicalMaterial({ color: '#ffffff', transparent: true, opacity: 0.15, roughness: 0.04, clearcoat: 1, side: DoubleSide, depthWrite: false }), 0, FLOOR + GLASS / 2, 0)
  glass.castShadow = glass.receiveShadow = false; glass.renderOrder = 2
  const ring = (y, r, material) => { const m = put(new TorusGeometry(RADIUS + 0.01, r, 14, 72), material, 0, y, 0); m.rotation.x = Math.PI / 2; return m }
  ring(FLOOR + 0.05, 0.07, M.steel); ring(FLOOR + GLASS, 0.07, M.steel)
  const zero = ring(FLOOR, 0.05, M.white), shelf = put(rod(RADIUS - 0.08, RADIUS - 0.08, 0.05, 64), M.steel, 0, FLOOR, 0)

  /* ---------- Las tuberías: por dentro corren monedas, hacia el depósito o desde él ---------- */
  function route(points, radius = 0.7) {   // codos redondeados
    const c = new CurvePath(), P = points.map((p) => V(...p)); let a = P[0]
    for (let i = 1; i < P.length - 1; i++) {
      const r = Math.min(radius, P[i].distanceTo(P[i - 1]) / 2.1, P[i].distanceTo(P[i + 1]) / 2.1)
      const e = P[i].clone().add(P[i - 1].clone().sub(P[i]).setLength(r)), s = P[i].clone().add(P[i + 1].clone().sub(P[i]).setLength(r))
      c.add(new LineCurve3(a, e)); c.add(new QuadraticBezierCurve3(e, P[i], s)); a = s
    }
    c.add(new LineCurve3(a, P.at(-1))); return c
  }
  const pipes = Object.fromEntries([
    ['neg', route([[-7.6, 2.2, -1.2], [-7.6, 9, -1.2], [-1.1, 9, -0.1], [-1.1, 8.35, -0.1]]), 1],
    ['fin', route([[7.6, 2.6, -1.2], [7.6, 9, -1.2], [1.1, 9, -0.1], [1.1, 8.35, -0.1]]), 1],
    ['inv', route([[1.4, 0.75, 1.6], [2.4, 0.75, 2.9], [4.3, 0.75, 2.9], [4.3, 0.5, 2.9]], 0.3), -1],   // sale del depósito
  ].map(([key, curve, inward]) => {
    const g = key === 'inv' ? 0.24 : 0.34
    const tube = put(new TubeGeometry(curve, 120, g, 20), shiny(COLOR[key], { transparent: true, opacity: 0.62, depthWrite: false }), 0, 0, 0)
    tube.receiveShadow = false; tube.userData.code = key
    for (const u of key === 'inv' ? [0, 1] : [0, 0.42, 0.66, 1]) {
      const q = curve.getPointAt(u), clamp = put(rod(g + 0.09, g + 0.09, 0.2, 28), shiny(COLOR[key]), q.x, q.y, q.z)
      clamp.quaternion.setFromUnitVectors(V(0, 1, 0), curve.getTangentAt(u).normalize())
    }
    const balls = new InstancedMesh(new SphereGeometry(g * 0.68, 18, 12), shiny('#ffd012'), BALLS); balls.frustumCulled = false; yard.add(balls)
    let jet = null
    if (key !== 'inv') { const h = rod(g * 0.62, g * 0.5, 1, 20), q = curve.getPointAt(1); h.translate(0, -0.5, 0); jet = put(h, shiny('#ffc815'), q.x, q.y, q.z) }
    return [key, { curve, inward, tube, balls, jet, run: 0, v: 0 }]
  }))
  // De dónde viene y a dónde va: la empresa, quien pone dinero y una máquina
  {
    const firm = new Group(); firm.position.set(-7.6, 0, -1.2); firm.rotation.y = 0.12; yard.add(firm)
    put(box(4, 2.2, 2.6, 0.06), M.white, 0, 1.1, 0, firm); put(box(4.3, 0.22, 2.9, 0.06), M.teal, 0, 2.3, 0, firm)
    put(box(1.9, 1.5, 0.08, 0.03), M.steel, -0.7, 0.76, 1.3, firm)
    for (let i = 1; i < 5; i++) put(new BoxGeometry(1.9, 0.02, 0.1), M.navy, -0.7, i * 0.3, 1.31, firm)
    put(box(0.8, 0.7, 0.08, 0.03), M.glass, 1.15, 1.1, 1.3, firm)
    put(box(3.1, 0.62, 0.14, 0.05), M.navy, 0, 2.75, 1.3, firm); sign(signs.firm, 2.9, 0.55, 0, 2.75, 1.39, firm, 92)
    const bank = new Group(); bank.position.set(7.6, 0, -1.2); bank.rotation.y = -0.12; yard.add(bank)
    put(box(4.2, 0.3, 3, 0.04), M.steel, 0, 0.15, 0, bank); put(box(3.3, 1.7, 2, 0.04), M.white, 0, 1.15, -0.2, bank)
    for (const x of [-1.4, -0.47, 0.47, 1.4]) put(rod(0.15, 0.17, 1.7, 24), M.white, x, 1.15, 1.1, bank)
    put(box(4, 0.55, 2.8, 0.05), M.navy, 0, 2.28, 0, bank); sign(signs.funds, 3.6, 0.5, 0, 2.28, 1.41, bank, 68)
    put(new ExtrudeGeometry(outline([[-2, 0], [2, 0], [0, 0.6]]), { depth: 2.6, bevelEnabled: false }), M.white, 0, 2.55, -1.3, bank)
    put(rod(0.62, 0.5, 0.36, 36), M.navy, 4.3, 0.18, 2.9)
  }
  const f = figures(stage), machine = new Group(), wheels = []
  machine.position.set(6.2, 0, 3); machine.scale.setScalar(1.3); yard.add(machine); f.machine(machine); wheels.push(machine.userData.wheel)

  /* ---------- Las dos escaleras ---------- */
  const tax = mat('#b3261e', 0.5), hall = new Group(); scene.add(hall)
  add(box(46, 0.3, 7, 0.14), M.floor, AWAY, -0.15, 0.6, hall)
  const stairs = {
    direct: createStairs(stage, { keys: DIRECT.map((s) => s.key), end: DEND, at: AWAY, minis: {
      DA2: f.boxes, DA3: f.people(), DA4: f.office(signs.tax, tax), DA5: f.office(signs.bank, M.navy), DA6: f.office(signs.tax, tax), DA7: f.coins } }),
    indirect: createStairs(stage, { keys: INDIRECT.map((s) => s.key), end: IEND, at: AWAY, minis: {
      IA2: (g) => { f.machine(g); wheels.push(g.userData.wheel) }, RECEIV: f.people(['#ff8fa6', '#ffd012', '#c6d0de']), STOCK: f.boxes, PAY: f.bill, WORK: f.coins, IA4: f.office(signs.bank, M.navy) } }),
  }
  const boards = Object.fromEntries(['direct', 'indirect'].map((k) => {   // el nombre del método, delante de su escalera
    const g = new Group(); g.position.z = 2.7; hall.add(g)
    put(box(4.6, 0.8, 0.16, 0.05), M.navy, 0, 0.45, 0, g); sign(signs[k], 4.3, 0.7, 0, 0.45, 0.1, g, 84)
    return [k, g]
  }))

  let view = null, shown = null, tags = [], pipe = null, amount = 0, level = 0, levelTo = 0, unit = 1, low = 0, span = { top: 1, low: 0 }
  let clock = 0, tView = 0, tagsFrom = 0
  const y = (v) => FLOOR + (v - low) * unit, onTank = () => view === 'tank' || view === 'sim'
  function shotFor() {
    if (view === 'tank') return TANK
    if (view === 'sim') return SIM
    const wide = (x, w, wm, xm = x) => ({ aim: V(x, 3.75, 0), dir: V(-0.13, 0.16, 1), w, h: 8.6, y: 0.115, wm, xm, hm: 0.46, ym: 0.07 })
    if (view === 'both') {
      const d = stairs.direct.count() + 1, i = stairs.indirect.count() + 1
      return { ...wide(AWAY + ((i - d) / 2) * STEP, (d + i) * STEP + 3.4, 13, AWAY), y: 0.17 }
    }
    const s = stairs[view], n = s.count() + 1, at = s.at()
    if (at === n - 1) return wide(AWAY, n * STEP + 3.4, n * STEP + 0.6)
    const x = s.px(at)
    return { aim: V(x + 1.6, 3.3, 0), dir: V(-0.2, 0.17, 1), w: 16, h: 9.6, y: 0.115, wm: 7.6, xm: x - (at ? 0.9 : -0.6), hm: 0.46, ym: 0.09 }
  }

  // El cartel va donde no lo tapan ni el texto (abajo a la izquierda) ni el borde del móvil
  function boardAt(k, s) {
    const small = stage.narrow(), last = s.count(), a = s.px(0), b = s.px(last), at = s.at()
    if (view === 'both') return small ? AWAY + (k === 'direct' ? -3.3 : 3.3) : a + (b - a) * (k === 'direct' ? 0.72 : 0.5)
    if (at < last) return s.px(at) + (small ? (at ? 0.4 : 1.2) : 3.4)
    return a + (b - a) * (small ? 0.5 : 0.76)
  }

  /* ---------- Bucle ---------- */
  const m4 = new Matrix4()
  function step(dt, near, at) {
    clock = at
    const T = clock - tView
    yard.visible = onTank(); hall.visible = !yard.visible
    for (const k of ['direct', 'indirect']) {
      const s = stairs[k], on = view === k || view === 'both'
      s.root.visible = boards[k].visible = on
      if (on) { s.step(dt, near, T); boards[k].position.x += (boardAt(k, s) - boards[k].position.x) * (T < 0.05 ? 1 : near(3)) }
    }
    if (!calm) for (const w of wheels) w.rotation.z += dt
    if (!yard.visible) return

    unit += (UNITS / (span.top - span.low || 1) - unit) * near(4); low += (span.low - low) * near(4)
    if (T > (pipe ? 0.9 : 0.2) || calm) level += (levelTo - level) * near(1.8)
    const drop = (m, a, b) => { const h = (b - a) * unit; m.visible = h > 0.01; m.scale.y = Math.max(h, 0.01); m.position.y = y(a) }
    drop(gold, 0, Math.max(0, level)); drop(red, Math.min(0, level), 0)
    zero.visible = shelf.visible = -low * unit > 0.05; zero.position.y = shelf.position.y = y(0)
    for (const [key, p] of Object.entries(pipes)) {
      const on = !calm && key === pipe && amount !== 0 && T > 0.3 && T < 4.5, back = Math.sign(amount) !== p.inward
      p.run += ((on ? 1 : 0) - p.run) * near(4); p.v += dt * 0.28
      for (let i = 0; i < BALLS; i++) {
        const u = (p.v + i / BALLS) % 1, q = p.curve.getPointAt(back ? 1 - u : u), s = p.run * Math.min(1, u * 8, (1 - u) * 8)
        m4.makeScale(Math.max(s, 0.0001), Math.max(s, 0.0001), Math.max(s, 0.0001)).setPosition(q); p.balls.setMatrixAt(i, m4)
      }
      p.balls.instanceMatrix.needsUpdate = true; p.balls.visible = p.run > 0.01
      if (p.jet) { const fall = p.jet.position.y - y(level); p.jet.visible = p.run > 0.3 && !back && fall > 0.05; p.jet.scale.set(p.run, Math.max(fall, 0.01), p.run) }
      p.tube.material.opacity += ((pipe && key !== pipe ? 0.25 : 0.62) - p.tube.material.opacity) * near(5)
    }
  }
  function anchor(tag) {
    if (!onTank()) return stairs[tag.path].anchor(tag)
    if (tag.zero) return V(-RADIUS - 0.5, y(0), 0)
    if (tag.id === 'level') return V(0, y(level) + 0.25, RADIUS)
    const p = SPOT[tag.id].clone(); if (stage.narrow() && tag.id !== 'inv') p.x *= 0.6
    return p
  }
  const place = () => stage.stack(view && clock > tagsFrom ? tags.map((tag) => ({ tag, p: anchor(tag) })) : [], !onTank() && view !== 'both' && stairs[view]?.at() < stairs[view]?.count())
  const touchable = () => (onTank() ? Object.values(pipes).map((p) => p.tube) : [...stairs.direct.meshes(), ...stairs.indirect.meshes()])
  stage.run({ step, place, viewTime: () => clock - tView, meshes: touchable,
    tag: (mesh) => tags.find((x) => x.pick && x.id === (onTank() ? mesh.userData.code : stairs[x.path].keyOf(mesh))) })

  return {
    show({ view: v, level: l, range, pipe: p = null, amount: a = 0, direct, indirect, to, tags: list }) {
      const start = !view, asked = `${v}/${to ?? p ?? l}`, moved = asked !== shown, area = (x) => x === 'tank' || x === 'sim'
      const jump = start || (v !== view && (area(v) || area(view)))
      let walk = 0
      if (v === 'both') {
        const both = { top: Math.max(direct.top, indirect.top), low: Math.min(direct.low, indirect.low) }, side = (m) => (m.stops.length / 2 + 0.55) * STEP
        stairs.direct.set({ model: direct, to: DEND, span: both, layout: { c: -side(direct), d: 1 } })
        stairs.indirect.set({ model: indirect, to: IEND, span: both, layout: { c: side(indirect), d: -1 } })
      } else if (!area(v)) {
        const { before, target } = stairs[v].set({ model: v === 'direct' ? direct : indirect, to, jump: v !== view, skip: 9 })
        walk = v === view ? target - before : 0
      }
      const other = v !== view
      view = v; tags = list; shown = asked
      if (area(v)) { pipe = p; amount = a; levelTo = l; span = range; if (start || calm) { level = l; low = range.low; unit = UNITS / (range.top - range.low || 1) } }
      if (!moved && !start) return
      tView = clock; tagsFrom = clock + (calm ? 0 : 0.35)
      // De una plataforma a otra se salta: volar 70 metros marea
      if (jump || other || !area(v)) frameShot(shotFor(), jump ? 0 : walk > 0 ? Math.max(1.6, walk * 1.5) : 1.7)
    },
    dispose() { stage.dispose() },
  }
}
