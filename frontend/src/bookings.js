// v1.7.0 · RESERVAS FUTURAS Y CIERRE DEL DÍA (ADR 0118): las mismas cuentas que hace SQL (0143: erp.on_the_books, erp.stay_cancel_preview
// y erp.daily_close), como funciones puras para los formularios y para Vitest.
import { round2 } from './fx'
import { nightsIn, stayNights } from './hotel'
import { addDay, toNumber } from './daily'

export const ICON = { red: '▲', amber: '◆', green: '●', none: '○' }
export const SEGMENTS = ['tour_operator', 'direct', 'online_agency', 'other']
export const lastDay = (month) => { const [y, m] = month.split('-').map(Number); return new Date(Date.UTC(y, m, 0)).toISOString().slice(0, 10) }
// La fecha con la que abre la pantalla: el 15 del mes anterior
export const defaultCut = (month) => { const [y, m] = month.split('-').map(Number); return new Date(Date.UTC(y, m - 2, 15)).toISOString().slice(0, 10) }

// ¿Estaba en el libro al empezar ese día? Reservada antes y todavía sin anular
export const isFirm = (s, cut) => s.booked_on < cut && (!s.cancelled_on || s.cancelled_on >= cut)
export const isPace = (s, cut) => isFirm(s, cut) && s.booked_on >= addDay(cut, -7)

// Lo que está en firme ÷ la parte que a estas alturas suele estar ya reservada
export const forecastNights = (firm, pct) => Math.round(Number(firm) * 100 / (Number(pct) || 100))

// El informe de un mes: por segmento, lo que hay en firme, lo que entró en 7 días y la previsión
export function onTheBooks(stays, cut, month, curves) {
  const from = `${month.slice(0, 7)}-01`, to = lastDay(month)
  if (cut > from) return null   // después de las primeras llegadas ya no es una previsión
  const segments = SEGMENTS.map((segment) => {
    const mine = stays.filter((s) => s.segment === segment).map((s) => ({ s, n: s.rooms * nightsIn(s.check_in, s.check_out, from, to) }))
    const sum = (test) => mine.filter((x) => test(x.s)).reduce((a, x) => a + x.n, 0)
    const firm = sum((s) => isFirm(s, cut))
    return { segment, final: sum((s) => !s.cancelled_on), firm, pace: sum((s) => isPace(s, cut)), forecast: forecastNights(firm, curves[segment]) }
  }).filter((x) => x.final + x.firm > 0)
  const total = ['final', 'firm', 'pace', 'forecast'].reduce((a, k) => ({ ...a, [k]: segments.reduce((n, x) => n + x[k], 0) }), {})
  return { segments, total }
}

// Qué pasa con el depósito si se anula ese día: con tiempo se devuelve con su impuesto; tarde, se retiene y solo se devuelve el impuesto
export function cancelOutcome(stay, date, refundDays, taxPct) {
  const daysLeft = stayNights(date, stay.check_in), deposit = Number(stay.deposit) || 0, tax = round2(deposit * taxPct / 100)
  const kind = deposit === 0 ? 'free' : daysLeft > refundDays ? 'refunded' : 'retained'
  return { kind, daysLeft, tax, retained: kind === 'retained' ? deposit : 0, refund: kind === 'refunded' ? round2(deposit + tax) : kind === 'retained' ? tax : 0 }
}
export const cancelRate = (cancelled, occupied) => (cancelled + occupied > 0 ? round2(100 * cancelled / (cancelled + occupied)) : null)

// La caja: lo que falta (−) o sobra (+) al contar, y su cuenta
export function tillCheck(total, card, counted, intermediary = 0) {
  const difference = round2(counted + card + intermediary - total)
  return { cash: round2(total - card - intermediary), difference, light: difference === 0 ? 'green' : 'red', account: difference < 0 ? '678' : difference > 0 ? '778' : null }
}
// El banco: la tarjeta de ayer, menos la comisión, es lo que entra hoy
export function bankCheck(card, fee, received) {
  const expected = round2(card - fee)
  return { expected, difference: received == null ? null : round2(received - expected), light: received == null ? 'none' : round2(received - expected) === 0 ? 'green' : 'red' }
}
// Manda el peor de los tres cuadres
export const worstLight = (lights) => ['red', 'amber', 'green', 'none'].find((k) => lights.includes(k)) ?? 'none'

// Las barras de la gráfica: un día por barra, apiladas por segmento
export function arrivalBars(arrivals, month) {
  const from = `${month.slice(0, 7)}-01`, days = Number(lastDay(month).slice(8))
  const top = Math.max(1, ...arrivals.map((a) => Number(a.nights)))
  return Array.from({ length: days }, (_, i) => {
    const day = addDay(from, i), a = arrivals.find((x) => x.day === day)
    let y = 0
    const parts = SEGMENTS.filter((s) => a?.segments[s]).map((segment) => { const h = 100 * Number(a.segments[segment]) / top, part = { segment, y: 100 - y - h, h }; y += h; return part })
    return { day, nights: Number(a?.nights ?? 0), parts }
  })
}

const text = (v) => (v == null ? '' : String(v))
// El formulario del cierre: lo que se deja vacío no se cambia
export const closeForm = (c) => ({ counted: '', card: '', feePct: '', bank: text(c.bank.source === 'typed' ? c.bank.received : ''), note: text(c.note) })
export const closeOk = (f) => ['counted', 'card', 'feePct', 'bank'].every((k) => f[k] === '' || toNumber(f[k]) >= 0) && ['counted', 'card', 'feePct', 'bank', 'note'].some((k) => f[k].trim() !== '')
export const closePayload = (company, date, f) => ({ company_id: company, date, note: f.note.trim() || null,
  ...Object.fromEntries([['cash_counted', 'counted'], ['card', 'card'], ['card_fee_pct', 'feePct'], ['bank_received', 'bank']].map(([k, v]) => [k, f[v] === '' ? null : toNumber(f[v])])) })
// El día que propone el formulario de anular: hoy, sin salirse de la vida de la reserva
export const cancelDate = (s, today) => (today > s.check_in ? s.check_in : s.booked_on && today < s.booked_on ? s.booked_on : today)
