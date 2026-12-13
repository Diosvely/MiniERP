// v0.76.0 · COSTES V (ADR 0087): el presupuesto anual y el presupuesto frente a real. Las cifras las calcula SQL
// (erp.budget_pyg, erp.budget_vs_actual, migración 0115); aquí solo lo que necesitan las pantallas: la rejilla de 12
// meses que se edita, «copiar a todos los meses» y los pasos de la cascada.

export const MONTHS = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]

const cents = (v) => Math.round((Number(v) || 0) * 100)

// La clave de una fila de fijos (ámbito y cuenta)
export const fixedKey = (scope, account) => `${scope}|${account}`

// La rejilla que se edita, a partir de lo que devuelve erp.budget_get:
//   sales: { R: { 1: { boxes, price }, … } } · fixed: { 'factory|64': { 1: importe, … } } · fixedRows: [{ key, scope, account, label, label_en }]
export function budgetGrid(data) {
  const products = (data?.products ?? []).map((p) => p.product)
  const sales = Object.fromEntries(products.map((p) => [p, Object.fromEntries(MONTHS.map((m) => [m, { boxes: '0', price: '0' }]))]))
  for (const s of data?.sales ?? []) {
    sales[s.product] ??= Object.fromEntries(MONTHS.map((m) => [m, { boxes: '0', price: '0' }]))
    sales[s.product][s.month] = { boxes: String(Number(s.boxes)), price: String(Number(s.price)) }
  }
  const fixed = {}
  const fixedRows = []
  for (const f of data?.fixed ?? []) {
    const k = fixedKey(f.scope, f.account)
    if (!fixed[k]) {
      fixed[k] = Object.fromEntries(MONTHS.map((m) => [m, '0']))
      fixedRows.push({ key: k, scope: f.scope, account: f.account, label: f.label, label_en: f.label_en })
    }
    fixed[k][f.month] = String(Number(f.amount))
  }
  fixedRows.sort((a, b) => (a.scope === b.scope ? a.account.localeCompare(b.account, 'es', { numeric: true }) : a.scope === 'factory' ? -1 : 1))
  return { sales, fixed, fixedRows }
}

// «Copiar a todos los meses»: lo del mes elegido (cajas, precios y fijos) pasa a los otros 11. Devuelve una rejilla
// nueva (no cambia la de entrada).
export function copyMonthToAll(grid, from) {
  const sales = Object.fromEntries(Object.entries(grid.sales).map(([p, months]) =>
    [p, Object.fromEntries(MONTHS.map((m) => [m, { ...months[from] }]))]))
  const fixed = Object.fromEntries(Object.entries(grid.fixed).map(([k, months]) =>
    [k, Object.fromEntries(MONTHS.map((m) => [m, months[from]]))]))
  return { ...grid, sales, fixed }
}

// Cambiar una celda (devuelve una rejilla nueva)
export function setSale(grid, product, month, field, value) {
  return { ...grid, sales: { ...grid.sales, [product]: { ...grid.sales[product], [month]: { ...grid.sales[product][month], [field]: value } } } }
}
export function setFixed(grid, key, month, value) {
  return { ...grid, fixed: { ...grid.fixed, [key]: { ...grid.fixed[key], [month]: value } } }
}

// Lo que se manda a erp.save_budget
export function budgetPayload(grid) {
  const sales = Object.entries(grid.sales).flatMap(([product, months]) =>
    MONTHS.map((month) => ({ month, product, boxes: Number(months[month]?.boxes) || 0, price: Number(months[month]?.price) || 0 })))
  const fixed = grid.fixedRows.flatMap((r) =>
    MONTHS.map((month) => ({ month, scope: r.scope, account: r.account, amount: Number(grid.fixed[r.key]?.[month]) || 0 })))
  return { sales, fixed }
}

// Una celda que no es un número válido (vacía cuenta como 0; negativa, no)
export const invalidCell = (v) => v !== '' && v != null && (Number.isNaN(Number(v)) || Number(v) < 0)

// El reparto con redondeo: cada parte a céntimos y la ÚLTIMA absorbe lo que falte para que la suma sea exactamente el
// total (como la mezcla en erp.budget_vs_actual). Devuelve { values, rounding } (rounding: lo que absorbió la última).
export function absorbCents(total, parts) {
  const r = parts.map((v) => cents(v))
  const diff = cents(total) - r.reduce((a, b) => a + b, 0)
  if (r.length) r[r.length - 1] += diff
  return { values: r.map((v) => v / 100), rounding: r.length ? diff / 100 : 0 }
}

// La mezcla de un mes (la misma regla que la SQL, para explicarla y probarla): por producto, (cajas reales − cajas
// reales × peso presupuestado) × margen presupuestado por caja; el volumen, con el margen medio presupuestado.
//   products: [{ product, budgetBoxes, budgetMarginBox, actualBoxes }] · actualMargin: margen real a precios presupuestados
export function volumeMix(products, actualMargin) {
  const tb = products.reduce((a, p) => a + Number(p.budgetBoxes), 0)
  const tr = products.reduce((a, p) => a + Number(p.actualBoxes), 0)
  const mb = products.reduce((a, p) => a + cents(Number(p.budgetBoxes) * Number(p.budgetMarginBox)) / 100, 0)
  if (tb <= 0) return { volume: Math.round((actualMargin - mb) * 100) / 100, mix: 0, products: products.map((p) => ({ product: p.product, mix: 0 })), rounding: 0 }
  const volume = cents((tr - tb) * (mb / tb)) / 100
  const raw = products.map((p) => (Number(p.actualBoxes) - (tr * Number(p.budgetBoxes)) / tb) * Number(p.budgetMarginBox))
  const target = (cents(actualMargin) - cents(mb) - cents(volume)) / 100
  const { values, rounding } = absorbCents(target, raw)
  return { volume, mix: target, products: products.map((p, i) => ({ product: p.product, mix: values[i] })), rounding }
}

// Los pasos de la cascada: presupuesto → precio → volumen → mezcla → costes → fijos → real. Cada paso intermedio flota
// entre el acumulado anterior y el nuevo; el último cierra en el real, en céntimos (la suma siempre cuadra).
export const BRIDGE_KEYS = ['price', 'volume', 'mix', 'costs', 'fixed']
export function bridgeSteps(budgetResult, partition, actualResult) {
  let run = cents(budgetResult)
  const steps = [{ key: 'budget', kind: 'total', value: run / 100, from: 0, to: run / 100 }]
  for (const k of BRIDGE_KEYS) {
    const v = cents(partition?.[k])
    steps.push({ key: k, kind: v > 0 ? 'up' : v < 0 ? 'down' : 'zero', value: v / 100, from: run / 100, to: (run + v) / 100 })
    run += v
  }
  const end = actualResult == null ? run : cents(actualResult)
  steps.push({ key: 'actual', kind: 'total', value: end / 100, from: 0, to: end / 100 })
  return { steps, check: (end - run) / 100 }
}

// Favorable (+) si aumenta el resultado; desfavorable (−) si lo reduce
export const effectSign = (v) => (Number(v) > 0 ? 'favourable' : Number(v) < 0 ? 'unfavourable' : 'none')
