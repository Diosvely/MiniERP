import { BoxGeometry, CanvasTexture, Color, DoubleSide, EdgesGeometry, Group, LineBasicMaterial, LineSegments, Mesh, MeshBasicMaterial, MeshPhysicalMaterial, MeshStandardMaterial, PlaneGeometry, SRGBColorSpace } from 'three'
import { V, createStage, ease } from './stage'

// v1.5.0 · EL MURO DE LOS RATIOS Y SUS MAQUETAS (ADR 0116). Una ficha por ratio con el color de su zona y, para cada pregunta, unos bloques
// que se comparan. Solo dibuja lo que le da ratios3d.js: un grupo por maqueta, y se ve el del paso.
//   createRatiosScene({ canvas, labels, wall, boards, lanes, signs, onPick }) → { show, dispose }
//     wall: [{ title, ask, codes }] · signs: { col, block, lane, code }: los nombres pintados
//   show({ view, board, tiles: { código: { text, tone, delta } }, after, tags }): after = las fichas tras la operación (llegan después)
const Y0 = 0.8, DEEP = 2, STEP = 3.95, FONT = 'system-ui, "Segoe UI", sans-serif'
const TONE = { ok: '#c8f560', out: '#ffb224', none: '#dfe9fb' }
const COLOR = { cash: '#ffc815', recv: '#ff8a1f', inv: '#ffffff', pc: '#ff8fa6', pnc: '#c3a2ff', pn: '#c8f560', act: '#12b5a6', orange: '#ff8a1f', gold: '#ffc815', lime: '#c8f560', white: '#ffffff' }
const LANE = { DIO: '#ff8a1f', DSO: '#c8f560', DPO: '#ff8fa6' }, HOLE = '#ff4b3e', BACK = new Color('#1c4f9e')
const wall = { aim: V(0, 4.35, 0), dir: V(0.03, 0.06, 1), w: 21, h: 9.6, y: 0.115, wm: 8.8, hm: 0.5, ym: 0.09 }
const board = { aim: V(0, 3.9, 0), dir: V(0.05, 0.13, 1), w: 17.5, h: 10.6, y: 0.115, wm: 13, hm: 0.46, ym: 0.09 }
const SHOTS = {
  wall, sim: { ...wall, aim: V(3.2, 4.35, 0), w: 27.5, h: 10.6, ym: -0.085 },
  liquidity: { ...board, wm: 15.5 }, margin: { ...board, wm: 13.6 }, yield: { ...board, dir: V(-0.05, 0.13, 1), wm: 13.6 }, cash: { ...board, wm: 14 }, solvency: { ...board, dir: V(-0.05, 0.13, 1), wm: 14.6 },
  activity: { ...board, aim: V(0, 1.2, 0), dir: V(0.05, 0.5, 1), w: 19, h: 9.4, wm: 17 },
}

export function createRatiosScene({ canvas, labels, wall: columns, boards, lanes, signs, onPick }) {
  const stage = createStage({ canvas, labels, onPick, shot: SHOTS.wall, toneOf: (tag) => TONE[tag.tone] ?? COLOR[tag.tone] ?? null })
  const { calm, scene, M, add, box, sign, narrow, frameShot } = stage
  const shiny = (color, extra = {}) => new MeshPhysicalMaterial({ color, roughness: 0.24, clearcoat: 1, ...extra })
  const groups = {}, grow = [], picks = {}
  const group = (id) => { const g = new Group(); g.visible = false; scene.add(g); groups[id] = g; picks[id] = []; return g }

  // Un cartel que se puede volver a pintar
  function screen(w, h, paint, x, y, z, parent) {
    const c = document.createElement('canvas'); c.width = 740; c.height = Math.round((740 * h) / w)
    const map = new CanvasTexture(c); map.colorSpace = SRGBColorSpace; map.anisotropy = 8
    const draw = () => { const g = c.getContext('2d'); g.clearRect(0, 0, c.width, c.height); paint(g, c.height); map.needsUpdate = true }
    const m = new Mesh(new PlaneGeometry(w, h), new MeshStandardMaterial({ map, transparent: true, roughness: 0.6 })); m.position.set(x, y, z); parent.add(m)
    draw()
    return draw
  }
  const write = (g, text, px, color, y) => { Object.assign(g, { font: `800 ${px}px ${FONT}`, fillStyle: color, textAlign: 'left', textBaseline: 'middle' }); g.fillText(text, 20, y, 700) }

  /* ---------- El muro: una columna por pregunta ---------- */
  const tiles = {}, colX = (i) => (i - 2) * STEP
  {
    const g = group('wall')
    add(box(20.5, 0.3, 6, 0.14), M.floor, 0, -0.15, 0.6, g); add(box(20.2, 0.5, 1.6, 0.1), M.navy, 0, 0.25, -0.1, g)
    columns.forEach(({ title, ask, codes }, i) => {
      screen(3.8, 1, (c, h) => { write(c, title, 66, TONE.ok, h * 0.29); write(c, ask, 56, '#fff', h * 0.74) }, colX(i), 7.15, 0.3, g)
      codes.forEach((code, j) => {
        const t = { code, i, text: '', delta: 0, z: 0, pop: 0, glow: 0, dim: 0, tone: 'none', late: 0.15 * i + 0.1 * j, g: new Group(), color: new Color(TONE.none) }
        t.g.position.set(colX(i), 6.12 - j, 0); g.add(t.g)
        t.mesh = add(box(3.72, 0.88, 0.42, 0.1), shiny(TONE.none, { emissive: '#ffffff', emissiveIntensity: 0 }), 0, 0, 0, t.g); t.mesh.userData.code = code; picks.wall.push(t.mesh)
        t.draw = screen(3.6, 0.82, (c, h) => {
          write(c, signs.code[code], 50, '#0c1f40', h * 0.27); write(c, t.text, 76, '#0c1f40', h * 0.7)
          if (!t.delta) return
          const u = t.delta > 0 ? -1 : 1, y = h * 0.68
          c.beginPath(); c.moveTo(660, y + 26 * u); c.lineTo(626, y - 24 * u); c.lineTo(694, y - 24 * u); c.fill()
        }, 0, 0, 0.215, t.g)
        tiles[code] = t
      })
    })
  }

  /* ---------- Las maquetas de bloques ---------- */
  const glass = new MeshPhysicalMaterial({ color: '#ffffff', transparent: true, opacity: 0.17, roughness: 0.04, clearcoat: 1, side: DoubleSide, depthWrite: false })
  const line = new LineBasicMaterial({ color: '#ffffff', transparent: true, opacity: 0.8 })
  for (const [id, b] of Object.entries(boards)) {
    const g = group(id)
    add(box(20, 0.3, 8, 0.14), M.floor, 0, -0.15, 0.3, g)
    for (const c of b.cols) { add(box(c.w, Y0, 3, 0.12), M.navy, c.x, Y0 / 2, 0, g); sign(signs.col[c.name], c.w - 0.2, 0.7, c.x, Y0 / 2, 1.51, g, 72) }
    b.blocks.forEach((q, i) => {
      const { x, w } = b.cols[q.col], h = Math.max(q.to - q.from, 0.04), inner = q.kind === 'fill' || q.kind === 'hole', wide = w - (inner ? 0.86 : 0.7), clear = q.kind === 'glass' || q.kind === 'copy'
      const geo = new BoxGeometry(wide, 1, inner ? DEEP - 0.16 : DEEP); geo.translate(0, 0.5, 0)
      const m = add(geo, clear ? glass : q.kind === 'hole' ? shiny(HOLE, { transparent: true, opacity: 0.6 }) : shiny(COLOR[q.color]), x, Y0 + q.from + (inner ? 0.02 : 0), 0, g)
      m.userData.code = q.key; picks[id].push(m)
      if (clear) { m.castShadow = m.receiveShadow = false; m.renderOrder = 2; const e = new LineSegments(new EdgesGeometry(geo), line); m.add(e) }
      const name = new Group(); name.position.set(x, Y0 + q.from + h / 2, DEEP / 2 + 0.012); g.add(name)
      if (signs.block[q.name] && h > 0.5) sign(signs.block[q.name], wide - 0.1, 0.6, 0, 0, 0, name, 80, q.kind === 'hole' ? '#fff' : '#0c1f40')
      // el cristal ya está; lo demás crece, y las copias se apilan al final
      grow.push({ id, m, name, h: h - (h > 0.3 && !inner ? 0.025 : 0), late: q.kind === 'glass' ? -1 : q.kind === 'copy' ? 1.4 + i * 0.25 : 0.2 + i * 0.3 })
    })
  }

  /* ---------- Los días: un carril por periodo ---------- */
  const LONG = 13, unit = LONG / lanes.max, x0 = -5.2, laneZ = (i) => (i - (lanes.list.length - 1) / 2) * 2.3, half = lanes.list.length * 1.15
  {
    const g = group('activity')
    add(box(20, 0.3, 8.4, 0.14), M.floor, 0, -0.15, 0.3, g)
    for (let k = 0; k <= lanes.max / lanes.tick; k++) {
      const x = x0 + k * lanes.tick * unit
      add(new BoxGeometry(0.05, 0.02, half * 2), M.line, x, 0.14, 0, g).castShadow = false; sign(String(k * lanes.tick), 1.3, 0.55, x, 0.28, half + 0.3, g, 200)
    }
    lanes.list.forEach((l, i) => {
      const z = laneZ(i), geo = new BoxGeometry(1, 0.85, 1.15); geo.translate(0.5, 0, 0)
      add(box(LONG + 0.3, 0.12, 1.6, 0.05), M.navy, x0 + LONG / 2, 0.06, z, g)
      add(box(3.1, 0.95, 1.5, 0.1), M.navy, x0 - 1.75, 0.47, z, g); 
      const name = new Group(); name.position.set(x0 - 1.75, 0.955, z); name.rotation.x = -Math.PI / 2; g.add(name); sign(signs.lane[l.code], 3, 0.9, 0, 0, 0, name, 118)
      const bar = add(geo, shiny(LANE[l.code]), x0, 0.56, z, g); bar.userData.code = l.code; picks.activity.push(bar)
      const cut = add(new BoxGeometry(0.14, 0.95, 1.25), new MeshBasicMaterial({ color: '#1257b8' }), x0 + LONG * 0.88, 0.57, z, g); cut.rotation.z = -0.2; cut.castShadow = cut.receiveShadow = false
      Object.assign(l, { bar, cut_: cut, z, late: 0.3 + i * 0.4, size: Math.max(l.days * unit, 0.04) })
    })
    if (lanes.gate) {
      const x = x0 + lanes.gate * unit, m = shiny(TONE.ok)
      for (const z of [-half, half]) add(box(0.2, 3, 0.2, 0.08), m, x, 1.5, z, g)
      add(box(0.22, 0.24, half * 2 + 0.2, 0.06), m, x, 3, 0, g)
    }
  }

  let shownBoard = null, framed = 'wall', shownView = null, tags = [], next = null, nextAt = 0, clock = 0, tView = 0, look = [0], lookFrom = 0, moved = 0
  const popped = () => Object.values(tiles).some((t) => t.pop)
  function paint(list, live) {
    for (const t of Object.values(tiles)) {
      const q = list[t.code], text = q?.text ?? '', delta = live ? q?.delta ?? 0 : 0
      if (text !== t.text || delta !== t.delta) { t.text = text; t.delta = delta; t.draw() }
      t.tone = q?.tone ?? 'none'; t.pop = delta || (live && q?.moved) ? 1 : 0; t.glow = t.pop && !calm ? 1.4 : 0
    }
    const seen = [...new Set(Object.values(tiles).filter((t) => t.pop).map((t) => t.i))]
    look = seen.length ? seen : columns.map((_, i) => i); lookFrom = clock
  }

  function step(dt, near, at) {
    clock = at
    const T = clock - tView
    if (next && clock >= nextAt) { paint(next, true); next = null }
    for (const q of grow) {
      if (q.id !== shownBoard) continue
      const k = calm || q.late < 0 ? 1 : ease(Math.max(0, Math.min(1, (T - q.late) / 0.8)))
      q.m.scale.y = Math.max(0.001, q.h * k); q.m.visible = k > 0.01; q.name.visible = k > 0.97
    }
    if (shownBoard === 'activity') for (const l of lanes.list) { const k = calm ? 1 : ease(Math.max(0, Math.min(1, (T - l.late) / (0.6 + l.size / 9)))); l.bar.scale.x = Math.max(0.01, l.size * k); l.cut_.visible = l.cut && k > 0.95 }
    if (shownBoard !== 'wall') return
    const dim = popped()
    for (const t of Object.values(tiles)) {
      t.g.scale.setScalar(shownView === 'hook' && !calm ? Math.max(0.001, ease(Math.max(0, Math.min(1, (T - t.late) / 0.6)))) : 1)
      t.z += (t.pop * 0.95 - t.z) * near(5); t.g.position.z = t.z; t.glow = Math.max(0, t.glow - dt)
      t.dim += ((dim && !t.pop ? 0.6 : 0) - t.dim) * near(4)
      t.mesh.material.emissiveIntensity = t.glow ? 0.3 * Math.abs(Math.sin(t.glow * 6.7)) : 0
      t.mesh.material.color.lerp(t.color.set(TONE[t.tone]).lerp(BACK, t.dim), near(8))
    }
    if (narrow()) {   // en el móvil no caben las cinco columnas: la maqueta se desliza de una a otra
      const x = colX(look[Math.floor(Math.max(0, clock - lookFrom) / 2.6) % look.length])
      moved += (x - moved) * near(3.5)
    } else moved = 0
    groups.wall.position.x = -moved
  }

  function anchor(tag) {
    if (shownBoard === 'activity') {
      if (tag.at === 'gate') return V(x0 + lanes.gate * unit, 3.2, -half)
      const l = lanes.list.find((q) => q.code === tag.at); return l ? V(Math.min(x0 + l.size + 1.5, x0 + LONG), 1.05, l.z) : null
    }
    const b = boards[shownBoard], p = b?.tops[tag.at]; if (!p) return null
    const c = b.cols[p.col]
    return V(c.x + p.side * (c.w / 2 + (narrow() ? 0.4 : tag.hint ? 1.5 : 2.1)), Y0 + p.y + (p.side ? -0.15 : 0.25), p.side ? 1 : 0)
  }
  const place = () => stage.stack(clock - tView > (calm ? 0 : 0.9) ? tags.map((tag) => ({ tag, p: anchor(tag) })) : [])
  stage.run({ step, place, viewTime: () => clock - tView, meshes: () => picks[shownBoard] ?? [], tag: (mesh) => ({ id: mesh.userData.code, at: mesh.userData.code }) })

  return {
    show({ view, board: b, tiles: list, after = null, tags: names = [] }) {
      const turned = view !== shownView, came = b !== shownBoard
      if (turned || !after) paint(list, false)
      next = after; nextAt = clock + (turned && !calm ? 1.1 : 0)
      if (after && calm) { paint(after, true); next = null }
      for (const [id, g] of Object.entries(groups)) g.visible = id === b
      shownBoard = b; shownView = view; tags = names
      if (!turned) return
      const same = !came && b !== 'wall'   // de «la idea» a sus cuatro ratios, la maqueta no vuelve a crecer
      tView = same ? clock - 60 : clock
      const shot = view === 'sim' ? 'sim' : b   // otra maqueta es otro sitio: se corta; en el muro, la cámara se desliza
      if (shot !== framed) { frameShot(SHOTS[shot], came ? 0 : 1.2); framed = shot }
    },
    dispose() { stage.dispose() },
  }
}
