// v1.10.0 · FIJOS DISCONTINUOS (ADR 0121): las fórmulas de la antigüedad, de la prorrata de días y del llamamiento, como funciones puras.
// Las cifras de la pantalla las calcula SQL (0146); aquí están las mismas fórmulas para las pruebas y lo que hace falta para dibujar.
import { cents } from './assets'

const DAY = 86400000
const at = (d) => Date.parse(`${d}T00:00:00Z`)
const iso = (ms) => new Date(ms).toISOString().slice(0, 10)
const euros = (v) => cents(v) / 100
const live = (periods) => (periods ?? []).filter((p) => p.status !== 'cancelled')

// Los días que hay entre dos fechas, las dos incluidas
export const daysBetween = (from, to) => Math.max(Math.round((at(to) - at(from)) / DAY) + 1, 0)

// ---------- La antigüedad ----------
// Toda la relación, en años, meses y días. El último día también cuenta (igual que erp.seniority)
export function seniority(start, date) {
  if (date < start) return { years: 0, months: 0, days: 0 }
  const a = new Date(at(start)), b = new Date(at(date) + DAY)
  let months = (b.getUTCFullYear() - a.getUTCFullYear()) * 12 + b.getUTCMonth() - a.getUTCMonth()
  let days = b.getUTCDate() - a.getUTCDate()
  if (days < 0) { months -= 1; days += new Date(Date.UTC(a.getUTCFullYear(), a.getUTCMonth() + 1, 0)).getUTCDate() }   // como age() en SQL: los días del mes en que empezó
  return { years: Math.floor(months / 12), months: months % 12, days }
}
// Lo trabajado: los días de los periodos de actividad. Los anulados no cuentan
export const activeDays = (periods, from, to) => live(periods).reduce((s, p) => {
  const a = p.start_date > from ? p.start_date : from, b = p.end_date && p.end_date < to ? p.end_date : to
  return s + (b >= a ? daysBetween(a, b) : 0)
}, 0)
// En meses, para la indemnización: el mes empezado cuenta entero
export const workedMonths = (days) => Math.ceil((days * 12) / 365)

// ---------- La nómina ----------
// La parte de un importe del mes que toca a unos días. Con el mes entero, el importe tal cual
export const monthShare = (amount, days, monthDays) => (days >= monthDays ? amount : euros((amount * days) / monthDays))
// Lo que se cobra al mes con las pagas repartidas
export const monthPay = (base, extras) => euros(base + euros((base * extras) / 12))

// ---------- El llamamiento ----------
// Por antigüedad y, si empatan, por código. Solo quien está libre esos días
export const callOrder = (people) => [...people].sort((a, b) => a.start.localeCompare(b.start) || a.code.localeCompare(b.code))
// Llamar a los que hagan falta para cubrir unas horas, y lo que cuestan con la Seguridad Social de la empresa
export function callUpOption({ missing, pool, ss }) {
  const called = []
  let hours = 0
  for (const p of pool) {
    if (hours >= missing) break
    called.push(p); hours += p.hours
  }
  const gross = euros(called.reduce((s, p) => s + p.pay, 0))
  return { number: called.length, people: called, hours, gross, cost: euros(gross * (1 + ss / 100)), left: Math.max(missing - hours, 0) }
}

// ---------- La pantalla ----------
// El año en una barra: dónde empieza y cuánto ocupa cada periodo, en % del año
export function yearBar(periods, year) {
  const first = `${year}-01-01`, last = `${year}-12-31`, total = daysBetween(first, last)
  return live(periods).filter((p) => p.start_date <= last && (p.end_date ?? last) >= first)
    .map((p) => { const a = p.start_date > first ? p.start_date : first, b = p.end_date && p.end_date < last ? p.end_date : last
      return { id: p.id, from: a, to: b, left: ((daysBetween(first, a) - 1) / total) * 100, width: (daysBetween(a, b) / total) * 100 } })
    .sort((a, b) => a.left - b.left)
}
// Desde cuándo está en inactividad: el día siguiente al último periodo que ya acabó
export function inactiveSince(periods, date) {
  const ends = live(periods).map((p) => p.end_date).filter((d) => d && d < date).sort()
  return ends.length ? iso(at(ends[ends.length - 1]) + DAY) : null
}
// Lo que se propone al abrir el formulario: el primer día del mes siguiente a esa fecha
export const nextStart = (date) => { const [y, m] = date.split('-').map(Number); return iso(Date.UTC(y, m, 1)) }
export const callOk = ({ start, end, notice, number }) => Boolean(start && notice && notice <= start && (!end || end >= start) && Number.isInteger(Number(number)) && Number(number) >= 1)
