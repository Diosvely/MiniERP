// v1.0.0 · CARGA Y CAPACIDAD EN PERSONAS (ADR 0111): las fórmulas del balance y de las salidas, como funciones puras. Las cifras
// de la pantalla las calcula SQL (0139); aquí están las mismas fórmulas para las pruebas y lo que hace falta para dibujar.
import { toNumber } from './daily'

const r2 = (v) => (v < 0 ? -1 : 1) * Math.round((Math.abs(v) + 1e-9) * 100) / 100
const ceil = (v) => Math.ceil(r2(v))

// ---------- La carga y la capacidad ----------
export const hoursNeeded = (left, hoursUnit) => left * hoursUnit
export const capacityHours = (people) => people.reduce((s, p) => s + p.days * p.hoursDay, 0)
// Las horas que ha costado de verdad cada unidad. Sin nada hecho no hay ritmo real
export const realHoursUnit = (used, done) => (done > 0 ? used / done : null)
export function balance({ left, hoursUnit, capacity }) {
  const hours = hoursNeeded(left, hoursUnit)
  return { hours: r2(hours), missing: r2(Math.max(hours - capacity, 0)), spare: r2(Math.max(capacity - hours, 0)) }
}

// ---------- Las salidas ----------
// Lo que puede hacer de más una persona: hasta el máximo del año y sin pisar el descanso entre jornadas de los días que quedan
export const overtimeRoom = ({ before, hoursDay, days }, { cap = 80, rest = 12 } = {}) => Math.max(Math.min(cap - before, (24 - rest - hoursDay) * days), 0)

// Repartir unas horas a partes iguales sin pasar del tope de cada uno. Lo que no cabe en uno pasa a los demás
export function share(hours, room) {
  const v = room.map(() => 0)
  let left = Math.max(hours, 0)
  for (;;) {
    const open = room.filter((x, i) => x - v[i] > 1e-9).length
    if (!open || left <= 1e-9) return v.map(r2)
    const part = Math.max(Math.ceil(r2((100 * left) / open)) / 100, 0.01)
    room.forEach((x, i) => {
      const add = Math.min(part, x - v[i], left)
      if (add > 0) { v[i] += add; left -= add }
    })
  }
}
export const overtimeCost = (hours, wage, pct, ss) => r2((hours * wage * pct * (1 + ss / 100)) / 100)
export function tempCost({ days, hoursDay, wage, ss, calendarDays, severanceDays }) {
  const pay = r2(days * hoursDay * wage * (1 + ss / 100)), severance = r2((severanceDays * hoursDay * wage * calendarDays) / 365)
  return { pay, severance, total: r2(pay + severance) }
}
// Lo que se queda sin hacer con unas horas: unidades enteras y su margen
export function lost({ left, hoursUnit, capacity, margin }) {
  const units = left - Math.floor(r2(left * Math.min(capacity / hoursNeeded(left, hoursUnit), 1) * 1000) / 1000)
  return { units, amount: r2(units * margin) }
}
// Las tres salidas de una lectura, comparadas con no hacer nada. B: un temporal y las horas extra que aún falten
export function options({ left, hoursUnit, capacity, margin, people, wage, overtimePct = 125, ss, cap, rest, temp }) {
  const missing = Math.max(hoursNeeded(left, hoursUnit) - capacity, 0), none = lost({ left, hoursUnit, capacity, margin })
  const overtime = (need) => {
    const hours = share(ceil(need), people.map((p) => overtimeRoom(p, { cap, rest }))), covered = r2(hours.reduce((s, x) => s + x, 0))
    return { hours: ceil(need), covered, people: hours, fits: covered >= ceil(need), cost: overtimeCost(covered, wage, overtimePct, ss) }
  }
  const against = (extra, cost) => r2(none.amount - lost({ left, hoursUnit, capacity: capacity + extra, margin }).amount - cost)
  const a = overtime(missing), t = tempCost({ ...temp, wage, ss }), put = (temp.days - temp.training) * temp.hoursDay, more = overtime(Math.max(missing - put, 0)), cost = r2(t.total + more.cost)
  return { A: { ...a, result: against(a.covered, a.cost) }, B: { ...t, productive: put, overtime: more, cost, result: against(put + more.covered, cost) }, C: { ...none, cost: 0, result: 0 } }
}

// ---------- El plus ----------
// Lo hecho por encima de la norma con las horas usadas. Por debajo no hay plus, y tampoco descuento
export const overNorm = (units, normHours, hours) => (normHours > 0 ? r2(Math.max(units - (units * hours) / normHours, 0)) : 0)
export function bonus({ units, normHours, hours, perUnit, ss }) {
  const over = overNorm(units, normHours, hours), amount = r2(over * perUnit)
  return { over, amount, withSs: r2(amount * (1 + ss / 100)) }
}

// ---------- Las pantallas ----------
export const READINGS = ['norm', 'real']
// La barra de una lectura: lo que cubre la plantilla, lo que falta y dónde está el 100 % de la más larga
export function bars(total) {
  const top = Math.max(Number(total.capacity), ...READINGS.map((k) => Number(total[k]?.hours ?? 0)), 1)
  const pct = (v) => r2((100 * v) / top)
  return { capacity: pct(Number(total.capacity)), readings: READINGS.filter((k) => total[k]).map((k) => {
    const hours = Number(total[k].hours), missing = Number(total[k].missing)
    return { key: k, hours, missing, covered: pct(hours - missing), gap: pct(missing) }
  }) }
}
// El puesto que va más justo: al que más horas le faltan; si no le faltan a ninguno, al que menos le sobran
export function tightest(posts) {
  const worst = (p) => Math.max(...READINGS.filter((k) => p[k]).map((k) => Number(p[k].hours) - Number(p.capacity)))
  return posts.reduce((a, p) => (worst(p) > worst(a) ? p : a))
}
// La norma se puede escribir de dos formas: unidades por hora u horas por unidad
export const inverse = (v) => (v > 0 ? 1 / v : null)
export const PARAMS = ['overtime_pct', 'overtime_cap', 'overtime_warn', 'rest_hours', 'ss_pct', 'severance_days', 'training_days', 'temp_wage', 'bonus_per_unit']
const OPTIONAL = ['ss_pct', 'temp_wage']
const RANGE = { overtime_pct: [100, 400], overtime_cap: [0, 80], overtime_warn: [0, 80], rest_hours: [12, 24], ss_pct: [0, 100], severance_days: [0, 60], training_days: [0, 30], temp_wage: [0, 1e5], bonus_per_unit: [0, 1e5] }
export const paramForm = (settings) => Object.fromEntries(PARAMS.map((k) => [k, settings[k] == null ? '' : String(Number(settings[k])).replace('.', ',')]))
// Lo escrito, en números, y qué casillas no valen. Vacío solo vale donde el programa sabe calcularlo
export function readParams(form) {
  const values = {}, bad = []
  for (const k of PARAMS) {
    const empty = String(form[k] ?? '').trim() === '', n = toNumber(form[k]), [lo, hi] = RANGE[k]
    values[k] = empty ? null : n
    if (empty ? !OPTIONAL.includes(k) : !(n >= lo && n <= hi) || (k === 'training_days' && !Number.isInteger(n))) bad.push(k)
  }
  if (!bad.length && values.overtime_warn > values.overtime_cap) bad.push('overtime_warn')
  return { values, bad }
}
