// v0.61.0 · TARJETAS DE LOS RATIOS (ADR 0066): cada ratio con su pregunta, sus dos componentes, la operación y el
// resultado, como en el tablero de Power BI de Diosvely. Funciones puras (se prueban sin pantalla).
//   r: una fila de erp.financial_ratios con las columnas nuevas de erp.ratio_defs (question, num_label, den_label, op,
//      parts_of, read_high, read_low…) · byCode: todas las filas por código (el fondo de maniobra toma los componentes
//      de la liquidez general: parts_of)

import { money } from './format'

const n = (x) => (x == null ? null : Number(x))

// Valor según la unidad: 1,32 · 7,6 % · 71 días · 184.264,69
export function ratioText(v, unit, language, days) {
  const f = (x, d) => Number(x).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: d, maximumFractionDigits: d })
  if (v == null) return '—'
  if (unit === 'pct') return `${f(v * 100, 1)} %`
  if (unit === 'days') return `${f(v, 0)} ${days}`
  if (unit === 'eur') return money(v, language)
  return f(v, 2)
}
// La zona de referencia: «1,50 – 2,00», «≥ 1,50», «≤ 60 días»
export function ratioZone(r, language, days) {
  const f = (v) => ratioText(v, r.unit, language, days)
  if (r.ref_min != null && r.ref_max != null) return `${f(r.ref_min)} – ${f(r.ref_max)}`
  if (r.ref_min != null) return `≥ ${f(r.ref_min)}`
  if (r.ref_max != null) return `≤ ${f(r.ref_max)}`
  return null
}

// Los dos componentes de la fórmula: [{ label, amount }, { label, amount }] o null (un importe sin componentes)
export function ratioParts(r, byCode, language) {
  const en = language === 'en'
  const lab = (k) => (en ? r[`${k}_en`] || r[k] : r[k])
  if (!r.op) return null
  if (r.op === '−') {
    const src = byCode?.[r.parts_of]
    if (!src || src.num == null || src.den == null) return null
    return [{ label: lab('num_label'), amount: n(src.num) }, { label: lab('den_label'), amount: n(src.den) }]
  }
  if (r.num == null || r.den == null) return null
  // × 365: el numerador llega multiplicado por 365 (erp.ratio_parts); el componente es el saldo
  const a = r.op === '×365' ? n(r.num) / 365 : n(r.num)
  return [{ label: lab('num_label'), amount: a }, { label: lab('den_label'), amount: n(r.den) }]
}

// Existencias que se restan en la prueba ácida: liquidez (AC) − prueba ácida (AC − existencias)
export function inventoriesOf(byCode) {
  const cr = byCode?.CR, qr = byCode?.QR
  if (!cr || !qr || cr.num == null || qr.num == null) return null
  return Math.round((n(cr.num) - n(qr.num)) * 100) / 100
}

// La alarma: la prueba ácida supera a la liquidez general (solo pasa con existencias negativas)
export function ratioAlarm(r, byCode) {
  if (r.code !== 'QR') return false
  const cr = byCode?.CR
  return r.value != null && cr?.value != null && n(r.value) > n(cr.value) + 0.00005
}

// ¿Empeora frente al año anterior? Solo en rentabilidad, donde más es mejor (en liquidez o endeudamiento depende de la
// zona, y eso ya lo dice el estado)
export const worsens = (r) => r.grp === 'profitability' && r.value != null && r.value_prev != null && n(r.value) < n(r.value_prev) - 0.00005

// La lectura de un ratio fuera de su zona (por encima o por debajo), si la hay
export function ratioReading(r, language) {
  const k = r.status === 'high' ? 'read_high' : r.status === 'low' ? 'read_low' : null
  if (!k) return ''
  return (language === 'en' ? r[`${k}_en`] || r[k] : r[k]) ?? ''
}
