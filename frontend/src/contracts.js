// v0.95.0 · CONTRATOS LARGOS (ADR 0106): el ingreso por grado de avance, el saldo con el cliente, la pérdida prevista y la
// retención de garantía. Las reglas viven en SQL (0134: erp.contract_income, erp.contract_provision, erp.contract_month_end);
// aquí están las mismas cuentas como funciones puras, para los formularios (que enseñan el resultado antes de guardar) y para Vitest.

import { round2 } from './fx'

const num = (v) => Number(String(v ?? '').replace(',', '.')) || 0
const cents = (v) => round2(Number(v))

// Avance, en %: coste incurrido ÷ coste previsto (null sin coste previsto)
export const contractProgress = (cost, estimated) => (num(estimated) > 0 ? cents(Math.min(num(cost) / num(estimated), 1) * 100) : null)

// Ingreso acumulado: el precio por el avance (sin redondear el avance)
export const contractIncome = (price, cost, estimated) => (num(estimated) > 0 ? cents(Math.min(num(price) * num(cost) / num(estimated), num(price))) : null)

// Contrato con pérdidas: la pérdida total prevista menos la que ya está en los resultados (coste − ingreso)
export const contractProvision = (price, estimated, cost, income) =>
  (num(estimated) > num(price) ? Math.max(cents(num(estimated) - num(price) - (num(cost) - num(income))), 0) : 0)

// Saldo con el cliente: lo hecho − lo certificado (> 0, pendiente de certificar; < 0, certificado de más)
export const contractBalance = (income, certified) => cents(num(income) - num(certified))

// Una certificación: impuesto sobre la base entera, retención sobre la base y lo que se cobra ahora
export function certification(amount, ratePct, retentionPct) {
  const base = cents(num(amount)); const tax = cents(base * num(ratePct) / 100); const retention = cents(base * num(retentionPct) / 100)
  return { base, tax, total: cents(base + tax), retention, toCollect: cents(base + tax - retention) }
}

// Lo que cambia al revisar el coste previsto: margen nuevo y, si es pérdida, lo que se provisionaría con el coste de hoy
export function revision(price, cost, estimated) {
  const income = contractIncome(price, cost, estimated)
  return { margin: cents(num(price) - num(estimated)), income, provision: contractProvision(price, estimated, cost, income) }
}
