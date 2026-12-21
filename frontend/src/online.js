// v0.94.0 · TIENDA ONLINE (ADR 0105): la comisión de la pasarela, la liquidación de un intermediario, las devoluciones
// que se esperan y lo que deja cada pedido. Las reglas viven en SQL (0133: erp.gateway_fee, erp.return_adjustment,
// erp.return_goods_cost, erp.contribution_per_order, erp.post_settlement); aquí están las mismas cuentas como funciones
// puras, para los formularios (que enseñan el resultado antes de guardar) y para Vitest.

import { round2 } from './fx'

const num = (v) => Number(String(v ?? '').replace(',', '.')) || 0
const cents = (v) => round2(Number(v))

// Comisión de la pasarela: % sobre lo cobrado (al céntimo) + un importe fijo por operación
export const gatewayFee = (card, pct, fixed = 0, operations = 0) =>
  cents(cents(num(card) * num(pct) / 100) + cents(num(fixed) * num(operations)))

// Liquidación de un intermediario: lo cobrado − su comisión − los reembolsos que ya hizo = lo que llega al banco
export const settlementNet = (gross, commission, refunds) => cents(num(gross) - num(commission) - num(refunds))

// Devoluciones que se esperan de lo vendido en el mes (sin envío)
export const expectedReturns = (sales, ratePct) => cents(num(sales) * num(ratePct) / 100)

// Ajuste de fin de mes para que la cuenta quede en su objetivo: objetivo − (apertura − lo usado en el mes)
export const returnAdjustment = (target, opening, used) => cents(num(target) - (num(opening) - num(used)))

// La mercancía que se espera recuperar y volver a vender, al coste
export const returnGoodsCost = (returns, costPct, resalePct) => cents(num(returns) * num(costPct) / 100 * num(resalePct) / 100)

// Lo que deja cada pedido (null si no hay pedidos)
export const contributionPerOrder = (contribution, orders) => (num(orders) > 0 ? cents(num(contribution) / num(orders)) : null)

// Adónde va lo que paga el cliente en un pedido medio. parts: [{ key, amount }] del canal en el mes; revenue: lo cobrado
// sin impuesto antes de devoluciones. Lo que sobra es lo que deja el pedido.
export function orderSplit(revenue, parts, orders) {
  if (!(num(orders) > 0)) return null
  const per = (parts ?? []).map((p) => ({ key: p.key, amount: cents(num(p.amount) / num(orders)) }))
  const left = contributionPerOrder(num(revenue) - (parts ?? []).reduce((s, p) => s + num(p.amount), 0), orders)
  return { price: cents(num(revenue) / num(orders)), parts: [...per, { key: 'left', amount: left }] }
}
