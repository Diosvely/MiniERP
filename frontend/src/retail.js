// v0.92.0 · COMERCIO (ADR 0103): el cálculo de la caja diaria, del método del margen y de los indicadores del sector.
// Las reglas viven en SQL (0131: erp.post_daily_sales, erp.goods_margin, erp.sector_kpis); aquí están las mismas
// cuentas como funciones puras, para el formulario de la caja (que enseña el total antes de guardar) y para Vitest.

import { round2 } from './fx'

const cents = (v) => round2(Number(v))
const num = (v) => Number(String(v ?? '').replace(',', '.')) || 0

// El total del día: bases por familia → impuesto por tipo (sobre la suma de bases de ese tipo, al céntimo) → total.
//   lines: [{ base, tax_code }] · rates: { IGIC3: 3, … }
export function dailyTotal(lines, rates) {
  const byTax = {}
  for (const l of lines ?? []) {
    const b = num(l.base)
    if (!l.tax_code) continue
    byTax[l.tax_code] = cents((byTax[l.tax_code] ?? 0) + b)
  }
  const taxes = Object.entries(byTax).map(([code, base]) => ({ code, base, tax: cents(base * num(rates?.[code]) / 100) }))
  const base = cents(taxes.reduce((s, x) => s + x.base, 0))
  const tax = cents(taxes.reduce((s, x) => s + x.tax, 0))
  return { base, tax, total: cents(base + tax), taxes }
}

// Comisión del terminal de pago: tarjeta × % (al céntimo)
export const cardFee = (card, pct) => cents(num(card) * num(pct) / 100)

// Efectivo y tarjeta de un total, con el % en efectivo (la tarjeta se lleva el céntimo)
export function cashSplit(total, cashPct) {
  const cash = cents(num(total) * num(cashPct) / 100)
  return { cash, card: cents(num(total) - cash) }
}

// Descuadre de caja: contado − teórico. Negativo: falta dinero (678). Positivo: sobra (778).
export const cashDifference = (counted, cash) => cents(num(counted) - num(cash))

// Coste teórico de lo vendido con el margen objetivo
export const theoreticalCost = (sales, marginPct) => cents(num(sales) * (1 - num(marginPct) / 100))

// Merma desconocida por el método del margen: lo que tenía que quedar y no está
export const unknownShrink = (initial, purchases, theoretical, known, final) =>
  cents(num(initial) + num(purchases) - num(theoretical) - num(known) - num(final))

// Días de stock: existencias medias / coste real × días del periodo
export function stockDays(initial, final, realCost, days) {
  const c = num(realCost)
  return c > 0 ? cents(((num(initial) + num(final)) / 2) / c * num(days)) : null
}

// Periodo medio de pago: el plazo de cada familia, ponderado por sus compras. families: [{ purchases, payment_days }]
export function paymentPeriod(families) {
  const p = (families ?? []).reduce((s, f) => s + num(f.purchases), 0)
  return p > 0 ? cents((families ?? []).reduce((s, f) => s + num(f.purchases) * num(f.payment_days), 0) / p) : null
}

// Ciclo del dinero: días de stock + días de cobro − días de pago (negativo: los proveedores financian el negocio)
export const cashCycle = (stock, collection, payment) => cents(num(stock) + num(collection) - num(payment))

// Margen en % (dos decimales) o null sin ventas
export const marginPct = (margin, sales) => (num(sales) > 0 ? cents(num(margin) / num(sales) * 100) : null)

// Por qué una familia gana menos de lo previsto: la diferencia con el objetivo, partida en merma conocida, desconocida
// y rappel (este último a favor). Devuelve los puntos de margen que se pierden por cada causa.
export function marginGap(f) {
  const s = num(f?.sales)
  if (!(s > 0) || f?.real_cost == null) return null
  const pts = (v) => cents(num(v) / s * 100)
  return {
    target: num(f.target_margin), real: marginPct(num(f.sales) - num(f.real_cost), s),
    known: pts(f.known_shrink), unknown: pts(f.unknown_shrink), rebates: pts(f.rebates),
  }
}
