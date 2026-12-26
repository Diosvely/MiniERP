// v1.9.0 · RESERVA PARA INVERSIONES EN CANARIAS Y RESERVA DE REPOSICIÓN (ADR 0120): las mismas cuentas que hace SQL (0145: erp.ric_limit y
// erp.ffe_reserve), como funciones puras para la calculadora de ejemplo, los formularios y Vitest.
import { round2 } from './fx'
import { addDay, toNumber } from './daily'
import { parseAmount } from './practice'

export const RIC_SHARE = 90          // el 90 % de lo que se queda en la empresa (art. 27.2 Ley 19/1994)
export const KINDS = ['A', 'B', 'C', 'D']
export const EXAMPLE = { profit: '600000', dividend: '100000', legal: '0', rate: '25', amount: '300000' }
// Un importe escrito a mano: «600.000» son seiscientos mil. Lo que no es un número, NaN
export const amountOf = (text) => (String(text ?? '').trim() === '' ? 0 : /^\d[\d.\s]*(,\d*)?$/.test(String(text).trim()) ? parseAmount(text) : NaN)
const cents = (v) => Math.floor(v * 100 + 1e-6) / 100

// Con una dotación: el impuesto, lo que queda, y cuánto podría ser la RIC con esas cifras
export function ricFigures({ profit, dividend, legal, rate }, amount = 0) {
  const tax = round2(Math.max(0, profit - amount) * rate / 100), net = round2(profit - tax), undistributed = round2(net - legal - dividend)
  return { amount, tax, net, legal_reserve: legal, dividend, undistributed, cap: cents(Math.max(0, undistributed) * RIC_SHARE / 100), voluntary: round2(undistributed - amount) }
}

// El tope. Más RIC, menos impuesto; menos impuesto, más se queda en la empresa; y más tope: se repite hasta que ya no se mueve
export function ricLimit(input) {
  const share = RIC_SHARE / 100, first = ricFigures(input).undistributed
  const base = Math.max(0, input.profit), step = (x) => Math.max(0, input.profit - Math.max(0, input.profit - x) * input.rate / 100 - input.legal - input.dividend) * share
  const laps = []
  let x = Math.min(step(0), base)
  for (let i = 0; i < 200; i++) {
    const next = Math.min(step(x), base)
    laps.push({ ric: round2(x), saving: round2(x * input.rate / 100), next: round2(next) })
    if (Math.abs(next - x) < 0.0005) { x = next; break }
    x = next
  }
  let limit = cents(x)
  while (limit > 0 && limit > Math.min(ricFigures(input, limit).cap, base)) limit = round2(limit - 0.01)
  while (round2(limit + 0.01) <= Math.min(ricFigures(input, round2(limit + 0.01)).cap, base)) limit = round2(limit + 0.01)
  return { limit, laps, limited_by: limit <= 0 ? 'none' : limit === base ? 'base' : 'profit', first: round2(Math.max(0, first) * share), divisor: 1 - share * input.rate / 100 }
}

// La calculadora de ejemplo: lo escrito → las mismas piezas que devuelve erp.ric_limit
export function ricExample(form) {
  const input = Object.fromEntries(['profit', 'dividend', 'legal', 'rate'].map((k) => [k, k === 'rate' ? toNumber(form[k]) : amountOf(form[k])]))
  if (!Object.values(input).every((v) => v >= 0) || input.rate > 100) return null
  const l = ricLimit(input), without = ricFigures(input), typed = form.amount === '' ? null : amountOf(form.amount)
  if (typed !== null && !(typed >= 0)) return null
  return { ...l, profit: input.profit, rate: input.rate, without, at_limit: ricFigures(input, l.limit),
    chosen: typed === null ? null : { ...ricFigures(input, typed), saving: round2(without.tax - ricFigures(input, typed).tax), ok: typed <= l.limit } }
}

// A dónde va el beneficio, para dibujarlo: las partes suman el beneficio antes de impuestos
export const splitParts = (f) => [['tax', f.tax], ['dividend', f.dividend], ['legal', f.legal_reserve], ['ric', f.amount], ['free', Number(f.voluntary) + Number(f.offset_losses ?? 0)]]
  .map(([key, v]) => ({ key, value: Math.max(0, Number(v)) })).filter((p) => p.value > 0)

// Los dos asientos: el impuesto al cerrar y el reparto del resultado
export function ricEntries(f) {
  const clean = (lines) => lines.map(([account, debit, credit]) => ({ account, debit: Number(debit), credit: Number(credit) })).filter((l) => l.debit || l.credit)
  return [
    { key: 'tax', lines: clean([['6300', f.tax, 0], ['4752', 0, f.tax]]) },
    { key: 'distribution', lines: clean([['129', f.net, 0], ['112', 0, f.legal_reserve], ['121', 0, f.offset_losses ?? 0], ['526', 0, f.dividend], ['1149', 0, f.amount], ['113', 0, Math.max(0, f.voluntary)]]) },
  ].filter((e) => e.lines.length > 1)
}

// El formulario de una inversión. D (valores) no pasa de la mitad de la dotación
export const investmentForm = (i) => ({ id: i?.id ?? null, description: i?.description ?? '', kind: i?.kind ?? 'A', amount: i ? String(Number(i.amount)).replace('.', ',') : '', date: i?.planned_date ?? '', asset: i?.asset_id ?? '', replaces: i?.replaces_id ?? '', done: Boolean(i?.in_service_date), in_service: i?.in_service_date ?? '' })
export const investmentOk = (f) => Boolean(f.description.trim()) && amountOf(f.amount) > 0 && (f.asset ? true : f.done ? !['A', 'C'].includes(f.kind) && Boolean(f.in_service) : Boolean(f.date))
export const investmentPayload = (allocation, f) => ({ allocation_id: allocation, id: f.id, description: f.description.trim(), kind: f.kind, amount: amountOf(f.amount), planned_date: f.date || null, asset_id: f.asset || null, replaces_id: f.replaces || null, in_service_date: !f.asset && f.done ? f.in_service : null })
export const securitiesLeft = (amount, investments, id = null) => round2(round2(Number(amount) * 0.5) - investments.filter((i) => i.kind === 'D' && i.id !== id && !i.replaces_id).reduce((a, i) => a + Number(i.amount), 0))

// El día en que abre el seguimiento: hoy, o el último día del año de la dotación si aún no ha llegado
export const followDate = (year, today) => (today > `${year}-12-31` ? today : `${year}-12-31`)
export const SHORT_DATES = (year) => [`${year + 2}-12-31`, `${year + 3}-12-31`, `${year + 5}-12-31`]

// La reserva de reposición: un % de los ingresos de cada mes. Es un cálculo de gestión, sin asientos
export function ffeReserve(months, pct) {
  const sum = (k) => round2(months.reduce((a, m) => a + Number(m[k] ?? 0), 0))
  const reserve = round2(months.reduce((a, m) => a + monthReserve(m.revenue, pct), 0)), spent = sum('spent')
  return { reserve, spent, balance: round2(reserve - spent), depreciation: sum('depreciation') }
}
export const monthReserve = (revenue, pct) => round2(Math.max(0, Number(revenue)) * pct / 100)
export const monthEnd = (month) => addDay(`${addDay(`${month.slice(0, 7)}-01`, 31).slice(0, 7)}-01`, -1)
