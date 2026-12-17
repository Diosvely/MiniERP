// v0.84.0 · COSTES X · DECISIONES A CORTO PLAZO (ADR 0095). Las reglas viven en SQL (erp.decide_*, 0123); aquí, las
// mismas reglas como funciones puras (para explicarlas y probarlas) y lo que necesita la pantalla.
// Signo de cada línea: positivo = a favor de la decisión; negativo = en contra. «No cuenta» lleva su importe y no suma.

// Redondeo a céntimos como numeric en SQL: primero se quita el ruido de coma flotante (41,955 / 0,2 = 209,77499…)
const r2 = (x) => Math.round(Number((Number(x) * 100).toPrecision(12))) / 100
const n = (x) => Number(x) || 0

// Las cinco decisiones, en el orden de la pantalla, con el caso de cada una
export const DECISIONS = [
  { kind: 'special_order', rpc: 'decide_special_order', business: 'print' },
  { kind: 'min_price', rpc: 'decide_min_price', business: 'print' },
  { kind: 'scarce_resource', rpc: 'decide_scarce_resource', business: 'food' },
  { kind: 'drop_line', rpc: 'decide_drop_line', business: 'food' },
  { kind: 'make_or_buy', rpc: 'decide_make_or_buy', business: 'food' },
]

const totals = (lines) => {
  const sum = (col) => r2(lines.filter((l) => l.column === col).reduce((a, l) => a + l.amount, 0))
  const differential = sum('differential'), opportunity = sum('opportunity')
  return { differential, opportunity, excluded: sum('excluded'), result: r2(differential + opportunity) }
}

// Los costes de un pedido de la imprenta (pedido especial y precio mínimo)
export function orderCosts(p) {
  const labour = r2(n(p.labour_hours) * n(p.labour_rate))
  const variable = r2(n(p.machine_hours) * n(p.variable_overhead_rate))
  const fixed = r2(n(p.machine_hours) * n(p.fixed_overhead_rate))
  const short = Math.max(n(p.machine_hours) - n(p.free_machine_hours), 0)
  const opportunity = r2(short * n(p.displaced_margin_per_hour))
  const avoid = !!p.labour_avoidable
  const lines = [
    { column: 'differential', key: 'material', amount: -n(p.material) },
    { column: 'differential', key: 'variable_overhead', amount: -variable },
    avoid ? { column: 'differential', key: 'labour', amount: -labour } : { column: 'excluded', key: 'labour', amount: labour, reason: 'fixed_salary' },
    { column: 'excluded', key: 'fixed_overhead', amount: fixed, reason: 'fixed_not_avoided' },
    { column: 'opportunity', key: 'displaced', amount: -opportunity, reason: short === 0 ? 'free_capacity' : 'displaced_margin' },
  ]
  if (n(p.sunk) > 0) lines.push({ column: 'excluded', key: 'sunk', amount: n(p.sunk), reason: 'sunk' })
  const differentialCost = r2(n(p.material) + variable + (avoid ? labour : 0))
  return { lines, differentialCost, opportunity, short, relevantCost: r2(differentialCost + opportunity), fullCost: r2(n(p.material) + labour + variable + fixed) }
}

// §3.1 · Pedido especial: ganancia = precio − coste relevante; «lo que parecía» = precio − coste completo
export function specialOrder(p) {
  const c = orderCosts(p)
  const lines = [{ column: 'differential', key: 'revenue', amount: n(p.price) }, ...c.lines]
  const t = totals(lines)
  return { lines, totals: t, result: t.result, relevantCost: c.relevantCost, fullCostGain: r2(n(p.price) - c.fullCost),
    recommendation: t.result > 0 ? 'accept' : t.result === 0 ? 'indifferent' : 'reject' }
}

// §3.2 · Precio mínimo = coste diferencial + coste de oportunidad (solo a corto plazo)
export function minPrice(p) {
  const c = orderCosts(p)
  return { lines: c.lines, totals: totals(c.lines), minPrice: c.relevantCost, opportunity: c.opportunity, recommendation: c.short > 0 ? 'min_busy' : 'min_free' }
}

// Un plan de producción con un recurso escaso: ordena y asigna cajas enteras hasta agotar las horas, sin pasar la demanda
export function scarcePlan(products, hours, by) {
  const key = by === 'hour' ? (x) => (x.hoursPerBox > 0 ? x.margin / x.hoursPerBox : Infinity) : (x) => x.margin
  const sorted = [...products].sort((a, b) => key(b) - key(a) || a.code.localeCompare(b.code))
  let left = hours, used = 0, margin = 0
  const boxes = {}
  for (const x of sorted) {
    const b = Math.max(0, x.hoursPerBox > 0 ? Math.min(x.demand, Math.floor(left / x.hoursPerBox)) : x.demand)
    left -= b * x.hoursPerBox; used += b * x.hoursPerBox; margin += b * x.margin
    boxes[x.code] = b
  }
  return { order: sorted.map((x) => x.code), boxes, hours: r2(used), margin: r2(margin) }
}

// §3.3 · Recurso escaso: por margen por hora frente a por margen por caja
export function scarceResource(p) {
  const products = (p.products ?? []).map((x) => {
    const hoursPerBox = n(x.kg) * n(p.hours_per_kg)
    return { code: x.code, margin: n(x.margin), demand: Math.floor(n(x.demand)), hoursPerBox,
      marginPerHour: hoursPerBox > 0 ? r2(n(x.margin) / hoursPerBox) : null }
  })
  const byHour = scarcePlan(products, n(p.hours), 'hour')
  const byBox = scarcePlan(products, n(p.hours), 'box')
  const lines = []
  for (const x of products) {
    const d = byHour.boxes[x.code] - byBox.boxes[x.code]
    if (d > 0) lines.push({ column: 'differential', key: 'more_boxes', product: x.code, boxes: d, amount: r2(d * x.margin) })
    if (d < 0) lines.push({ column: 'opportunity', key: 'fewer_boxes', product: x.code, boxes: -d, amount: r2(d * x.margin), reason: 'margin_given_up' })
  }
  const difference = r2(byHour.margin - byBox.margin)
  return { products, byHour, byBox, difference, lines, totals: totals(lines), recommendation: difference > 0 ? 'by_hour' : 'same' }
}

// §3.4 · Cerrar una línea: − margen que aporta + fijos que se evitan + uso de la capacidad liberada
export function dropLine(p) {
  const lines = [
    { column: 'differential', key: 'lost_margin', amount: -r2(n(p.boxes) * n(p.margin)) },
    { column: 'differential', key: 'avoided_fixed', amount: n(p.avoidable_fixed) },
    { column: 'opportunity', key: 'freed_capacity', amount: n(p.freed_capacity_margin) },
  ]
  const t = totals(lines)
  return { lines, totals: t, result: t.result, recommendation: t.result > 0 ? 'drop' : t.result === 0 ? 'indifferent' : 'keep' }
}

// §3.5 · Hacer o comprar: − compra + variable que se evita + fijos que se evitan + uso de la capacidad liberada
export function makeOrBuy(p) {
  const lines = [
    { column: 'differential', key: 'purchase', amount: -r2(n(p.boxes) * n(p.buy_price)) },
    { column: 'differential', key: 'avoided_variable', amount: r2(n(p.boxes) * n(p.variable_cost)) },
    { column: 'differential', key: 'avoided_fixed', amount: n(p.avoidable_fixed) },
    { column: 'opportunity', key: 'freed_capacity', amount: n(p.freed_capacity_margin) },
  ]
  const t = totals(lines)
  return { lines, totals: t, result: t.result, recommendation: t.result > 0 ? 'buy' : t.result === 0 ? 'indifferent' : 'make' }
}

// La barra de ganar o perder: ancho en % de la escala (el mayor de los importes que se enseñan)
export function barWidth(value, scale) {
  const s = Math.abs(n(scale))
  return s > 0 ? Math.min(100, Math.round((Math.abs(n(value)) / s) * 1000) / 10) : 0
}

// Los parámetros que han cambiado respecto al caso (para el aviso «has cambiado datos» y el botón «volver al caso»)
// (sin mirar el orden de las claves: la base de datos las devuelve en otro orden)
const stable = (v) => (Array.isArray(v) ? `[${v.map(stable).join(',')}]`
  : v && typeof v === 'object' ? `{${Object.keys(v).sort().map((k) => `${k}:${stable(v[k])}`).join(',')}}` : JSON.stringify(Number.isFinite(Number(v)) && typeof v !== 'boolean' ? Number(v) : v))
export function changedParams(params, caseParams) {
  if (!params || !caseParams) return []
  return Object.keys(caseParams).filter((k) => !['case', 'product'].includes(k) && stable(params[k]) !== stable(caseParams[k]))
}
