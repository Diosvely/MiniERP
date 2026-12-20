// v0.86.0 · PRONÓSTICO I (ADR 0097): la previsión de gestión del cierre de mes. Las cifras las calcula SQL
// (erp.forecast_month, migración 0125); aquí solo las reglas que la pantalla explica y dibuja, como funciones puras:
// el estimado por ritmo, lo devengado de los fijos, el reparto real · comprometido · estimado y la escala de la barra.

// Los tres tipos de importe, en el orden de la pantalla (del más seguro al menos seguro)
export const KINDS = ['actual', 'committed', 'estimated']

// Las filas de la previsión de gestión (§3.3): [clave, signo]. Las de coste restan.
export const FORECAST_ROWS = [
  ['sales', 1], ['variable', -1], ['selling_variable', -1], ['margin', 1], ['fixed', -1], ['extraordinary', -1], ['result', 1],
]

// Los días de un mes a una fecha de corte (AAAA-MM-DD): transcurridos (con el de hoy), los que quedan y el total
export function monthDays(cutoff) {
  const [y, m, d] = String(cutoff).slice(0, 10).split('-').map(Number)
  const total = new Date(Date.UTC(y, m, 0)).getUTCDate()
  return { elapsed: d, left: total - d, total }
}

// El estimado de un producto (§2.4): ritmo diario real × días que quedan − lo confirmado, en cajas enteras hacia abajo
// y nunca negativo
export function paceEstimate(actual, committed, elapsed, left) {
  if (!(elapsed > 0)) return { pace: 0, estimated: 0 }
  const pace = Math.floor((Number(actual) * left) / elapsed + 1e-9)
  const estimated = Math.max(Math.floor((Number(actual) * left) / elapsed - Number(committed) + 1e-9), 0)
  return { pace, estimated }
}

// Lo devengado de un fijo del mes (AF-82): importe × días transcurridos / días del mes, en céntimos
export const accrued = (amount, elapsed, total) => (total > 0 ? Math.round((Number(amount) * elapsed * 100) / total) / 100 : 0)

const cents = (v) => Math.round(Number(v ?? 0) * 100)

// El reparto de una fila de la tabla: los tres tipos suman la previsión (en céntimos, sin sorpresas de coma flotante)
export function splitTotal(row) {
  const parts = KINDS.map((k) => cents(row?.[k]))
  return { parts: parts.map((c) => c / 100), total: parts.reduce((a, b) => a + b, 0) / 100, ok: parts.reduce((a, b) => a + b, 0) === cents(row?.total) }
}

// Qué parte de un importe es cada tipo (en %, con una cifra decimal), por el método del mayor resto: siempre suma 100
export function kindShares(row) {
  const parts = KINDS.map((k) => Math.max(cents(row?.[k]), 0))
  const sum = parts.reduce((a, b) => a + b, 0)
  if (sum === 0) return KINDS.map(() => 0)
  const exact = parts.map((c) => (c * 1000) / sum)           // en décimas de punto
  const tenths = exact.map(Math.floor)
  let missing = 1000 - tenths.reduce((a, b) => a + b, 0)
  const order = exact.map((x, i) => [x - Math.floor(x), i]).sort((a, b) => b[0] - a[0])
  for (const [, i] of order) { if (missing <= 0) break; tenths[i] += 1; missing -= 1 }
  return tenths.map((x) => x / 10)
}

// Los tramos de la barra apilada del resultado previsto: lo real, lo comprometido y lo estimado, uno tras otro desde 0.
// Un tramo negativo (el comprometido del resultado puede serlo: la nómina que falta pesa más que lo vendido) baja.
export function stackSegments(row) {
  let at = 0
  return KINDS.map((k) => {
    const v = Number(row?.[k] ?? 0)
    const seg = { kind: k, value: v, from: at, to: at + v }
    at += v
    return seg
  })
}

// La escala de la barra: de min(0, tramos) a max(tramos, presupuesto), con un margen y marcas redondas
export function barScale(segments, budget) {
  const ends = [0, Number(budget ?? 0), ...segments.flatMap((s) => [s.from, s.to])]
  let lo = Math.min(...ends), hi = Math.max(...ends)
  if (hi === lo) hi = lo + 1
  const raw = (hi - lo) / 4
  const mag = 10 ** Math.floor(Math.log10(raw))
  const step = [1, 2, 2.5, 5, 10].map((k) => k * mag).find((s) => s >= raw)
  lo = Math.floor(lo / step) * step; hi = Math.ceil(hi / step) * step
  const ticks = []
  for (let v = lo; v <= hi + step / 2; v += step) ticks.push(Math.round(v * 100) / 100)
  return { lo, hi, ticks }
}

// Las líneas de la previsión que hay detrás de un importe de la tabla (para el zoom)
export const linesOf = (lines, section, kind) => (lines ?? []).filter((l) => l.section === section && (kind == null || l.kind === kind))
