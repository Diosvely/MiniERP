// v0.87.0 · PRONÓSTICO II (ADR 0098): ¿acertó la previsión? y escenarios. Las cifras las calcula SQL
// (erp.forecast_accuracy_calc y erp.forecast_scenarios, migración 0126); aquí solo las reglas que la pantalla explica y
// dibuja, como funciones puras: el error, su reparto por tipo, el estimado de un escenario y las escalas de los gráficos.

const cents = (v) => Math.round(Number(v ?? 0) * 100)

// El error de una partida (AF-117): previsión − real (positivo = optimista), su valor absoluto y el % sobre el
// resultado real (con dos decimales; sin resultado real, null)
export function errorOf(forecast, real, realResult) {
  const e = (cents(forecast) - cents(real)) / 100
  const base = Math.abs(Number(realResult ?? 0))
  return { error: e, abs: Math.abs(e), pct: base > 0 ? Math.round((e / base) * 10000) / 100 : null }
}

// Optimista, pesimista o exacta, según el signo del error en el resultado
export const directionOf = (error) => (cents(error) > 0 ? 'optimistic' : cents(error) < 0 ? 'pessimistic' : 'exact')

// «Algo» optimista: el error es pequeño (menos del 5 % del resultado real)
export const isSlight = (pct) => pct != null && Math.abs(Number(pct)) < 5

// El reparto del error por tipo (§3.2): qué parte del error total pone cada tipo (en %, una cifra decimal) y el tipo
// que más pesa. Los errores de los tipos suman el error del resultado.
export function errorShares(kinds) {
  const list = kinds ?? []
  const total = list.reduce((a, k) => a + cents(k.error), 0)
  const shares = list.map((k) => ({ kind: k.kind, error: cents(k.error) / 100, share: total !== 0 ? Math.round((cents(k.error) * 1000) / total) / 10 : 0 }))
  const main = list.length && total !== 0
    ? [...shares].sort((a, b) => Math.abs(b.error) - Math.abs(a.error) || (b.kind === 'estimated') - (a.kind === 'estimated'))[0].kind
    : null
  return { shares, total: total / 100, main, ok: total === cents(list.reduce((a, k) => a + Number(k.error ?? 0), 0)) }
}

// Las barras del error por tipo: cada una desde el 0, hacia la derecha si es positiva (optimista) y hacia la izquierda
// si es negativa, sobre una escala simétrica. Devuelve el ancho relativo (0 a 1) y el lado.
export function errorBars(kinds) {
  const max = Math.max(0, ...(kinds ?? []).map((k) => Math.abs(Number(k.error ?? 0))))
  return (kinds ?? []).map((k) => {
    const v = Number(k.error ?? 0)
    return { kind: k.kind, value: v, side: v > 0 ? 'right' : v < 0 ? 'left' : 'none', width: max > 0 ? Math.abs(v) / max : 0 }
  })
}

// El estimado de un producto en un escenario (AF-119): ritmo real × días que quedan / días transcurridos × factor,
// menos lo confirmado, en cajas enteras hacia abajo y nunca negativo. Con factor 1 es el de la previsión.
export function scenarioEstimate(actual, committed, elapsed, left, factor = 1) {
  if (!(elapsed > 0)) return { pace: 0, estimated: 0 }
  const raw = (Number(actual) * left * Number(factor)) / elapsed
  return { pace: Math.floor(raw + 1e-9), estimated: Math.max(Math.floor(raw - Number(committed) + 1e-9), 0) }
}

// El resultado de un escenario a partir de la previsión base: se quita el margen estimado de la base y se pone el del
// escenario (lo real, lo comprometido, los fijos y los extraordinarios no cambian). Productos: {actual_boxes,
// committed_boxes, estimated_price, variable_cost}. Los costes variables de venta, como en SQL, en proporción.
export function scenarioResult(base, products, days, pace = 1, price = 1) {
  const r = base.rows
  let sales = 0, variable = 0
  const items = products.map((p) => {
    const { pace: pc, estimated } = scenarioEstimate(p.actual_boxes, p.committed_boxes, days.elapsed, days.left, pace)
    const pr = Math.round(Number(p.estimated_price) * price * 10000) / 10000
    const s = cents(estimated * pr), v = cents(estimated * Number(p.variable_cost))
    sales += s; variable += v
    return { product: p.product, pace: pc, estimated, sales: s / 100, variable: v / 100 }
  })
  const sa = cents(r.sales.actual), sc = cents(r.sales.committed), sva = cents(r.selling_variable.actual)
  const sve = sa !== 0 ? Math.round((sva * (sc + sales)) / sa) : 0
  const margin = sales - variable - sve
  const common = cents(r.result.total) - cents(r.result.estimated)
  return { products: items, sales: sales / 100, variable: variable / 100, margin: margin / 100, result: (common + margin) / 100 }
}

// La escala vertical del abanico: de min(valores) a max(valores) (con el 0 dentro si zero), con marcas redondas
// (unas 4)
export function fanScale(values, zero = true) {
  const v = (values ?? []).map(Number).filter(Number.isFinite)
  let lo = Math.min(...(zero ? [0] : []), ...v), hi = Math.max(...(zero ? [0] : []), ...v)
  if (hi === lo) hi = lo + 1
  const raw = (hi - lo) / 4
  const mag = 10 ** Math.floor(Math.log10(raw))
  const step = [1, 2, 2.5, 5, 10].map((k) => k * mag).find((s) => s >= raw)
  lo = Math.floor(lo / step) * step; hi = Math.ceil(hi / step) * step
  const ticks = []
  for (let x = lo; x <= hi + step / 2; x += step) ticks.push(Math.round(x * 100) / 100)
  return { lo, hi, ticks }
}

// Dónde cae el cierre real en el abanico: 'below' (bajo el pesimista), 'low' (entre pesimista y base), 'high' (entre
// base y optimista) o 'above' (sobre el optimista)
export function closeBand(real, pessimistic, base, optimistic) {
  const x = cents(real)
  if (x < cents(pessimistic)) return 'below'
  if (x <= cents(base)) return 'low'
  if (x <= cents(optimistic)) return 'high'
  return 'above'
}

// ¿Falta la migración en la base de datos? (la función o la tabla no existen)
export const dbMissing = (e) => !!e && ['PGRST202', '42883', 'PGRST205', '42P01'].includes(e.code)
