import { BoxGeometry, Color, CylinderGeometry, DoubleSide, Group, MeshBasicMaterial, MeshPhysicalMaterial, TorusGeometry } from 'three'
import { ASSETS, FUNDS } from '../together'
import { V, createStage } from './stage'

// v1.4.0 · LA MESA DE LOS TRES INFORMES (ADR 0115): el depósito del dinero, las dos torres del Balance y la columna de los resultados, a la
// misma escala, con un puente para el dinero y otro para el resultado. Solo dibuja la mesa que le da together.js.
//   createTogetherScene({ canvas, labels, signs, onPick }) → { show, dispose } · signs: { cashflow, balance, pyg, part: { clave: nombre } }
//   show({ view, base, after, bridges, focus, glow, tags }): after = la mesa tras la operación (llega un momento después que base)
const Y0 = 1.05, UNITS = 5.7, GLASS = 6.1, RADIUS = 1.4, WIDE = 2.5, DEEP = 2.2
const X = { tank: -6.5, left: -1.65, right: 1.65, result: 6.5 }
const COLOR = { tank: '#ffc815', cash: '#ffc815', fixed: '#12b5a6', recv: '#ff8a1f', stock: '#ffffff', other: '#a9c1ea',
  res: '#c8f560', prior: '#86d63a', own: '#ffffff', loan: '#ff8fa6', pay: '#c3a2ff', gain: '#c8f560', costs: '#f0402f', income: '#4cc77a', loss: '#f0402f' }
const HOLE = '#ff4b3e', BACK = new Color('#1c4f9e'), LIGHT = ['costs', 'loss']
const all = { aim: V(0, 4.4, 0), dir: V(0.05, 0.13, 1), w: 21.5, h: 11, y: 0.115, wm: 17.8, hm: 0.46, ym: 0.09 }
const SHOTS = {
  all,
  result: { ...all, aim: V(2.6, 4.3, 0), dir: V(0.2, 0.13, 1), w: 17.5, wm: 12.6, xm: 3.6 },
  money: { ...all, aim: V(-2.6, 4.3, 0), dir: V(-0.2, 0.13, 1), w: 17.5, wm: 12.6, xm: -3.6 },
  rest: { ...all, dir: V(0, 0.1, 1), w: 18, wm: 13.4 },
  sim: { ...all, aim: V(3.6, 4.4, 0), dir: V(0, 0.13, 1), w: 28, h: 12.4, wm: 17.8, xm: 0, ym: -0.085 },
}

export function createTogetherScene({ canvas, labels, signs, onPick }) {
  const stage = createStage({ canvas, labels, onPick, shot: SHOTS.all, toneOf: (tag) => COLOR[tag.tone] ?? null })
  const { calm, scene, M, add, box, rod, sign, frameShot } = stage
  const shiny = (color, extra = {}) => new MeshPhysicalMaterial({ color, roughness: 0.24, clearcoat: 1, ...extra })

  add(box(22, 0.3, 9, 0.14), M.floor, 0, -0.15, 0.6)
  for (const [x, w, name, px] of [[X.tank, 4.1, signs.cashflow, 62], [0, 7, signs.balance, 62], [X.result, 4.1, signs.pyg, 50]]) {
    add(box(w, Y0, 3.6, 0.12), M.navy, x, Y0 / 2, 0); sign(name, w - 0.3, 0.8, x, Y0 / 2, 1.81, scene, px)
  }
  const glass = add(new CylinderGeometry(RADIUS, RADIUS, GLASS, 72, 1, true),
    new MeshPhysicalMaterial({ color: '#ffffff', transparent: true, opacity: 0.15, roughness: 0.04, clearcoat: 1, side: DoubleSide, depthWrite: false }), X.tank, Y0 + GLASS / 2, 0)
  glass.castShadow = glass.receiveShadow = false; glass.renderOrder = 2
  for (const y of [Y0 + 0.05, Y0 + GLASS]) add(new TorusGeometry(RADIUS, 0.06, 14, 72), M.steel, X.tank, y, 0).rotation.x = Math.PI / 2

  // Un bloque: crece desde su base y lleva su nombre pintado, si cabe
  const slab = new BoxGeometry(WIDE, 1, DEEP); slab.translate(0, 0.5, 0)
  const liquid = rod(RADIUS - 0.09, RADIUS - 0.09, 1, 64); liquid.translate(0, 0.5, 0)
  const notch = new MeshBasicMaterial({ color: '#1257b8' })
  const blocks = Object.fromEntries([['tank', X.tank], ...ASSETS.map((k) => [k, X.left]), ...FUNDS.map((k) => [k, X.right]), ...['gain', 'loss', 'income', 'costs'].map((k) => [k, X.result])].map(([key, x]) => {
    const mesh = add(key === 'tank' ? liquid : slab, shiny(COLOR[key], { emissive: COLOR[key], emissiveIntensity: 0 }), x, Y0, 0)
    mesh.userData.code = key
    const label = new Group(); label.position.set(x, 0, DEEP / 2 + 0.012); scene.add(label)
    if (signs.part[key]) sign(signs.part[key], WIDE - 0.1, 0.6, 0, 0, 0, label, 84, LIGHT.includes(key) ? '#fff' : '#0c1f40')
    const cut = add(new BoxGeometry(WIDE + 0.12, 0.13, DEEP + 0.12), notch, x, 0, 0); cut.rotation.z = 0.09; cut.castShadow = cut.receiveShadow = false; cut.visible = false
    return [key, { key, mesh, label, cut, x, y: 0, h: 0, glow: 0, dim: 0, tone: new Color(COLOR[key]) }]
  }))

  // Los puentes: un bloque que se estira de un informe a otro, aunque estén a distinta altura
  function bridge(from, to, color) {
    const geo = new BoxGeometry(1, 1, 1.3); geo.translate(0.5, 0.5, 0)
    const m = add(geo, shiny(color, { transparent: true, opacity: 0.74, depthWrite: false, emissive: color, emissiveIntensity: 0.3 }), 0, 0, 0)
    m.castShadow = m.receiveShadow = false; m.matrixAutoUpdate = false; m.renderOrder = 1; m.frustumCulled = false
    return { m, from, to, color, a: 0 }
  }
  const bridges = { money: bridge(X.tank + RADIUS - 0.12, X.left - WIDE / 2, COLOR.cash), result: bridge(X.result - WIDE / 2, X.right + WIDE / 2, COLOR.res) }

  // La regla que toca las dos torres: si está recta, el Balance cuadra
  const ruler = new Group(); scene.add(ruler)
  add(box(6.6, 0.16, 0.5, 0.06), M.white, 0, 0.09, 0, ruler); add(box(0.9, 0.3, 0.56, 0.08), shiny(COLOR.res), 0, 0.12, 0, ruler)

  let table = null, next = null, nextAt = 0, view = null, shown = null, on = [], focus = null, tags = [], unit = 1, clock = 0, tView = 0, tagsFrom = 0
  const partsOf = (tb) => [{ key: 'tank', from: 0, to: Math.abs(tb.g.tank), hole: tb.g.tank < 0 }, ...tb.left.parts, ...tb.right.parts, ...tb.result]
  function aim(tb, jump) {
    table = tb
    for (const b of Object.values(blocks)) b.part = null
    for (const p of partsOf(tb)) blocks[p.key].part = p
    if (jump) unit = UNITS / (tb.top || 1)
    for (const b of Object.values(blocks)) if (jump) { b.y = (b.part?.from ?? 0) * unit; b.h = b.part ? (b.part.to - b.part.from) * unit : 0 }
  }

  function step(dt, near, at) {
    clock = at
    if (!table) return
    const T = clock - tView
    if (next && clock >= nextAt) { aim(next.table); for (const k of next.glow) if (blocks[k]) blocks[k].glow = 1.7; next = null }
    unit += (UNITS / (table.top || 1) - unit) * near(5)
    for (const b of Object.values(blocks)) {
      const p = b.part, hole = !!p?.hole
      if (p) b.y += (p.from * unit - b.y) * near(5)
      b.h += ((p ? (p.to - p.from) * unit : 0) - b.h) * near(5)
      const { mesh, label, cut } = b, mat = mesh.material
      mesh.visible = b.h > 0.012; mesh.scale.y = Math.max(0.01, b.h - (b.key === 'tank' ? 0 : 0.025)); mesh.position.y = Y0 + b.y
      b.dim += ((focus && !focus.includes(b.key) ? 0.76 : 0) - b.dim) * near(4)
      b.glow = Math.max(0, b.glow - dt)
      mat.color.copy(b.tone.set(hole ? HOLE : COLOR[b.key])).lerp(BACK, b.dim); mat.emissive.copy(b.tone)
      mat.emissiveIntensity = b.glow > 0 && !calm ? 0.32 * Math.abs(Math.sin(b.glow * 5)) : focus?.includes(b.key) && view !== 'rest' ? 0.1 : 0
      mat.transparent = hole; mat.opacity = hole ? 0.55 : 1; mesh.castShadow = !hole
      label.visible = b.h > 0.52 && b.dim < 0.4; label.position.y = Y0 + b.y + b.h / 2 - (p?.cut ? b.h / 5 : 0)
      cut.visible = !!p?.cut && b.h > 0.6; cut.position.y = Y0 + b.y + b.h * 0.6
    }
    for (const [key, w] of Object.entries(bridges)) {
      const a = key === 'money' ? blocks.tank : blocks.gain.part ? blocks.gain : blocks.loss, z = key === 'money' ? blocks.cash : blocks.res
      const alone = view === key, open = on.includes(key) && a.part && z.part && (calm || T > (alone ? 1.1 : 0.4))
      w.a = calm ? (open ? 1 : 0) : w.a + ((open ? 1 : 0) - w.a) * near(alone ? 2.6 : 5)
      w.m.visible = w.a > 0.01 && z.h > 0.012
      if (!w.m.visible) continue
      w.m.material.color.set(z.part?.hole ? HOLE : w.color); w.m.material.emissive.copy(w.m.material.color)
      const k = Math.min(1, w.a), dx = (w.to - w.from) * k, dy = (z.y - a.y) * k, h = Math.max(0.03, Math.min(a.h, z.h) - 0.03)
      w.m.matrix.set(dx, 0, 0, w.from, dy, h, 0, Y0 + a.y, 0, 0, 1, 0, 0, 0, 0, 1); w.m.matrixWorldNeedsUpdate = true
    }
    const { left, right } = table
    ruler.visible = Math.abs(left.top - right.top) * unit < 0.01
    ruler.position.y = Y0 + top(ASSETS)
  }
  const top = (keys) => keys.reduce((m, k) => (blocks[k].part ? Math.max(m, blocks[k].y + blocks[k].h) : m), 0)

  function anchor(tag) {
    if (tag.at === 'tank') return V(X.tank, Y0 + GLASS + 0.2, 0)
    if (tag.at === 'balance') return V(0, Y0 + Math.max(top(ASSETS), top(FUNDS)) + 0.45, 0)
    if (tag.at === 'result') return V(X.result, Y0 + top(['gain', 'loss', 'income', 'costs']) + 0.2, 0)
    const b = blocks[tag.at]; if (!b.part) return null
    const out = tag.out ? (WIDE / 2 + (stage.narrow() ? 1.4 : 2.95)) * Math.sign(b.x) : 0
    return V(b.x + out, Y0 + b.y + b.h / 2 - 0.2, tag.out ? 0 : DEEP / 2)
  }
  const place = () => stage.stack(table && clock > tagsFrom ? tags.map((tag) => ({ tag, p: anchor(tag) })) : [])
  stage.run({ step, place, viewTime: () => clock - tView, meshes: () => Object.values(blocks).map((b) => b.mesh),
    tag: (mesh) => ({ id: mesh.userData.code, at: mesh.userData.code }) })

  return {
    show({ view: v, base, after = null, bridges: open = [], focus: f = null, glow = [], tags: list }) {
      const start = !view, moved = v !== shown
      if (moved || !after) aim(base, start || calm)
      next = after ? { table: after, glow } : null; nextAt = clock + (moved && !calm ? 1.1 : 0)
      if (after && calm) { aim(after, true); next = null }
      view = SHOTS[v] ? v : 'all'; shown = v; on = open; focus = f; tags = list
      if (!moved) return
      tView = clock; tagsFrom = clock + (calm ? 0 : 0.5)
      frameShot(SHOTS[view], start ? 0 : 1.8)
    },
    dispose() { stage.dispose() },
  }
}
