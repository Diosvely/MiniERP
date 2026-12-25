import {
  BoxGeometry, Color, ExtrudeGeometry, Group, MathUtils, MeshPhysicalMaterial, SphereGeometry,
} from 'three'
import { END, STOPS } from '../pyg3d'
import { V, createStage, ease } from './stage'

// v1.2.0 · LA MAQUETA DE LA CUENTA DE RESULTADOS (ADR 0113): una escalera. La torre de las ventas avanza por las paradas y en
// cada una le cortan (rojo) o le ponen (verde) un trozo. Solo dibuja lo que le da pyg3d.js. Se descarga al pulsar «Ver en 3D».
//   createIncomeScene({ canvas, labels, signs, onPick }) → { show, dispose } · signs: { bank, tax, months: [12 letras] }
//   show({ model, to, view, focus, months, tags }): view = 'follow' | 'all' | 'sim' · tags = [{ id: parada, name, amount, alert }]
const STEP = 2.4, WIDTH = 1.75, DEPTH = 1.75, BASE = 0.12, HEIGHT = 5.5, CUT = 0.5   // entre dos paradas, primero avanza y luego se corta
const GOLD = new Color('#ffd012'), RED = new Color('#f0402f'), GREEN = new Color('#86d63a'), LIME = new Color('#c8f560'), LOSS = new Color('#a81c13'), DIM = new Color('#2f6bc4')
const TONE = { P1: '#ffd012', [END]: '#8fc42c' }
const DIR = V(-0.13, 0.16, 1)

export function createIncomeScene({ canvas, labels, signs, onPick }) {
  const all = (n, w = n * STEP + 3.4) => ({ aim: V(0, 3.75, 0), dir: DIR, w, h: 8.4, y: 0.115, wm: n * STEP + 0.6, hm: 0.46, ym: 0.07 })
  const stage = createStage({ canvas, labels, onPick, shot: all(9), toneOf: (tag) => TONE[tag.id] ?? (tag.zero ? null : tag.plus ? '#86d63a' : '#f0402f') })
  const { calm, scene, camera, M, mat, gloss, add, box, rod, outline, sign, chip, frameShot } = stage

  add(box(24.5, 0.3, 7, 0.14), M.floor, 0, -0.15, 0.6)
  const cube = box(WIDTH, 1, DEPTH, 0.07), leg = new BoxGeometry(0.07, 1, 0.07), dash = new BoxGeometry(STEP - WIDTH, 0.04, 0.04)
  const block = (code, color) => { const m = add(cube, gloss(color), 0, 0, 0); m.userData.code = code; return m }
  const tower = block(END, GOLD), first = block('P1', GOLD)
  const plates = [...Array(STOPS.length + 1)].map(() => add(box(WIDTH + 0.4, BASE, DEPTH + 0.4, 0.04), M.navy, 0, BASE / 2, 0))
  const pieces = Object.fromEntries(STOPS.slice(1).map(({ key }) => {
    const legs = [-1, 1].map(() => add(leg, M.white, 0, 0, 0)), guide = add(dash, M.white, 0, 0, 0), mini = new Group()
    guide.castShadow = false; mini.position.y = BASE; scene.add(mini)
    return [key, { mesh: block(key, GOLD), legs, guide, mini }]
  }))
  // La línea de cero, cuando la cuenta baja de ahí: lo que cuelga por debajo es lo que falta
  const zero = new Group(); scene.add(zero)
  const glass = add(new BoxGeometry(1, 0.05, DEPTH + 0.5), new MeshPhysicalMaterial({ color: '#ffffff', transparent: true, opacity: 0.35, roughness: 0.2, depthWrite: false }), 0, 0, 0, zero)
  glass.castShadow = false
  const props = [-1, 1].map(() => add(leg, M.white, 0, 0, 0, zero))

  // Debajo de cada trozo, a quién se le va el dinero
  {
    const g = (k) => pieces[k].mini, paper = mat('#ffffff', 0.7), carton = mat('#d9a066', 0.8), sheet = new BoxGeometry(0.75, 0.07, 0.03)
    for (const [x, y, z] of [[-0.36, 0.3, 0], [0.36, 0.3, 0.1], [0, 0.9, 0.05]]) {
      add(box(0.62, 0.58, 0.62, 0.03), carton, x, y, z, g('P4')); add(new BoxGeometry(0.12, 0.6, 0.64), paper, x, y, z, g('P4'))
    }
    for (const [x, z, color, k] of [[-0.45, -0.1, '#12b5a6', 1], [0.45, -0.1, '#ff9a1f', 0.95], [0, 0.25, '#ffffff', 1.08]]) {   // el equipo
      add(rod(0.2 * k, 0.27 * k, 0.85 * k, 28), mat(color, 0.5), x, 0.43 * k, z, g('P6'))
      add(new SphereGeometry(0.2 * k, 24, 18), mat('#f2c39b', 0.6), x, 1.06 * k, z, g('P6'))
    }
    add(box(1.05, 1.45, 0.08, 0.03), paper, 0, 0.78, 0, g('P7')).rotation.x = -0.14
    for (let i = 0; i < 4; i++) {
      const l = add(sheet, i === 3 ? mat('#f0402f') : M.navy, i === 3 ? 0.17 : 0, 1.2 - i * 0.26, 0.05 - (0.42 - i * 0.26) * 0.14, g('P7'))
      l.rotation.x = -0.14; if (i === 3) l.scale.x = 0.53
    }
    add(box(1.15, 0.7, 0.85, 0.06), M.teal, 0, 0.35, 0, g('P8')); add(box(0.35, 0.75, 0.5, 0.05), M.white, -0.32, 1.02, 0, g('P8'))
    const wheel = new Group(); wheel.position.set(0.3, 1.02, 0.1); g('P8').add(wheel); g('P8').userData.wheel = wheel
    add(rod(0.3, 0.3, 0.16, 28), M.steel, 0, 0, 0, wheel).rotation.x = Math.PI / 2
    for (let i = 0; i < 8; i++) add(new BoxGeometry(0.12, 0.16, 0.16), M.steel, Math.cos((i * Math.PI) / 4) * 0.34, Math.sin((i * Math.PI) / 4) * 0.34, 0, wheel).rotation.z = (i * Math.PI) / 4 + Math.PI / 2
    const coin = gloss('#ffd012')
    for (let k = 0; k < 3; k++) for (let i = 0; i < 3 + k; i++) add(rod(0.24, 0.24, 0.1, 28), coin, (k - 1) * 0.54, 0.06 + i * 0.115, (k % 2) * 0.3, g('OTHER'))
    for (const [key, text, color] of [['PB', signs.bank, M.navy], ['TAX', signs.tax, mat('#b3261e', 0.5)]]) {
      const o = g(key)
      add(box(1.6, 0.14, 1.2, 0.03), M.steel, 0, 0.07, 0, o); add(box(1.25, 0.95, 0.8, 0.03), M.white, 0, 0.6, -0.1, o)
      for (const x of [-0.56, -0.19, 0.19, 0.56]) add(rod(0.065, 0.075, 0.95, 18), M.white, x, 0.6, 0.45, o)
      add(box(1.55, 0.36, 1.15, 0.03), color, 0, 1.24, 0, o); sign(text, 1.4, 0.32, 0, 1.24, 0.585, o, 104)
      add(new ExtrudeGeometry(outline([[-0.78, 0], [0.78, 0], [0, 0.4]]), { depth: 1.05, bevelEnabled: false }), M.white, 0, 1.42, -0.52, o)
    }
  }
  // Delante, los meses que cuenta el informe
  const months = signs.months.map((letter, i) => {
    const x = (i - 5.5) * 1.5, tile = add(box(1.2, 0.14, 0.95, 0.05), mat('#2a6fd8', 0.6), x, 0.07, 2.75), up = new Group()
    up.rotation.x = -Math.PI / 2; up.position.set(x, 0.146, 2.75); scene.add(up); sign(letter, 0.8, 0.8, 0, 0, 0, up, 420)
    return tile
  })

  let model = null, view = 'follow', focus = null, tags = [], until = 0, clock = 0, tView = 0, tagsFrom = 0, pos = 0, goalPos = 0
  let unit = 1, low = 0, now = []   // now: los niveles de cada parada, que van hacia los del modelo
  const count = () => model.stops.length, px = (i) => (i - count() / 2) * STEP
  const y = (v) => BASE + (v - low) * unit
  const put = (m, x, a, b, dy = 0) => {
    const h = Math.max(Math.abs(b - a) * unit, 0.012)
    m.scale.set(1, h, 1); m.position.set(x, y(Math.min(a, b)) + h / 2 + dy, 0)
  }
  const stand = (m, x, h, z = 0) => { m.visible = h > 0.05; m.scale.y = Math.max(h, 0.01); m.position.set(x, BASE + h / 2, z) }
  function shotFor() {
    const n = count() + 1
    if (view === 'all') return all(n)
    if (view === 'sim') return { ...all(n), aim: V(1.6, 3.4, 0), w: Math.max(n * STEP + 6, 20), ym: -0.1 }
    const x = px(goalPos), side = goalPos < count() - 1 ? 1.6 : 0.2
    return { aim: V(x + side, 3.3, 0), dir: V(-0.2, 0.17, 1), w: 16, h: 9.6, y: 0.115, wm: 7.6, xm: x - (goalPos ? 0.9 : 0), hm: 0.46, ym: 0.09 }
  }

  /* ---------- Etiquetas: encima de cada parada; si dos se pisan, la segunda sube ---------- */
  const p = V(0, 0, 0)
  function place() {
    const seen = new Set(), placed = [], [W, H] = stage.size()
    if (model && clock > tagsFrom) for (const tag of tags) {
      const i = tag.id === END ? count() : model.stops.findIndex((s) => s.key === tag.id)
      if (tag.zero) p.set(px(-0.62), y(0), DEPTH / 2)
      else {
        if (pos < i - 0.25) continue
        const s = now[i], edge = i === count() ? Math.max(0, now.at(-1)[1]) : Math.max(s[0], s[1])
        p.set(px(i), y(edge) + 0.18, 0)
      }
      p.project(camera)
      if (view === 'follow' && Math.abs(p.x) > 0.93) continue   // la parada ya ha salido del plano
      const c = chip(tag); seen.add(tag.id)
      placed.push({ c, x: ((p.x + 1) / 2) * W, y: ((1 - p.y) / 2) * H, w: c.el.offsetWidth, h: c.el.offsetHeight })
    }
    placed.forEach((q, i) => {
      q.x = MathUtils.clamp(q.x, q.w / 2 + 6, W - q.w / 2 - 6)
      for (let again = true, k = 0; again && k < 12; k++) {
        again = false
        for (const o of placed.slice(0, i)) if (Math.abs(o.x - q.x) < (o.w + q.w) / 2 + 3 && q.y > o.y - o.h - 4 && q.y - q.h < o.y + 4) { q.y = o.y - o.h - 5; again = true }
      }
      q.c.el.style.transform = `translate(${q.x - q.w / 2}px,${q.y - q.h}px)`
    })
    stage.showOnly(seen)
  }

  /* ---------- Bucle ---------- */
  function step(dt, near, at) {
    clock = at
    if (!model) return
    const T = clock - tView, n = count(), span = model.top - model.low || 1
    unit += (HEIGHT / span - unit) * near(5); low += (model.low - low) * near(5)
    now.forEach((s, i) => { for (const k of [0, 1]) s[k] += ((k ? model.stops[i].to : model.stops[i].from) - s[k]) * near(5) })
    if (T > 0.3) pos = calm ? goalPos : Math.min(goalPos, pos + dt / 1.5)
    const i = Math.min(n - 1, Math.floor(pos)), f = pos - i, cut = Math.min(n - 1, f > CUT ? i + 1 : i), off = (key) => focus && !focus.includes(key)
    const move = ease(MathUtils.clamp(f / CUT, 0, 1)), left = now[cut][1], end = pos > n - 0.5

    // La torre: lo que queda después del último corte
    // Parada junto a un trozo que comparte su sitio (una subida, o una bajada bajo cero), la torre solo dibuja lo que no es trozo
    const from = now[cut][0], still = pos < n && cut > 0 && (f === 0 || f > CUT) && Math.abs(left - from) * unit > 0.004
    const shared = still && (Math.sign(from) !== Math.sign(left) ? 0 : Math.abs(left) > Math.abs(from) ? from : left)
    put(tower, px(pos >= n ? n : i + move), 0, still ? shared : left)
    tower.scale.x = tower.scale.z = still ? 1 : 1.01; tower.visible = !still || Math.abs(shared) * unit > 0.004
    tower.material.color.lerp(left < 0 ? LOSS : end ? (off(END) ? DIM : LIME) : GOLD, near(6))
    first.visible = pos > 0.02; put(first, px(0), 0, now[0][1]); first.material.color.lerp(off('P1') ? DIM : now[0][1] < 0 ? LOSS : GOLD, near(6))
    plates.forEach((m, k) => { m.visible = k <= n; m.position.x = px(k); m.material = k === n ? M.teal : M.navy })
    for (const [key, o] of Object.entries(pieces)) {
      const s = model.stops.findIndex((x) => x.key === key), on = s > 0, x = px(s)
      const k = on ? MathUtils.clamp((pos - (s - 1) - CUT) / (1 - CUT), 0, 1) : 0, free = on ? ease(MathUtils.clamp((pos - s - 0.1) * 3, 0, 1)) : 0
      const done = on && calm && pos >= s ? 1 : free, [a, b] = on ? now[s] : [0, 0], plus = b > a, under = y(Math.min(a, b)) - BASE
      o.mesh.visible = k > 0 && Math.abs(b - a) * unit > 0.004
      put(o.mesh, x, a, b, plus ? (1 - ease(k)) * 1.6 : Math.sin(k * Math.PI) * 0.3)
      if (off(key)) o.mesh.material.color.copy(DIM); else o.mesh.material.color.copy(plus ? GREEN : GOLD).lerp(plus ? GREEN : RED, Math.min(1, k * 2.2))
      o.legs.forEach((m, j) => stand(m, x + (j ? 1 : -1) * (WIDTH / 2 - 0.06), under * done, -DEPTH / 2 + 0.06))
      o.guide.visible = k > 0.9; o.guide.position.set(x - STEP / 2, y(a), 0)
      const fit = Math.min(1, Math.max(0.01, under / 2)); o.mini.visible = done > 0.02 && fit > 0.2; o.mini.position.x = x; o.mini.scale.setScalar(Math.max(0.01, done * fit))
    }
    if (!calm) pieces.P8.mini.userData.wheel.rotation.z += dt
    zero.visible = -low * unit > 0.05
    glass.scale.x = (n + 1) * STEP; glass.position.y = y(0)
    props.forEach((m, j) => stand(m, ((j ? 1 : -1) * (n + 1) * STEP) / 2, y(0) - BASE, -DEPTH / 2 - 0.2))
    months.forEach((m, j) => m.material.color.lerp(j < until && (calm || T * 5 > j || goalPos > 0) ? monthOn : monthOff, near(9)))
  }
  const monthOn = new Color('#5bb03a'), monthOff = new Color('#2a6fd8')

  stage.run({ step, place, viewTime: () => clock - tView, meshes: () => [first, tower, ...Object.values(pieces).map((o) => o.mesh)],
    tag: (mesh) => tags.find((x) => x.pick && x.id === (mesh === tower && pos < count() ? 'P1' : mesh.userData.code)) })

  return {
    show({ model: next, to, view: v, focus: f = null, months: m, tags: list }) {
      const start = !model, before = goalPos, target = to === END ? next.stops.length : next.stops.findIndex((s) => s.key === to)
      const moved = start || v !== view || target !== before
      model = next; view = v; focus = f; until = m; tags = list; goalPos = target
      if (start) { unit = HEIGHT / (next.top - next.low || 1); low = next.low; now = next.stops.map((s) => [s.from, s.to]) }
      if (start || calm || target < before) pos = target
      if (!moved) return
      // Un salto de varias paradas se anda deprisa: como mucho, las dos últimas
      pos = Math.max(pos, target - 2)
      tView = clock; tagsFrom = clock + (calm ? 0 : 0.35)
      frameShot(shotFor(), start ? 0 : v === 'follow' && target > before ? Math.max(1.6, (target - before) * 1.5) : 1.7)
    },
    dispose() { stage.dispose() },
  }
}
