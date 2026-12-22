// v0.96.0 · EMPRESAS DE SERVICIOS (ADR 0107): coste por hora, realización, trabajo en curso y capacidad ociosa. Las reglas viven
// en SQL (0135: erp.hour_cost, erp.realization, erp.hours_bill_split, erp.wip_month_end, erp.service_profitability); aquí están las
// mismas cuentas como funciones puras, para los formularios (que enseñan el resultado antes de guardar) y para Vitest.

import { round2 } from './fx'

const num = (v) => Number(String(v ?? '').replace(',', '.')) || 0

// Coste por hora: lo que cuesta la persona ÷ sus horas + la estructura ÷ las horas de todo el equipo (null sin horas)
export const hourCost = (cost, hours, overhead, teamHours) =>
  (num(hours) > 0 ? num(cost) / num(hours) + (num(teamHours) > 0 ? num(overhead) / num(teamHours) : 0) : null)

// Realización, en %: lo que se ingresa ÷ lo que valen las horas a tarifa estándar
export const realization = (income, standard) => (num(standard) > 0 ? round2(num(income) / num(standard) * 100) : null)

// Trabajo hecho y sin facturar: horas × tarifa de cada puesto. rows: [{ hours, rate }]
export const wipValue = (rows) => round2(rows.reduce((s, r) => s + round2(num(r.hours) * num(r.rate)), 0))

// La factura por horas: sale lo que había en la 4309 y la diferencia va a la 705 (negativa: descuento)
export function hoursBill(amount, posted, standard) {
  const base = round2(num(amount))
  return { base, wip: round2(num(posted)), income: round2(base - num(posted)), gap: round2(base - num(standard)), realization: realization(base, standard) }
}

// Utilización: horas facturables ÷ horas disponibles
export const utilization = (billable, available) => (num(available) > 0 ? round2(num(billable) / num(available) * 100) : null)

// Capacidad ociosa: el coste del mes que no se ha llevado ningún trabajo
export const idleCost = (operatingCost, usedCost) => round2(num(operatingCost) - num(usedCost))
