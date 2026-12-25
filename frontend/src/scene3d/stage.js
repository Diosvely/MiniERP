import {
  AmbientLight, CanvasTexture, Color, CylinderGeometry, DirectionalLight, HemisphereLight, Mesh, MeshPhysicalMaterial,
  MeshStandardMaterial, NeutralToneMapping, PCFSoftShadowMap, PerspectiveCamera, PlaneGeometry, PMREMGenerator, Raycaster, Scene,
  ShadowMaterial, Shape, SRGBColorSpace, Vector2, Vector3, WebGLRenderer,
} from 'three'
import { OrbitControls } from 'three/addons/controls/OrbitControls.js'
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js'
import { RoomEnvironment } from 'three/addons/environments/RoomEnvironment.js'

// v1.2.0 · EL ESCENARIO COMÚN DE LAS MAQUETAS (ADR 0113): luces, cámara, piezas, etiquetas y toques. Cada informe pone lo suyo
// encima (balanceScene.js, incomeScene.js). Salió de la maqueta del Balance, sin cambiar lo que se ve.
//   shot = { aim, dir, w, h, y, wm, xm, hm, ym }: qué se encuadra; las que acaban en «m», para el móvil en vertical
export const V = (x, y, z) => new Vector3(x, y, z)
export const ease = (k) => (k < 0.5 ? 4 * k * k * k : 1 - (-2 * k + 2) ** 3 / 2)

export function createStage({ canvas, labels, onPick, shot: firstShot, toneOf = () => null }) {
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
  function sign(text, w, h, x, y, z, parent, px = 100, color = '#fff') {
    const c = document.createElement('canvas'); c.width = 640; c.height = Math.round((640 * h) / w)
    const g = c.getContext('2d')
    Object.assign(g, { fillStyle: color, textAlign: 'center', textBaseline: 'middle', font: `800 ${px}px system-ui, "Segoe UI", sans-serif` })
    g.fillText(text, 320, c.height / 2 + px * 0.05, 600)
    const map = new CanvasTexture(c); map.colorSpace = SRGBColorSpace; map.anisotropy = 8
    const m = new Mesh(new PlaneGeometry(w, h), new MeshStandardMaterial({ map, transparent: true, roughness: 0.6 }))
    m.position.set(x, y, z); parent.add(m)
  }
  const gloss = (color) => new MeshPhysicalMaterial({ color, roughness: 0.28, clearcoat: 0.7, clearcoatRoughness: 0.15 })
  const ground = new Mesh(new PlaneGeometry(240, 240), new ShadowMaterial({ color: '#04204f', opacity: 0.5 }))
  ground.rotation.x = -Math.PI / 2; ground.position.y = -0.3; ground.receiveShadow = true; scene.add(ground)

  let W = 1, H = 1, flight = null, shot = firstShot, shift = null, clock = 0, last = 0, frameId = 0, touching = false
  const narrow = () => W / H < 0.9

  /* ---------- Cámara ---------- */
  function goal(s) {
    const n = narrow(), tan = Math.tan((camera.fov * Math.PI) / 360), w = n ? s.wm : s.w
    const dist = Math.max(s.h / 2 / tan / (n ? s.hm ?? 0.5 : 0.68), w / 2 / tan / (W / H) / 0.94)
    const aim = s.aim.clone(); if (n) aim.x = s.xm ?? 0
    return { aim, pos: aim.clone().addScaledVector(s.dir.clone().normalize(), dist) }
  }
  function frameShot(s, seconds) {
    shot = s; const g = goal(s)
    if (!seconds || calm) { camera.position.copy(g.pos); controls.target.copy(g.aim); flight = null; return }
    flight = { p0: camera.position.clone(), a0: controls.target.clone(), ...g, t0: clock, d: seconds }
  }
  function lift(k) {   // sube la maqueta para dejar sitio al rótulo
    const y = narrow() ? shot.ym : shot.y
    shift = shift === null ? y : shift + (y - shift) * k
    camera.setViewOffset(W, H, 0, H * shift, W, H)
  }
  function resize() {
    W = innerWidth; H = innerHeight
    renderer.setSize(W, H, false); camera.aspect = W / H
    frameShot(shot, 0); shift = null; lift(1)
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
      c.el.className = `b3d-eti${tag.alert ? ' mal' : ''}${tag.pick ? ' toca' : ''}${tag.quiet ? ' quieta' : ''}${tag.tall ? ' alta' : ''}`; c.el.disabled = !tag.pick
      c.el.style.setProperty('--tono', tag.alert ? 'transparent' : toneOf(tag) ?? 'transparent')   // la raya del color de su bloque
      c.el.children[0].textContent = tag.name; c.el.children[1].textContent = tag.amount ?? ''
      if (tag.hint && !c.el.children[2]) c.el.append(document.createElement('small'))   // cómo se lee, en otra línea
      if (c.el.children[2]) c.el.children[2].textContent = tag.hint ?? ''
    }
    return c
  }
  const showOnly = (seen) => { for (const [id, c] of chips) c.el.classList.toggle('ver', seen.has(id)) }

  // Etiquetas encima de su sitio (p, en el mundo); si dos se pisan, la segunda sube. inside: las que se salen del plano no se ven
  function stack(items, inside = false) {
    const seen = new Set(), placed = []
    for (const { tag, p } of items) {
      if (!p) continue
      p.project(camera)
      if (inside && Math.abs(p.x) > 0.93) continue
      const c = chip(tag); seen.add(tag.id)
      placed.push({ c, x: ((p.x + 1) / 2) * W, y: ((1 - p.y) / 2) * H, w: c.el.offsetWidth, h: c.el.offsetHeight })
    }
    placed.forEach((q, i) => {
      q.x = Math.max(q.w / 2 + 6, Math.min(W - q.w / 2 - 6, q.x))
      for (let again = true, k = 0; again && k < 12; k++) {
        again = false
        for (const o of placed.slice(0, i)) if (Math.abs(o.x - q.x) < (o.w + q.w) / 2 + 3 && q.y > o.y - o.h - 4 && q.y - q.h < o.y + 4) { q.y = o.y - o.h - 5; again = true }
      }
      q.c.el.style.transform = `translate(${q.x - q.w / 2}px,${q.y - q.h}px)`
    })
    showOnly(seen)
  }

  // Tocar un bloque es lo mismo que tocar su etiqueta
  const ray = new Raycaster(), mouse = new Vector2()
  let down = null, touch = null
  const onDown = (e) => { down = [e.clientX, e.clientY] }
  const onUp = (e) => {
    if (!down || !touch || Math.hypot(e.clientX - down[0], e.clientY - down[1]) > 6) return
    mouse.set((e.clientX / W) * 2 - 1, 1 - (e.clientY / H) * 2); ray.setFromCamera(mouse, camera)
    const hit = ray.intersectObjects(touch.meshes().filter((m) => m.visible))[0], tag = hit && touch.tag(hit.object)
    if (tag) onPick(tag)
  }
  const onStart = () => { touching = true; flight = null }, onEnd = () => { touching = false }
  canvas.addEventListener('pointerdown', onDown); canvas.addEventListener('pointerup', onUp)
  controls.addEventListener('start', onStart); controls.addEventListener('end', onEnd)
  addEventListener('resize', resize)
  resize()

  return {
    calm, scene, camera, M, mat, gloss, add, box, rod, outline, sign, chip, showOnly, stack, narrow, frameShot,
    size: () => [W, H], time: () => clock,
    // step(dt, near, clock): mueve la maqueta · place(): coloca las etiquetas · meshes() y tag(mesh): qué se puede tocar
    // viewTime(): segundos desde que empezó el paso (el giro lento)
    run({ step, place, meshes, tag, viewTime }) {
      touch = { meshes, tag }
      const loop = (ms) => {
        frameId = requestAnimationFrame(loop)
        const dt = Math.min(0.05, (ms - last) / 1000 || 0.016); last = ms; clock += dt
        const near = (k) => (calm ? 1 : 1 - Math.exp(-dt * k))
        if (flight) {
          const k = Math.min(1, (clock - flight.t0) / flight.d), s = ease(k)
          camera.position.lerpVectors(flight.p0, flight.pos, s); controls.target.lerpVectors(flight.a0, flight.aim, s); if (k === 1) flight = null
        }
        lift(near(3))
        controls.autoRotate = !flight && !calm && !touching; controls.autoRotateSpeed = 0.4 * Math.cos(viewTime() * 0.22)
        controls.update(dt)
        step(dt, near, clock)
        renderer.render(scene, camera); place()
      }
      frameId = requestAnimationFrame(loop)
    },
    dispose() {
      cancelAnimationFrame(frameId)
      canvas.removeEventListener('pointerdown', onDown); canvas.removeEventListener('pointerup', onUp)
      removeEventListener('resize', resize)
      controls.dispose()
      scene.traverse((o) => { o.geometry?.dispose(); for (const m of [o.material].flat()) { m?.map?.dispose(); m?.dispose() } })
      envMap.dispose(); renderer.dispose()
      for (const c of chips.values()) c.el.remove()
    },
  }
}
