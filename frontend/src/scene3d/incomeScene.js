import { Color, Group } from 'three'
import { END, STOPS } from '../pyg3d'
import { V, createStage } from './stage'
import { STEP, createStairs, figures } from './stairs'

// v1.2.0 · LA MAQUETA DE LA CUENTA DE RESULTADOS (ADR 0113): la escalera (stairs.js) que va de las ventas al resultado y, delante, los
// meses que cuenta el informe. Solo dibuja lo que le da pyg3d.js. Se descarga al pulsar «Ver en 3D».
//   createIncomeScene({ canvas, labels, signs, onPick }) → { show, dispose } · signs: { bank, tax, months: [12 letras] }
//   show({ model, to, view, focus, months, tags }): view = 'follow' | 'all' | 'sim' · tags = [{ id: parada, name, amount, alert }]
const TONE = { P1: '#ffd012', [END]: '#8fc42c' }, DIR = V(-0.13, 0.16, 1)

export function createIncomeScene({ canvas, labels, signs, onPick }) {
  const all = (n, w = n * STEP + 3.4) => ({ aim: V(0, 3.75, 0), dir: DIR, w, h: 8.4, y: 0.115, wm: n * STEP + 0.6, hm: 0.46, ym: 0.07 })
  const stage = createStage({ canvas, labels, onPick, shot: all(9), toneOf: (tag) => TONE[tag.id] ?? (tag.zero ? null : tag.plus ? '#86d63a' : '#f0402f') })
  const { calm, scene, M, mat, add, box, sign, frameShot } = stage

  add(box(24.5, 0.3, 7, 0.14), M.floor, 0, -0.15, 0.6)
  const f = figures(stage); let wheel = null
  const stairs = createStairs(stage, { keys: STOPS.map((s) => s.key), end: END, minis: {
    P4: f.boxes, P6: f.people(), P7: f.bill, P8: (g) => { f.machine(g); wheel = g.userData.wheel }, OTHER: f.coins,
    PB: f.office(signs.bank, M.navy), TAX: f.office(signs.tax, mat('#b3261e', 0.5)),
  } })
  // Delante, los meses que cuenta el informe
  const months = signs.months.map((letter, i) => {
    const x = (i - 5.5) * 1.5, tile = add(box(1.2, 0.14, 0.95, 0.05), mat('#2a6fd8', 0.6), x, 0.07, 2.75), up = new Group()
    up.rotation.x = -Math.PI / 2; up.position.set(x, 0.146, 2.75); scene.add(up); sign(letter, 0.8, 0.8, 0, 0, 0, up, 420)
    return tile
  })

  const monthOn = new Color('#5bb03a'), monthOff = new Color('#2a6fd8')

  let view = 'follow', tags = [], until = 0, clock = 0, tView = 0, tagsFrom = 0, ready = false
  function shotFor() {
    const n = stairs.count() + 1, i = stairs.at()
    if (view === 'all') return all(n)
    if (view === 'sim') return { ...all(n), aim: V(1.6, 3.4, 0), w: Math.max(n * STEP + 6, 20), ym: -0.1 }
    const x = stairs.px(i), side = i < n - 2 ? 1.6 : 0.2
    return { aim: V(x + side, 3.3, 0), dir: V(-0.2, 0.17, 1), w: 16, h: 9.6, y: 0.115, wm: 7.6, xm: x - (i ? 0.9 : 0), hm: 0.46, ym: 0.09 }
  }
  function step(dt, near, at) {
    clock = at
    const T = clock - tView
    stairs.step(dt, near, T)
    if (!calm) wheel.rotation.z += dt
    months.forEach((m, j) => m.material.color.lerp(j < until && (calm || T * 5 > j || stairs.at() > 0) ? monthOn : monthOff, near(9)))
  }
  // La parada que se sale del plano pierde su etiqueta
  const place = () => stage.stack(ready && clock > tagsFrom ? tags.map((tag) => ({ tag, p: stairs.anchor(tag) })) : [], view === 'follow')

  stage.run({ step, place, viewTime: () => clock - tView, meshes: stairs.meshes, tag: (mesh) => tags.find((x) => x.pick && x.id === stairs.keyOf(mesh)) })

  return {
    show({ model, to, view: v, focus = null, months: m, tags: list }) {
      const changed = v !== view, { start, before, target } = stairs.set({ model, to, focus })
      view = v; until = m; tags = list; ready = true
      if (!start && !changed && target === before) return
      tView = clock; tagsFrom = clock + (calm ? 0 : 0.35)
      frameShot(shotFor(), start ? 0 : v === 'follow' && target > before ? Math.max(1.6, (target - before) * 1.5) : 1.7)
    },
    dispose() { stage.dispose() },
  }
}
