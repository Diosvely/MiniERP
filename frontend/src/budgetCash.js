// v0.85.0 · COSTES XI (ADR 0096): el presupuesto maestro. Las cifras las calcula SQL (erp.budget_flexible,
// erp.budget_cash, erp.budget_working_capital, migración 0124); aquí solo lo que necesitan las pantallas: el calendario
// de cobros y pagos (las mismas reglas que erp.budget_cash_date, para enseñar «lo de julio se cobra el…»), las reglas
// que se editan y la escala del gráfico de barras.

// Las reglas de compras que dicen qué materiales de la ficha van con ellas (v0.86.0 · AF-116: la verdura, aparte)
export const MATERIAL_RULES = ['purchases_fresh', 'purchases_food', 'purchases_packaging']

// Las filas del presupuesto de tesorería, en el orden del diseño (§3.3)
export const CASH_ROWS = ['suppliers', 'utilities', 'services', 'payroll_net', 'social_security', 'igic', 'irpf']

const pad = (n) => String(n).padStart(2, '0')
const iso = (d) => `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}`
const lastDay = (y, m) => new Date(Date.UTC(y, m, 0)).getUTCDate()   // m de 1 a 12

// La fecha de cobro o pago de lo devengado en un mes (año, mes de 1 a 12), como erp.budget_cash_date:
//   days → día 15 del mes + N días · month_end → último día del mes · next_month → último día del mes siguiente ·
//   quarter → día pay_day (20 por defecto) del mes siguiente al trimestre.
export function cashDate(year, month, rule) {
  const r = rule ?? {}
  if (r.pay_rule === 'days') return iso(new Date(Date.UTC(year, month - 1, 15 + (Number(r.days) || 0))))
  if (r.pay_rule === 'month_end') return iso(new Date(Date.UTC(year, month, 0)))
  if (r.pay_rule === 'next_month') return iso(new Date(Date.UTC(year, month + 1, 0)))
  if (r.pay_rule === 'quarter') {
    const q = new Date(Date.UTC(year, Math.floor((month - 1) / 3) * 3 + 3, 1))   // primer día del mes siguiente al trimestre
    const y = q.getUTCFullYear(), m = q.getUTCMonth() + 1
    return iso(new Date(Date.UTC(y, m - 1, Math.min(Number(r.pay_day) || 20, lastDay(y, m)))))
  }
  return null
}

// El trimestre de un mes (1 a 4)
export const quarterOf = (month) => Math.floor((Number(month) - 1) / 3) + 1

// Una regla mal escrita: días de 0 a 365, día de pago de 1 a 31, tipo de 0 a 100
export function invalidRule(r) {
  const bad = (v, lo, hi) => v === '' || v == null || !Number.isFinite(Number(v)) || Number(v) < lo || Number(v) > hi
  if (r.pay_rule === 'days' && (bad(r.days, 0, 365) || !Number.isInteger(Number(r.days)))) return true
  if (r.pay_rule === 'quarter' && (bad(r.pay_day, 1, 31) || !Number.isInteger(Number(r.pay_day)))) return true
  return bad(r.rate, 0, 100)
}

// Lo que se manda a erp.save_budget_cash_rules: solo lo que cada regla usa
export function rulesPayload(rules) {
  return rules.map((r) => ({
    concept: r.concept,
    ...(r.pay_rule === 'days' ? { days: Number(r.days) } : {}),
    ...(r.pay_rule === 'quarter' ? { pay_day: Number(r.pay_day) } : {}),
    rate: Number(r.rate),
    ...(MATERIAL_RULES.includes(r.concept) ? { materials: r.materials ?? [] } : {}),
  }))
}

// Las reglas en las que el concepto toma el % de IGIC (el resto lo toma sobre el bruto de la nómina o no lo usa)
export const usesRate = (concept) => !['payroll_net', 'igic'].includes(concept)
export const rateKind = (concept) => (['ss_employer', 'ss_worker', 'irpf'].includes(concept) ? 'gross' : 'igic')

// La escala del gráfico de cobros y pagos: de 0 (o del saldo más bajo, si es negativo) a un máximo «redondo»
export function cashScale(months) {
  const vals = months.flatMap((m) => [Number(m.collections) || 0, Number(m.payments) || 0, Number(m.final) || 0])
  const max = Math.max(0, ...vals), min = Math.min(0, ...vals)
  const nice = (v) => {
    if (v <= 0) return 0
    const p = 10 ** Math.floor(Math.log10(v))
    return [1, 2, 2.5, 5, 10].map((k) => k * p).find((x) => x >= v)
  }
  const hi = nice(max) || 1
  const lo = min < 0 ? -nice(-min) : 0
  const step = (hi - lo) / 4
  return { lo, hi, ticks: [0, 1, 2, 3, 4].map((i) => lo + step * i) }
}
