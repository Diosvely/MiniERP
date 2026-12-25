// v1.8.0 · CUPOS, CUENTA DEL CLIENTE Y TARJETA VIRTUAL (ADR 0119): las mismas cuentas que hace SQL (0144: erp.allotment_days,
// erp.aging, erp.collection_days y erp.prepaid_compare), como funciones puras para los formularios y para Vitest.
import { round2 } from './fx'
import { stayNights } from './hotel'
import { addDay, toNumber } from './daily'
import { AGING_BUCKETS } from './payments'

// Una noche del cupo, vista un día: lo vendido, lo que ya ha vuelto al hotel y lo que se le sigue guardando al cliente
export function allotmentNight(rooms, sold, night, releaseDays, date) {
  const free = Math.max(0, rooms - sold), released = date >= addDay(night, -releaseDays)
  return { sold: Math.min(sold, rooms), released: released ? free : 0, held: released ? 0 : free }
}
export function allotmentTotals(nights) {
  const sum = (k) => nights.reduce((a, n) => a + Number(n[k]), 0)
  const total = { allotted: sum('rooms'), sold: sum('sold'), released: sum('released'), held: sum('held') }
  return { ...total, use: allotmentUse(total.sold, total.allotted) }
}
export const allotmentUse = (sold, allotted) => (allotted > 0 ? round2(100 * sold / allotted) : null)

// Antigüedad: a qué tramo va cada factura según los días que lleva vencida
export function bucketOf(dueDate, date) {
  const late = dueDate < date ? stayNights(dueDate, date) : 0
  return late === 0 ? 'not_due' : late <= 30 ? 'd1_30' : late <= 60 ? 'd31_60' : late <= 90 ? 'd61_90' : 'd90_plus'
}
export function agingOf(open, date) {
  const out = Object.fromEntries(AGING_BUCKETS.map((k) => [k, 0]))
  for (const i of open) { const k = bucketOf(i.due_date, date); out[k] = round2(out[k] + Number(i.pending)) }
  return out
}
// Periodo medio de cobro: lo pendiente entre lo facturado en los tres últimos meses, por sus días
export const collectionDays = (pending, invoiced, days) => (Number(invoiced) ? Math.round(10 * pending * days / invoiced) / 10 : null)

// La misma estancia cobrada en el hotel o por adelantado, con la tarjeta virtual de la agencia
export function prepaidCompare(nights, price, commissionPct, taxPct, feePct) {
  const sale = round2(nights * price), netPrice = round2(price * (1 - commissionPct / 100)), net = round2(nights * netPrice)
  const commission = round2(sale * commissionPct / 100), saleTax = round2(sale * taxPct / 100), netTax = round2(net * taxPct / 100)
  const fee = round2((net + netTax) * feePct / 100)
  return {
    netPrice,
    hotel: { revenue: sale, commission, fee: 0, result: round2(sale - commission), tax: saleTax, invoice: round2(sale + saleTax), bank: round2(sale + saleTax - commission) },
    virtual_card: { revenue: net, commission: 0, fee, result: round2(net - fee), tax: netTax, invoice: round2(net + netTax), bank: round2(net + netTax - fee) },
  }
}

// El formulario del contrato
export const contractForm = (c) => ({ id: c?.id ?? null, code: c?.code ?? '', partner: c?.partner_id ?? '', from: c?.start_date ?? '', to: c?.end_date ?? '', rooms: String(c?.rooms ?? ''), release: String(c?.release_days ?? 14), note: c?.note ?? '',
  lines: c ? c.lines.map((l) => ({ bundle: l.bundle, price: String(Number(l.price)) })) : [{ bundle: '', price: '' }] })
export function contractOk(f) {
  const lines = f.lines.filter((l) => l.bundle || l.price)
  return Boolean(f.partner && f.from && f.to && f.to >= f.from) && whole(f.rooms) && toNumber(f.rooms) > 0 && whole(f.release) && toNumber(f.release) <= 365
    && lines.length > 0 && lines.every((l) => l.bundle && toNumber(l.price) > 0) && new Set(lines.map((l) => l.bundle)).size === lines.length
}
const whole = (v) => /^\d+$/.test(String(v).trim())
export const contractNights = (f) => (f.from && f.to && f.to >= f.from && whole(f.rooms) ? (stayNights(f.from, f.to) + 1) * Number(f.rooms) : 0)
export const contractPayload = (company, f) => ({ company_id: company, id: f.id, code: f.code.trim() || null, partner_id: f.partner, start_date: f.from, end_date: f.to, rooms: Number(f.rooms), release_days: Number(f.release), note: f.note.trim() || null,
  lines: f.lines.filter((l) => l.bundle).map((l) => ({ bundle: l.bundle, price: toNumber(l.price) })) })

// Reclamar: solo prepara el texto. Una línea por factura vencida, de la más antigua a la más nueva
export const overdueItems = (open) => open.filter((i) => Number(i.days_overdue) > 0 && Number(i.pending) > 0).sort((a, b) => (a.due_date < b.due_date ? -1 : a.due_date > b.due_date ? 1 : 0))
// La página abre con el cliente que más debe fuera de plazo; si no hay ninguno, con el que más debe
export const firstDebtor = (rows) => [...rows].sort((a, b) => (Number(b.total) - Number(b.not_due)) - (Number(a.total) - Number(a.not_due)) || Number(b.total) - Number(a.total))[0]?.partner_id ?? null
