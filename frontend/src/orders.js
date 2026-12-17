// v0.82.0 · COSTES VIII · COSTES POR PEDIDOS (ADR 0093). Las reglas viven en SQL (erp.order_sheet, erp.order_month, 0121);
// aquí, las mismas reglas como funciones puras (para explicarlas y probarlas) y lo que necesitan las pantallas.

const r2 = (x) => Math.round((Number(x) + Number.EPSILON) * 100) / 100

// La tasa predeterminada: indirectos presupuestados del año / horas de máquina a capacidad normal, en parte fija y
// parte variable (normas 2.ª.1 y 4.ª.5 de la Resolución del ICAC de 14-04-2015)
export function overheadRate(budgetFixed, budgetVariable, normalHours) {
  const h = Number(normalHours)
  if (!(h > 0)) return null
  const fixed = Math.round((Number(budgetFixed) / h) * 1e6) / 1e6
  const variable = Math.round((Number(budgetVariable) / h) * 1e6) / 1e6
  return { fixed, variable, rate: Math.round(((Number(budgetFixed) + Number(budgetVariable)) / h) * 1e6) / 1e6 }
}

// La hoja de costes de un pedido: material (vales − devoluciones) + horas × coste de la hora + horas de máquina × tasa.
// Sin costes comerciales ni de administración (norma 4.ª): el margen es analítico.
export function orderSheet({ issues = 0, returns = 0, labourHours = 0, hourCost = 0, machineHours = 0, rate = 0, adjustment = 0, price = null }) {
  const material = r2(issues - returns)
  const labour = r2(labourHours * hourCost)
  const applied = r2(machineHours * rate)
  const cost = r2(material + labour + applied + Number(adjustment || 0))
  const margin = price == null ? null : r2(price - cost)
  const marginPct = price > 0 ? Math.round(((price - cost) * 1000) / price) / 10 : null
  return { material, labour, applied, cost, margin, marginPct }
}

// Subactividad = indirectos fijos reales × (1 − actividad real / normal), solo si la real es menor (norma 4.ª.2.b)
export function idleCost(fixed, actual, normal) {
  return normal > 0 && actual < normal ? r2(fixed * (1 - actual / normal)) : 0
}

// La regla del 5 % (criterio del ERP): el resto aplicado de menos o de más es poco importante si no pasa del 5 % de
// lo aplicado; entonces va al coste de ventas. Si pasa, se reparte entre los pedidos del mes.
export const remainderSmall = (remainder, applied) => applied <= 0 || Math.abs(remainder) <= r2(applied * 0.05)

// El cierre de los indirectos del mes (§2.3): subactividad, resto y qué se hace con él
export function overheadClose({ fixed, variable, applied, actualHours, normalHours }) {
  const real = r2(fixed + variable)
  const idle = idleCost(fixed, actualHours, normalHours)
  const remainder = r2(real - idle - applied)
  const small = remainderSmall(remainder, applied)
  return { real, idle, remainder, difference: r2(real - applied), pct: applied > 0 ? Math.round((Math.abs(remainder) * 1000) / applied) / 10 : null,
           rule: remainder === 0 ? 'none' : small ? 'cost_of_sales' : 'allocate' }
}

// Reparto en proporción con redondeo acumulado: la suma de las partes es exactamente el total
export function allocate(total, weights) {
  const W = weights.reduce((a, b) => a + Number(b), 0)
  let cum = 0, prev = 0
  return weights.map((w) => {
    cum += Number(w)
    const now = W > 0 ? r2((total * cum) / W) : 0
    const share = r2(now - prev)
    prev = now
    return share
  })
}

// La cascada del cierre: indirectos reales → subactividad → resto → aplicados
export function overheadBars(o) {
  const real = Number(o?.real) || 0, idle = Number(o?.idle) || 0, rem = Number(o?.remainder) || 0
  const afterIdle = r2(real - idle)
  return [
    { key: 'real', from: 0, to: real, kind: 'total' },
    { key: 'idle', from: real, to: afterIdle, kind: 'down' },
    { key: 'remainder', from: afterIdle, to: r2(afterIdle - rem), kind: rem >= 0 ? 'down' : 'up' },
    { key: 'applied', from: 0, to: r2(afterIdle - rem), kind: 'total' },
  ]
}

// El estado de un pedido en la lista: en curso, terminado (en almacén) o entregado (vendido)
export const STATUSES = ['open', 'finished', 'delivered']
export const statusClass = (s) => ({ open: 'en-curso', finished: 'terminado', delivered: 'entregado' }[s] ?? '')

// Totales de la lista de pedidos: coste, precio y margen de los terminados o entregados
export function listTotals(orders) {
  const out = { cost: 0, price: 0, margin: 0 }
  for (const o of orders ?? []) {
    out.cost = r2(out.cost + Number(o.cost || 0))
    if (o.status !== 'open' && o.price != null) { out.price = r2(out.price + Number(o.price)); out.margin = r2(out.margin + Number(o.margin || 0)) }
  }
  return out
}

// Un porcentaje siempre con un decimal, como en la hoja de costes del diseño: 25,8 %, 25,0 %, 1,9 %.
export function percent(value, language) {
  return new Intl.NumberFormat(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 1, maximumFractionDigits: 1 })
    .format(Number(value) || 0)
}
