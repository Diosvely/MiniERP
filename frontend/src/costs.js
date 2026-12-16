// v0.72.0 · COSTES I (ADR 0083) y v0.73.0 · COSTES II (ADR 0084): costes por procesos secuenciales con traspaso. Las reglas de cálculo viven en SQL
// (erp.cost_month_calc, 0111); aquí solo lo que necesitan las pantallas para ordenarlo y dibujarlo.

// Las unidades que salen de un centro (kg, frascos, cajas) y las de los materiales
export const UNITS = ['kg', 'jar', 'box', 'unit']

// El nombre de un centro o de un producto en el idioma de la pantalla (la base de datos los trae en los dos)
export const nameOf = (x, language) => (language === 'en' ? x?.name_en || x?.name : x?.name) ?? ''

// Nombre del mes («enero de 2026» · «January 2026»)
export function monthLabel(year, month, language) {
  const d = new Date(Date.UTC(year, month - 1, 1))
  return d.toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'long', year: 'numeric', timeZone: 'UTC' })
}

// Los pasos de un producto, en el orden del flujo (centro a centro)
export function productSteps(calc, product) {
  return (calc?.steps ?? []).filter((s) => s.product === product).sort((a, b) => a.step - b.step)
}

// Las barras del escandallo: una por centro, que crece desde lo recibido con lo añadido en ese centro (materiales y
// conversión; en el centro Terminado, los generales de fábrica). v0.73.0: si en el centro se queda producción en curso
// o hay merma anormal, sale menos de lo que entra: top = lo que pasa al siguiente (el acumulado) y kept = lo que se
// queda (en curso) o se va a la PyG (merma anormal), entre top y gross.
export function buildupBars(steps) {
  return (steps ?? []).map((s) => {
    const received = (Number(s.received) || 0) + (Number(s.open_wip) || 0)
    const materials = Number(s.materials) || 0
    const conversion = Number(s.conversion) || 0
    const gross = received + materials + conversion
    const top = s.accumulated != null ? Number(s.accumulated) : gross
    return { center: s.center, kind: s.kind, unit: s.unit, qtyOut: Number(s.qty_out) || 0, received, materials, conversion,
             added: materials + conversion, gross, top, kept: Math.round((gross - top) * 100) / 100,
             wip: Number(s.wip_value) || 0, abnormal: Number(s.abnormal_cost) || 0 }
  })
}

// v0.73.0 · Unidades equivalentes (método de la media): el material entra al 100 % y la conversión según el avance.
// «100 kg a medio hacer cuentan como 50 kg de trabajo». (La regla vive en SQL, erp.cost_step; esto es para explicarla.)
export function equivalentUnits(finished, wipQty, wipPct) {
  const f = Number(finished) || 0, q = Number(wipQty) || 0, p = Number(wipPct) || 0
  return { material: f + q, conversion: Math.round((f + (q * p) / 100) * 1000) / 1000 }
}

// v0.73.0 · La merma de un centro: hasta el % normal la paga el producto; lo que pasa de ahí es anormal (a la PyG)
export function scrapSplit(qtyIn, scrap, normalPct) {
  const total = Number(scrap) || 0
  if (normalPct == null) return { normal: total, abnormal: 0 }
  const limit = Math.round(((Number(qtyIn) || 0) * Number(normalPct)) / 100 * 1000) / 1000
  return { normal: Math.min(total, limit), abnormal: Math.max(0, Math.round((total - limit) * 1000) / 1000) }
}

// v0.73.0 · «Dónde ha ido el coste del mes»: la barra al 100 % del coste de fábrica (incurrido + producción en curso
// inicial) entre productos terminados, producción en curso final y merma anormal; la administración, aparte.
// v0.74.0: y la subactividad (los costes fijos de la fábrica parada), otro tramo que va a la PyG.
export function destinationParts(calc) {
  const d = calc?.destination
  if (!d) return null
  const parts = [
    { key: 'finished', value: Number(d.finished) || 0 },
    { key: 'wip', value: Number(d.wip) || 0 },
    { key: 'abnormal', value: Number(d.abnormal) || 0 },
  ]
  // v0.74.0 · la subactividad (la fábrica parada, norma 4.ª.2.b): un tramo más que va a la PyG, si la hay
  if (Number(d.subactivity) > 0) parts.push({ key: 'subactivity', value: Number(d.subactivity) })
  const total = parts.reduce((s, p) => s + p.value, 0)
  let from = 0
  const out = parts.map((p) => {
    const share = total > 0 ? p.value / total : 0
    const part = { ...p, share, from }
    from += share
    return part
  })
  return { parts: out, total, incurred: Number(d.incurred) || 0, opening: Number(d.wip_opening) || 0,
           outside: Number(d.outside) || 0, ok: Number(d.difference) === 0 }
}

// v0.73.0 · El mes que se abre al entrar: el primero en borrador (para cerrarlos en orden); si no hay, el último
export function defaultMonth(months) {
  const list = months ?? []
  const drafts = list.filter((m) => m.status === 'draft').sort((a, b) => (a.year - b.year) || (a.month - b.month))
  return drafts[0] ?? list[0] ?? null
}

// Un máximo «redondo» para el eje: 1, 2, 2,5 o 5 por una potencia de 10, igual o mayor que v
export function niceCeil(v) {
  const x = Number(v)
  if (!(x > 0)) return 1
  const p = 10 ** Math.floor(Math.log10(x))
  for (const m of [1, 2, 2.5, 5, 10]) if (m * p >= x - 1e-9) return m * p
  return 10 * p
}

// Escala del gráfico: el máximo redondo y las marcas del eje (4 tramos)
export function chartScale(maxValue, parts = 4) {
  const max = niceCeil(maxValue)
  const ticks = Array.from({ length: parts + 1 }, (_, i) => Math.round(((max * i) / parts) * 100) / 100)
  return { max, ticks, y: (v, height) => height - (Number(v) / max) * height }
}

// El mayor acumulado de todos los productos (para la escala común)
export const maxAccumulated = (calc) => Math.max(0, ...(calc?.steps ?? []).map((s) => Number(s.accumulated) || 0))

// El cuadre con la financiera: las filas con diferencia y si todo cuadra
export function balanceState(calc) {
  const rows = calc?.balance ?? []
  const off = rows.filter((r) => Number(r.difference) !== 0)
  return { rows, off, ok: rows.length > 0 && off.length === 0 }
}

// Lo que el parte del mes trae de cada centro: sus materiales, su conversión y su total (para la tabla del parte)
export function inputsByCenter(inputs, centers) {
  return (centers ?? []).filter((c) => c.kind !== 'scrap').map((c) => {
    const rows = (inputs ?? []).filter((i) => i.center_id === c.id).sort((a, b) => a.sort - b.sort)
    const sum = (f) => rows.filter(f).reduce((s, i) => s + Number(i.amount), 0)
    return { center: c, rows, materials: sum((i) => i.concept === 'material'), conversion: sum((i) => i.concept !== 'material'),
             total: sum(() => true) }
  })
}

// Coste por frasco a partir del de la caja
export const perJar = (perBox, jarsPerBox) => (jarsPerBox > 0 ? Number(perBox) / jarsPerBox : null)

// Un coste unitario: al menos 2 decimales y como mucho los que hagan falta (32,175 € · 2,68125 €)
export function unitMoney(value, language, maxDigits = 3) {
  return new Intl.NumberFormat(language === 'en' ? 'en-GB' : 'es-ES', {
    minimumFractionDigits: 2, maximumFractionDigits: maxDigits, useGrouping: 'always',
  }).format(Number(value) || 0)
}

// Una cantidad (kg, frascos, cajas): sin decimales si no los tiene
export function quantity(value, language) {
  return new Intl.NumberFormat(language === 'en' ? 'en-GB' : 'es-ES', { maximumFractionDigits: 3, useGrouping: 'always' })
    .format(Number(value) || 0)
}

// v0.74.0 · COSTES III (ADR 0085): la ficha de costo, las desviaciones y la subactividad. Las desviaciones las calcula
// erp.cost_month_calc (0113); aquí solo se ordenan y se agrupan para las tablas y el gráfico.
export const VARIANCE_TYPES = ['price', 'quantity', 'conversion']

// Las barras del gráfico de desviaciones: una por tipo y concepto («precio del aceite», «cantidad de vinagre»…), con
// todos los productos y centros sumados. Positiva = desfavorable (el real supera al estándar); negativa = favorable.
// Sin las que dan 0. Ordenadas de la más desfavorable a la más favorable. La merma anormal (rendimiento) va aparte.
export function varianceBars(calc) {
  const sums = new Map()
  for (const l of calc?.variances?.lines ?? []) {
    if (!VARIANCE_TYPES.includes(l.type)) continue
    const key = l.type === 'conversion' ? `conversion|${l.center}` : `${l.type}|${l.concept}`
    const cur = sums.get(key) ?? { key, type: l.type, concept: l.type === 'conversion' ? null : l.concept,
                                   center: l.type === 'conversion' ? l.center : null, amount: 0, products: {} }
    const a = Number(l.amount) || 0
    cur.amount = Math.round((cur.amount + a) * 100) / 100
    cur.products[l.product] = Math.round(((cur.products[l.product] ?? 0) + a) * 100) / 100
    sums.set(key, cur)
  }
  return [...sums.values()].filter((b) => b.amount !== 0).sort((a, b) => b.amount - a.amount)
}

// Una fila de la tabla de desviaciones (por centro o por producto): precio + cantidad + conversión = total;
// el rendimiento (merma anormal) aparte, porque ya va a la PyG
export function varianceTable(calc, by) {
  const rows = (by === 'center' ? calc?.variances?.by_center : calc?.variances?.by_product) ?? []
  const n = (v) => Number(v) || 0
  const out = rows.map((r) => ({ key: by === 'center' ? r.center : r.product, price: n(r.price), quantity: n(r.quantity),
                                 conversion: n(r.conversion), yield: n(r.yield), total: n(r.total) }))
  const total = out.reduce((s, r) => ({ price: s.price + r.price, quantity: s.quantity + r.quantity, conversion: s.conversion + r.conversion,
                                        yield: s.yield + r.yield, total: s.total + r.total }),
                           { price: 0, quantity: 0, conversion: 0, yield: 0, total: 0 })
  for (const k of Object.keys(total)) total[k] = Math.round(total[k] * 100) / 100
  return { rows: out, total }
}

// ¿Desfavorable o favorable? (para el color y para decirlo con palabras)
export const varianceSign = (amount) => (Number(amount) > 0 ? 'unfavourable' : Number(amount) < 0 ? 'favourable' : 'none')

// La ficha de costo de un producto como la tabla del diseño: una fila por centro y concepto
//   (materiales del centro juntos, conversión aparte), con la norma, el precio y el importe por caja
export function standardRows(sheet, product) {
  const lines = (sheet?.lines ?? []).filter((l) => l.product === product)
  return lines.map((l) => ({ center: l.center, kind: l.kind, concept: l.concept, unit: l.unit, norm: Number(l.norm),
                             price: l.price == null ? null : Number(l.price), amount: Number(l.amount) }))
}

// v0.75.0 · COSTES IV (ADR 0086): margen de contribución y punto muerto. Las cifras del mes las calcula erp.cost_margin
// (0114); aquí, el SIMULADOR («¿y si…?»): funciones puras que recalculan el margen, el punto muerto y el resultado si se
// cambia el precio o las cajas vendidas de un producto, el precio de un material en el estándar o los costes fijos.
// No se guarda nada: es la semilla del pronóstico.
const r2 = (v) => Math.round((Number(v) + Number.EPSILON) * 100) / 100
const r4 = (v) => Math.round((Number(v) + Number.EPSILON) * 10000) / 10000

// Hacia arriba, sin que un 333,0000000001 de la coma flotante se convierta en 334
export const ceilBoxes = (v) => Math.ceil(Math.round(Number(v) * 1e6) / 1e6)

// El punto muerto con la mezcla de ventas: fijos / margen medio por caja (en cajas, hacia arriba), en euros (fijos /
// ratio de margen) y por producto; el margen de seguridad = (vendidas − punto muerto) / vendidas.
//   sold: { R: 420, … } (la mezcla)
export function breakEven({ fixed, margin, boxes, sales, sold = {} }) {
  const f = Number(fixed) || 0, mg = Number(margin) || 0, b = Number(boxes) || 0, s = Number(sales) || 0
  if (!(mg > 0) || !(b > 0)) return null
  const exact = (f * b) / mg
  return {
    exact, boxes: ceilBoxes(exact), euros: r2((f * s) / mg), average: mg / b, ratio: s > 0 ? mg / s : null,
    products: Object.fromEntries(Object.entries(sold).filter(([, q]) => Number(q) > 0).map(([p, q]) => [p, r2((exact * Number(q)) / b)])),
    safety: (b - exact) / b, safetyBoxes: b - exact,
  }
}

// La base del simulador a partir de lo que devuelve erp.cost_margin
export function marginBase(data) {
  const n = (v) => Number(v) || 0
  return {
    products: (data?.products ?? []).map((p) => ({
      product: p.product, name: p.name, name_en: p.name_en, price: n(p.price), variableCost: n(p.variable_cost), sold: n(p.sold),
      lines: (p.lines ?? []).map((l) => ({ center: l.center, kind: l.kind, concept: l.concept, norm: n(l.norm), price: n(l.price) })),
    })),
    fixed: n(data?.totals?.fixed),
    sellingVariable: n(data?.totals?.selling_variable),
    variances: n(data?.management?.variances),
  }
}

// Los materiales de la ficha que se pueden cambiar en el simulador (sin repetir) con su precio estándar
export function simMaterials(base) {
  const out = new Map()
  for (const p of base?.products ?? []) for (const l of p.lines) if (l.kind === 'material' && !out.has(l.concept)) out.set(l.concept, l.price)
  return [...out].map(([concept, price]) => ({ concept, price }))
}

// El simulador: change = { prices: { P: 75 }, sold: { R: 400 }, materials: { Aceite: 5.5 }, fixed: 14000 }
//   coste variable = el estándar + Σ norma × (precio nuevo − estándar) de los materiales cambiados
//   margen por caja = precio − coste variable; margen total = ventas − coste variable de lo vendido − variables de venta
//   resultado = margen − desviaciones del mes − fijos (sin cambios, da el resultado de gestión del mes)
export function simulateMargin(base, change = {}) {
  const prices = change.prices ?? {}, soldIn = change.sold ?? {}, mats = change.materials ?? {}
  const products = (base?.products ?? []).map((p) => {
    const delta = p.lines.reduce((s, l) => (l.kind === 'material' && mats[l.concept] != null && mats[l.concept] !== ''
      ? s + l.norm * (Number(mats[l.concept]) - l.price) : s), 0)
    const price = prices[p.product] != null && prices[p.product] !== '' ? Number(prices[p.product]) : p.price
    const sold = soldIn[p.product] != null && soldIn[p.product] !== '' ? Number(soldIn[p.product]) : p.sold
    const variableCost = r4(p.variableCost + delta)
    const margin = r4(price - variableCost)
    const sales = r2(price * sold), variableSold = r2(variableCost * sold)
    return { product: p.product, price, sold, variableCost, delta: r4(delta), margin,
             ratio: price > 0 ? margin / price : null, sales, variableSold, marginTotal: r2(sales - variableSold) }
  })
  const sum = (k) => r2(products.reduce((s, p) => s + p[k], 0))
  const sales = sum('sales'), boxes = products.reduce((s, p) => s + p.sold, 0)
  const margin = r2(sum('marginTotal') - (base?.sellingVariable ?? 0))
  const fixed = change.fixed != null && change.fixed !== '' ? Number(change.fixed) : (base?.fixed ?? 0)
  const be = breakEven({ fixed, margin, boxes, sales, sold: Object.fromEntries(products.map((p) => [p.product, p.sold])) })
  return { products, sales, boxes, margin, fixed, variances: base?.variances ?? 0,
           average: boxes > 0 ? r4(margin / boxes) : null, ratio: sales > 0 ? margin / sales : null,
           breakEven: be, result: r2(margin - (base?.variances ?? 0) - fixed) }
}

// ¿Ha cambiado algo en el simulador?
export const simChanged = (change) => ['prices', 'sold', 'materials'].some((k) => Object.values(change?.[k] ?? {}).some((v) => v !== '' && v != null))
  || (change?.fixed != null && change.fixed !== '')

// El gráfico del punto muerto: ingresos y costes totales según las cajas vendidas (con la mezcla del mes)
//   ingresos = precio medio × cajas · costes = fijos + coste variable medio × cajas; se cruzan en el punto muerto
export function breakEvenChart({ sales, boxes, margin, fixed }) {
  const b = Number(boxes) || 0
  if (!(b > 0)) return null
  const price = Number(sales) / b, variable = (Number(sales) - Number(margin)) / b, f = Number(fixed) || 0
  const be = price > variable ? f / (price - variable) : null
  // Ejes con marcas redondas: el paso es un número «redondo» (1, 2, 2,5 o 5 por una potencia de 10) y el máximo, el
  // primer múltiplo del paso que cabe con un poco de aire (así 840 cajas no estiran el eje hasta 2.000)
  const axis = (raw) => {
    const step = niceCeil(raw / 4)
    const max = step * Math.ceil(raw / step - 1e-9)
    return { max, ticks: Array.from({ length: Math.round(max / step) + 1 }, (_, i) => step * i) }
  }
  const x = axis(Math.max(b, be ?? 0) * 1.15)
  const y = axis(Math.max(price * x.max, f + variable * x.max))
  return { xMax: x.max, yMax: y.max, price, variable, fixed: f, breakEven: be, sold: b,
           revenue: (q) => price * q, cost: (q) => f + variable * q, xTicks: x.ticks, yTicks: y.ticks }
}

// La clasificación fijo / variable: por ámbito (fábrica, administración y venta), en el orden de las cuentas
export function behaviourGroups(rows) {
  const by = { factory: [], admin: [] }
  for (const r of rows ?? []) (by[r.scope] ?? (by[r.scope] = [])).push(r)
  for (const k of Object.keys(by)) by[k].sort((a, b) => a.prefix.localeCompare(b.prefix))
  return by
}

// v0.80.0 · COSTES VI (ADR 0091): la desviación de mano de obra, partida en TARIFA (¿la hora costó más o menos?) y
// EFICIENCIA (¿se usaron más o menos horas?). Las cifras del mes las calcula erp.labour_variance (0119); aquí, las mismas
// fórmulas para la ayuda y las pruebas, y lo que dibuja la pestaña «Mano de obra».
//   tarifa       = mano de obra real − €/h estándar × horas reales
//   eficiencia   = (horas reales − horas estándar del trabajo) × €/h estándar
//   subactividad = mano de obra real × (1 − actividad / capacidad normal), solo si la actividad es menor
//   efecto       = tarifa + eficiencia − subactividad de la MO (lo que de verdad cambia el coste del producto)
export function labourSplit({ labour, hours, stdHoursPerUnit, stdRate, activity, capacity }) {
  const mo = Number(labour) || 0, h = Number(hours) || 0, sr = Number(stdRate) || 0, act = Number(activity) || 0
  const cap = Number(capacity) || 0
  const stdHours = Math.round(Number(stdHoursPerUnit) * act * 1000) / 1000
  const rate = r2(mo - sr * h)
  const efficiency = r2((h - stdHours) * sr)
  const idle = cap > 0 && act < cap ? 1 - act / cap : 0
  const subactivity = r2(mo * idle)
  return { stdHours, actualRate: h > 0 ? mo / h : null, stdLabour: r2(stdHours * sr), rate, efficiency, subactivity,
           effect: r2(rate + efficiency - subactivity) }
}

// Las barras de cada centro con análisis: tarifa y eficiencia (positiva = desfavorable, sube el coste), en una escala
// común para que se comparen los centros
export function labourBars(lv) {
  const rows = (lv?.centers ?? []).filter((c) => c.analysed)
    .map((c) => ({ center: c.center, rate: Number(c.rate_variance) || 0, efficiency: Number(c.efficiency_variance) || 0,
                   effect: Number(c.effect) || 0, hours: Number(c.actual_hours) || 0, stdHours: Number(c.std_hours) || 0,
                   actualRate: c.actual_rate == null ? null : Number(c.actual_rate), stdRate: Number(c.std_rate) || 0 }))
  const max = Math.max(1, ...rows.flatMap((r) => [Math.abs(r.rate), Math.abs(r.efficiency)]))
  return { rows, max }
}

// Qué le ha pasado a la mano de obra de un centro, para decirlo con palabras: la hora (cara, barata o igual) y las horas
// (de más, de menos o justas). Devuelve las claves de los textos.
export function labourStory(r) {
  const hourKey = r.rate > 0 ? 'dearer' : r.rate < 0 ? 'cheaper' : 'same'
  const diff = Math.round((r.hours - r.stdHours) * 1000) / 1000
  const hoursKey = diff > 0 ? 'more' : diff < 0 ? 'fewer' : 'exact'
  return { hourKey, hoursKey, diff: Math.abs(diff) }
}
