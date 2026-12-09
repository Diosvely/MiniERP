// v0.72.0 · COSTES I (ADR 0083): costes por procesos secuenciales con traspaso. Las reglas de cálculo viven en SQL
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
// conversión; en el centro Terminado, los generales de fábrica). top = el acumulado.
export function buildupBars(steps) {
  return (steps ?? []).map((s) => {
    const received = Number(s.received) || 0
    const materials = Number(s.materials) || 0
    const conversion = Number(s.conversion) || 0
    return { center: s.center, kind: s.kind, unit: s.unit, qtyOut: Number(s.qty_out) || 0, received, materials, conversion,
             added: materials + conversion, top: received + materials + conversion }
  })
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
