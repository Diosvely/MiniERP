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
export function destinationParts(calc) {
  const d = calc?.destination
  if (!d) return null
  const parts = [
    { key: 'finished', value: Number(d.finished) || 0 },
    { key: 'wip', value: Number(d.wip) || 0 },
    { key: 'abnormal', value: Number(d.abnormal) || 0 },
  ]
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
