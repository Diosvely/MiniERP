// v0.62.0 · TESORERÍA I (ADR 0069): funciones puras de la pantalla de Tesorería (se prueban sin pantalla)

// Qué tipo de ficha admite una subcuenta: 570/571 caja · 572-575 cuenta corriente · 5201 póliza de crédito
export function kindsFor(accountNo) {
  const a = String(accountNo ?? '')
  if (/^57[01]/.test(a)) return ['cash']
  if (/^57[2-5]/.test(a)) return ['bank']
  if (/^5201/.test(a)) return ['credit_line']
  return []
}

// El estado de una cuenta a una fecha: { level: 'ok' | 'warn' | 'error', key } para el aviso de la lista
//   caja en negativo: error (no debería pasar: la 570 bloquea los saldos al revés; solo un diario importado la trae así)
//   cuenta corriente por debajo de su límite de descubierto: aviso (puede ser real)
//   póliza: dispuesta (saldo acreedor) dentro o por encima de su límite
export function accountState(kind, balance, limit) {
  const b = Number(balance ?? 0), l = Number(limit ?? 0)
  if (kind === 'cash') return b < -0.005 ? { level: 'error', key: 'cashNegative' } : { level: 'ok', key: null }
  if (kind === 'bank') {
    if (b >= -0.005) return { level: 'ok', key: null }
    return b < -l - 0.005 ? { level: 'warn', key: 'overLimit' } : { level: 'warn', key: 'overdraft' }
  }
  if (kind === 'credit_line') return -b > l + 0.005 ? { level: 'warn', key: 'overLimit' } : { level: 'ok', key: null }
  return { level: 'ok', key: null }
}

// Lo disponible: en caja y bancos, saldo + límite de descubierto; en la póliza, límite − dispuesto
export function available(kind, balance, limit) {
  const b = Number(balance ?? 0), l = Number(limit ?? 0)
  return kind === 'credit_line' ? l + b : b + (kind === 'bank' ? l : 0)
}

// El aviso de erp.cash_check antes de registrar un pago o un traspaso. v0.62.1 (G1): la caja en negativo solo se
// bloquea en modo estricto; en guiado se registra y sale en «Saldos al revés»
export function cashWarning(check) {
  if (!check?.warning) return null
  const key = check.warning === 'cash_negative' && check.blocked === false ? 'cash_negative_guided' : check.warning
  return { key, blocked: Boolean(check.blocked), after: Number(check.after), limit: Number(check.limit) }
}

// Un IBAN a la vista: en bloques de 4
export const ibanBlocks = (iban) => (iban ? String(iban).replace(/\s+/g, '').replace(/(.{4})/g, '$1 ').trim() : '')

// v0.62.1 · PREVISIÓN A 13 SEMANAS (ADR 0070): las filas de erp.cash_forecast, en una tabla de semanas
export const FORECAST_IN = ['collections', 'manual_in']
export const FORECAST_OUT = ['payments', 'loans', 'tax', 'withholdings', 'social_security', 'payroll', 'corporate_tax', 'manual_out']

//   rows: [{ week_no, week_start, line, flow_date, amount, estimated, doc_id, doc, partner }]
// → { weeks: [{ n, start }], lines: { línea: { values: [13], estimated: [13], items: [[filas]] } }, opening, credit,
//     overdue, inflow[], outflow[], closing[], available[], firstShort: { n, start, closing, available } | null }
// Las partidas manuales se separan en entradas (manual_in) y salidas (manual_out). Lo vencido sin cobrar no se suma (H1).
export function buildForecast(rows, start, nWeeks = 13) {
  const monday = mondayOf(start)
  const weeks = Array.from({ length: nWeeks }, (_, i) => ({ n: i + 1, start: addDays(monday, 7 * i) }))
  const lines = {}
  let opening = 0, credit = 0, overdue = 0
  const overdueItems = []
  for (const r of rows ?? []) {
    const amount = Number(r.amount)
    if (r.line === 'opening') { opening += amount; continue }
    if (r.line === 'credit') { credit += amount; continue }
    if (r.line === 'overdue_collections') { overdue += amount; overdueItems.push(r); continue }
    const n = Number(r.week_no)
    if (!(n >= 1 && n <= nWeeks)) continue
    const key = r.line === 'manual' ? (amount >= 0 ? 'manual_in' : 'manual_out') : r.line
    const l = (lines[key] ??= { values: Array(nWeeks).fill(0), estimated: Array(nWeeks).fill(false), items: weeks.map(() => []) })
    l.values[n - 1] = round2(l.values[n - 1] + amount)
    if (r.estimated) l.estimated[n - 1] = true
    l.items[n - 1].push(r)
  }
  const sum = (keys, i) => round2(keys.reduce((t, k) => t + (lines[k]?.values[i] ?? 0), 0))
  const inflow = weeks.map((_, i) => sum(FORECAST_IN, i))
  const outflow = weeks.map((_, i) => sum(FORECAST_OUT, i))
  const closing = []
  let run = opening
  for (let i = 0; i < nWeeks; i++) { run = round2(run + inflow[i] + outflow[i]); closing.push(run) }
  const available = closing.map((c) => round2(c + credit))
  // La primera semana que no llega: primero lo disponible (con el crédito); si no, el saldo bajo cero que cubre el crédito
  const short = available.findIndex((a) => a < -0.005)
  const below = closing.findIndex((c) => c < -0.005)
  const firstShort = short >= 0 ? { n: short + 1, start: weeks[short].start, closing: closing[short], available: available[short], covered: false }
    : below >= 0 ? { n: below + 1, start: weeks[below].start, closing: closing[below], available: available[below], covered: true }
    : null
  return { weeks, lines, opening: round2(opening), credit: round2(credit), overdue: round2(overdue), overdueItems,
           inflow, outflow, closing, available, firstShort }
}

const round2 = (v) => Math.round(v * 100) / 100
function mondayOf(iso) {
  const d = new Date(`${String(iso).slice(0, 10)}T00:00:00Z`)
  const dow = (d.getUTCDay() + 6) % 7
  d.setUTCDate(d.getUTCDate() - dow)
  return d.toISOString().slice(0, 10)
}
export function addDays(iso, days) {
  const d = new Date(`${String(iso).slice(0, 10)}T00:00:00Z`)
  d.setUTCDate(d.getUTCDate() + days)
  return d.toISOString().slice(0, 10)
}
