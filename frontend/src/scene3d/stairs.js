import { BoxGeometry, Color, ExtrudeGeometry, Group, MathUtils, MeshPhysicalMaterial, SphereGeometry } from 'three'
import { V, ease } from './stage'

// v1.3.0 · LA ESCALERA (ADR 0113 y 0114): una torre avanza por las paradas y en cada una le cortan (rojo) o le ponen (verde) un trozo.
// La usan la cuenta de resultados y los dos métodos del flujo de efectivo. Dibuja un modelo { stops: [{ key, from, to }], top, low }.
//   createStairs(stage, { keys, end, minis, at }): keys = todas las paradas posibles, en orden · minis = { parada: figura } · at = x del grupo
export const STEP = 2.4, WIDTH = 1.75, DEPTH = 1.75, BASE = 0.12
const HEIGHT = 5.5, CUT = 0.5   // entre dos paradas, primero avanza y luego se corta
const GOLD = new Color('#ffd012'), RED = new Color('#f0402f'), GREEN = new Color('#86d63a'), LIME = new Color('#c8f560'), LOSS = new Color('#a81c13'), DIM = new Color('#2f6bc4')

export function createStairs(stage, { keys, end, minis, at = 0 }) {
  const { calm, scene, M, gloss, add, box } = stage
  const root = new Group(); root.position.x = at; scene.add(root)
  const cube = box(WIDTH, 1, DEPTH, 0.07), leg = new BoxGeometry(0.07, 1, 0.07), dash = new BoxGeometry(STEP - WIDTH, 0.04, 0.04)
  const put3 = (geo, material, parent = root) => add(geo, material, 0, 0, 0, parent)
  const block = (code) => { const m = put3(cube, gloss(GOLD)); m.userData.code = code; return m }
  const tower = block(end), first = block(keys[0])
  const plates = [...keys, end].map(() => add(box(WIDTH + 0.4, BASE, DEPTH + 0.4, 0.04), M.navy, 0, BASE / 2, 0, root))
  const pieces = Object.fromEntries(keys.slice(1).map((key) => {
    const legs = [-1, 1].map(() => put3(leg, M.white)), guide = put3(dash, M.white), mini = new Group()
    guide.castShadow = false; mini.position.y = BASE; root.add(mini); minis[key](mini)
    return [key, { mesh: block(key), legs, guide, mini }]
  }))
  // La línea de cero, cuando la cuenta baja de ahí: lo que cuelga por debajo es lo que falta
  const zero = new Group(); root.add(zero)
  const glass = put3(new BoxGeometry(1, 0.05, DEPTH + 0.5), new MeshPhysicalMaterial({ color: '#ffffff', transparent: true, opacity: 0.35, roughness: 0.2, depthWrite: false }), zero)
  glass.castShadow = false
  const props = [-1, 1].map(() => put3(leg, M.white, zero))

  let model = null, focus = null, span = null, pos = 0, goal = 0, unit = 1, low = 0, now = []   // now: los niveles, que van hacia los del modelo
  let lay = null, layTo = null   // { c, d }: centro y sentido. d = −1 recorre las paradas de derecha a izquierda
  const count = () => model.stops.length, px = (i) => lay.c + lay.d * (i - count() / 2) * STEP
  const y = (v) => BASE + (v - low) * unit
  const put = (m, x, a, b, dy = 0) => {
    const h = Math.max(Math.abs(b - a) * unit, 0.012)
    m.scale.set(1, h, 1); m.position.set(x, y(Math.min(a, b)) + h / 2 + dy, 0)
  }
  const stand = (m, x, h, z = 0) => { m.visible = h > 0.05; m.scale.y = Math.max(h, 0.01); m.position.set(x, BASE + h / 2, z) }
  const range = () => span ?? model

  return {
    root, count, px: (i) => at + px(i), at: () => goal,
    // Un salto de varias paradas se anda deprisa: como mucho, las últimas (skip). Devuelve { start, before, target }
    set({ model: next, to, focus: f = null, span: s = null, layout = { c: 0, d: 1 }, jump = false, skip = 2 }) {
      const start = !model, before = goal, target = to === end ? next.stops.length : next.stops.findIndex((x) => x.key === to)
      model = next; focus = f; span = s; goal = target; layTo = layout
      if (start || now.length !== next.stops.length) { unit = HEIGHT / (range().top - range().low || 1); low = range().low; now = next.stops.map((x) => [x.from, x.to]) }
      if (!lay || jump || calm) lay = { ...layout }
      if (start || jump || calm || target < before) pos = target
      pos = Math.max(pos, target - skip)
      return { start, before, target }
    },
    step(dt, near, T) {
      if (!model) return
      const n = count(), size = range().top - range().low || 1
      unit += (HEIGHT / size - unit) * near(5); low += (range().low - low) * near(5)
      lay.c += (layTo.c - lay.c) * near(4); lay.d += (layTo.d - lay.d) * near(4)
      now.forEach((s, i) => { for (const k of [0, 1]) s[k] += ((k ? model.stops[i].to : model.stops[i].from) - s[k]) * near(5) })
      if (T > 0.3) pos = calm ? goal : Math.min(goal, pos + dt / 1.5)
      const i = Math.min(n - 1, Math.floor(pos)), f = pos - i, cut = Math.min(n - 1, f > CUT ? i + 1 : i), off = (key) => focus && !focus.includes(key)
      const move = ease(MathUtils.clamp(f / CUT, 0, 1)), left = now[cut][1], arrived = pos > n - 0.5

      // La torre: lo que queda después del último corte
      // Parada junto a un trozo que comparte su sitio (una subida, o una bajada bajo cero), la torre solo dibuja lo que no es trozo
      const from = now[cut][0], still = pos < n && cut > 0 && (f === 0 || f > CUT) && Math.abs(left - from) * unit > 0.004
      const shared = still && (Math.sign(from) !== Math.sign(left) ? 0 : Math.abs(left) > Math.abs(from) ? from : left)
      put(tower, px(pos >= n ? n : i + move), 0, still ? shared : left)
      tower.scale.x = tower.scale.z = still ? 1 : 1.01; tower.visible = !still || Math.abs(shared) * unit > 0.004
      tower.material.color.lerp(left < 0 ? LOSS : arrived ? (off(end) ? DIM : LIME) : GOLD, near(6))
      first.visible = pos > 0.02; put(first, px(0), 0, now[0][1]); first.material.color.lerp(off(keys[0]) ? DIM : now[0][1] < 0 ? LOSS : GOLD, near(6))
      plates.forEach((m, k) => { m.visible = k <= n; m.position.x = px(k); m.material = k === n ? M.teal : M.navy })
      for (const [key, o] of Object.entries(pieces)) {
        const s = model.stops.findIndex((x) => x.key === key), on = s > 0, x = px(s)
        const k = on ? MathUtils.clamp((pos - (s - 1) - CUT) / (1 - CUT), 0, 1) : 0, free = on ? ease(MathUtils.clamp((pos - s - 0.1) * 3, 0, 1)) : 0
        const done = on && calm && pos >= s ? 1 : free, [a, b] = on ? now[s] : [0, 0], plus = b > a, under = y(Math.min(a, b)) - BASE
        o.mesh.visible = k > 0 && Math.abs(b - a) * unit > 0.004
        put(o.mesh, x, a, b, plus ? (1 - ease(k)) * 1.6 : Math.sin(k * Math.PI) * 0.3)
        if (off(key)) o.mesh.material.color.copy(DIM); else o.mesh.material.color.copy(plus ? GREEN : GOLD).lerp(plus ? GREEN : RED, Math.min(1, k * 2.2))
        o.legs.forEach((m, j) => stand(m, x + (j ? 1 : -1) * (WIDTH / 2 - 0.06), under * done, -DEPTH / 2 + 0.06))
        o.guide.visible = k > 0.9; o.guide.position.set(x - (lay.d * STEP) / 2, y(a), 0)
        const fit = Math.min(1, Math.max(0.01, under / 2)); o.mini.visible = done > 0.02 && fit > 0.2; o.mini.position.x = x; o.mini.scale.setScalar(Math.max(0.01, done * fit))
      }
      zero.visible = -low * unit > 0.05
      glass.scale.x = (n + 1) * STEP; glass.position.set(lay.c, y(0), 0)
      props.forEach((m, j) => stand(m, lay.c + ((j ? 1 : -1) * (n + 1) * STEP) / 2, y(0) - BASE, -DEPTH / 2 - 0.2))
    },
    // Dónde va la etiqueta de una parada (encima del trozo), o null si la torre aún no ha llegado
    anchor(tag) {
      if (tag.zero) return V(at + px(-0.62), y(0), DEPTH / 2)
      const i = tag.id === end ? count() : model.stops.findIndex((s) => s.key === tag.id)
      if (i < 0 || pos < i - 0.25) return null
      const s = now[i], edge = i === count() ? Math.max(0, now.at(-1)[1]) : Math.max(s[0], s[1])
      return V(at + px(i), y(edge) + 0.18, 0)
    },
    meshes: () => (root.visible ? [first, tower, ...Object.values(pieces).map((o) => o.mesh)] : []),
    keyOf: (mesh) => (mesh === tower && pos < count() ? keys[0] : mesh.userData.code),
  }
}

// Las figuras que van debajo de cada trozo: a quién se le va el dinero o de quién viene
export function figures({ M, mat, gloss, add, box, rod, outline, sign }) {
  const paper = mat('#ffffff', 0.7), carton = mat('#d9a066', 0.8), sheet = new BoxGeometry(0.75, 0.07, 0.03), coin = gloss('#ffd012')
  return {
    boxes(g) {
      for (const [x, y, z] of [[-0.36, 0.3, 0], [0.36, 0.3, 0.1], [0, 0.9, 0.05]]) {
        add(box(0.62, 0.58, 0.62, 0.03), carton, x, y, z, g); add(new BoxGeometry(0.12, 0.6, 0.64), paper, x, y, z, g)
      }
    },
    people: (colors = ['#12b5a6', '#ff9a1f', '#ffffff']) => (g) => {
      for (const [x, z, k, i] of [[-0.45, -0.1, 1, 0], [0.45, -0.1, 0.95, 1], [0, 0.25, 1.08, 2]]) {
        add(rod(0.2 * k, 0.27 * k, 0.85 * k, 28), mat(colors[i], 0.5), x, 0.43 * k, z, g)
        add(new SphereGeometry(0.2 * k, 24, 18), mat('#f2c39b', 0.6), x, 1.06 * k, z, g)
      }
    },
    bill(g) {
      add(box(1.05, 1.45, 0.08, 0.03), paper, 0, 0.78, 0, g).rotation.x = -0.14
      for (let i = 0; i < 4; i++) {
        const l = add(sheet, i === 3 ? mat('#f0402f') : M.navy, i === 3 ? 0.17 : 0, 1.2 - i * 0.26, 0.05 - (0.42 - i * 0.26) * 0.14, g)
        l.rotation.x = -0.14; if (i === 3) l.scale.x = 0.53
      }
    },
    // La máquina deja su rueda en g.userData.wheel, para que gire
    machine(g) {
      add(box(1.15, 0.7, 0.85, 0.06), M.teal, 0, 0.35, 0, g); add(box(0.35, 0.75, 0.5, 0.05), M.white, -0.32, 1.02, 0, g)
      const wheel = new Group(); wheel.position.set(0.3, 1.02, 0.1); g.add(wheel); g.userData.wheel = wheel
      add(rod(0.3, 0.3, 0.16, 28), M.steel, 0, 0, 0, wheel).rotation.x = Math.PI / 2
      for (let i = 0; i < 8; i++) add(new BoxGeometry(0.12, 0.16, 0.16), M.steel, Math.cos((i * Math.PI) / 4) * 0.34, Math.sin((i * Math.PI) / 4) * 0.34, 0, wheel).rotation.z = (i * Math.PI) / 4 + Math.PI / 2
    },
    coins(g) {
      for (let k = 0; k < 3; k++) for (let i = 0; i < 3 + k; i++) add(rod(0.24, 0.24, 0.1, 28), coin, (k - 1) * 0.54, 0.06 + i * 0.115, (k % 2) * 0.3, g)
    },
    office: (text, color) => (g) => {
      add(box(1.6, 0.14, 1.2, 0.03), M.steel, 0, 0.07, 0, g); add(box(1.25, 0.95, 0.8, 0.03), M.white, 0, 0.6, -0.1, g)
      for (const x of [-0.56, -0.19, 0.19, 0.56]) add(rod(0.065, 0.075, 0.95, 18), M.white, x, 0.6, 0.45, g)
      add(box(1.55, 0.36, 1.15, 0.03), color, 0, 1.24, 0, g); sign(text, 1.4, 0.32, 0, 1.24, 0.585, g, 104)
      add(new ExtrudeGeometry(outline([[-0.78, 0], [0.78, 0], [0, 0.4]]), { depth: 1.05, bevelEnabled: false }), M.white, 0, 1.42, -0.52, g)
    },
  }
}
