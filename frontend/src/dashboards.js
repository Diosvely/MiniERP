// TABLEROS (v0.52.0 · ADR 0052): funciones puras de la barra superior y de los tableros.
// Las cifras las decide la base de datos (erp.dashboard_data, con el catálogo de 0075); aquí solo se formatean y dibujan.
import { money } from './format'
import { companyPath } from './router'
import { niceTicks } from './chart'

// Dirección de un tablero: #/empresa/<id>/tableros/<código>
export const dashPath = (companyId, code) => companyPath(companyId, `tableros/${code}`)

// Una cifra según su unidad: 184.264,69 € · 7,6 % · 1,32 · 65 días (v0.54.0: los periodos medios, sin decimales)
export function fmtMetric(v, unit, language) {
  if (v == null || Number.isNaN(Number(v))) return '—'
  const n = Number(v)
  const locale = language === 'en' ? 'en-GB' : 'es-ES'
  if (unit === 'eur') return `${money(n, language)} €`
  if (unit === 'days') {
    const d = Math.round(n)
    return `${d.toLocaleString(locale)} ${language === 'en' ? (d === 1 ? 'day' : 'days') : (d === 1 ? 'día' : 'días')}`
  }
  if (unit === 'pct') return `${(n * 100).toLocaleString(locale, { minimumFractionDigits: 1, maximumFractionDigits: 1 })} %`
  return n.toLocaleString(locale, { minimumFractionDigits: 2, maximumFractionDigits: 2 })
}

// Variación frente al año anterior: diferencia, % sobre el valor absoluto del anterior (null si era 0) y sentido
export function change(value, prev) {
  if (value == null || prev == null) return null
  const diff = Number(value) - Number(prev)
  const base = Math.abs(Number(prev))
  return { diff, pct: base < 0.005 ? null : diff / base, dir: Math.abs(diff) < 0.005 ? 'same' : diff > 0 ? 'up' : 'down' }
}

// Dentro, por debajo o por encima de la zona de referencia (la de los Ratios); null si no hay zona o valor
export function zoneStatus(v, min, max) {
  if (v == null || (min == null && max == null)) return null
  if (min != null && Number(v) < Number(min)) return 'low'
  if (max != null && Number(v) > Number(max)) return 'high'
  return 'ok'
}

// Eje de un gráfico: marcas redondas que incluyen el 0 (las barras y las líneas parten de él)
//   unit 'pct' (v0.53.0): los márgenes llegan como 0,6917; las marcas se redondean en % (0 %, 20 %, 40 %…) y no en
//   unidades, que dejaban todos los márgenes aplastados contra el cero
export function axis(values, unit) {
  const k = unit === 'pct' ? 100 : 1
  const v = values.filter((x) => x != null).map((x) => Number(x) * k)
  const lo = Math.min(0, ...v), hi = Math.max(0, ...v)
  if (hi - lo < 1) return [0, 50, 100].map((x) => x / k)   // todo a cero: un eje limpio, sin «0,5 €»
  return niceTicks(lo, hi).map((x) => x / k)
}

// ¿Hay algo que dibujar este ejercicio? (todo a cero o sin dato → se avisa en vez de enseñar un gráfico vacío)
export const hasData = (widget) => widget.items.some((it) => (it.series ?? []).some((v) => v != null && Math.abs(Number(v)) >= 0.005))

// Los periodos de una tarjeta con gráfico: los fines de mes del ejercicio o, con mode 'quarter' (v0.55.0), los cuatro
// trimestres (1, 2, 3, 4)
export const periods = (data, widget) => (widget?.mode === 'quarter' ? [1, 2, 3, 4] : data.months ?? [])

// El nombre de un periodo: el mes («Ene») o el trimestre («1T»; «Q1» en inglés)
export function periodLabel(p, language, monthNames) {
  if (typeof p === 'number') return language === 'en' ? `Q${p}` : `${p}T`
  return monthNames[Number(String(p).slice(5, 7)) - 1]
}

// El impuesto de la empresa, como se dice en cada idioma (VAT → IVA en español; IGIC igual en los dos)
export const taxName = (taxType, language) => (taxType === 'VAT' ? (language === 'en' ? 'VAT' : 'IVA') : taxType ?? '')

// Filas «periodo a periodo» de una tarjeta con gráfico (para «Ver como tabla» y el Excel):
//   [{ period, month (o null), quarter (o null), <código>: valor, <código>_prev: valor del año anterior }]
export function seriesRows(data, widget) {
  const quarter = widget?.mode === 'quarter'
  return periods(data, widget).map((p, i) => {
    const row = { period: p, month: quarter ? null : p, quarter: quarter ? p : null }
    for (const it of widget.items) {
      row[it.code] = it.series?.[i] ?? null
      row[`${it.code}_prev`] = it.series_prev?.[i] ?? null
    }
    return row
  })
}

// La tarjeta: su texto en el idioma
export const textOf = (o, field, language) => (language === 'en' ? o?.[`${field}_en`] || o?.[field] : o?.[field]) ?? ''

// Tabla de una tarjeta (v0.55.0): enlaza a la pantalla de sus métricas (Ratios si alguna es un ratio; si no, la de la
// primera), y la columna «Zona de referencia» sale solo si alguna métrica tiene zona (la del Resumen del año de
// Impuestos no tiene)
export function tableLink(items) {
  return items.some((it) => it.link === 'ratios') ? 'ratios' : items.find((it) => it.link)?.link ?? 'ratios'
}
export const hasZones = (items) => items.some((it) => it.ref_min != null || it.ref_max != null)

// Filas de una tarjeta de ranking (v0.56.0), en el orden en que se enseñan: los N primeros, el «Resto» (si queda
// alguno) y lo que no tiene tercero (si hay importe). share: el % sobre el total del ranking (clientes y proveedores) o
// sobre la cifra de negocios (gastos por naturaleza); null si la base es 0.
//   labels: { rest: (n) => texto, none: texto }
export function rankingRows(r, labels) {
  if (!r) return []
  const base = r.base === 'none' ? 0 : Number(r.base === 'sales' ? r.sales?.value : r.total?.value)   // none: sin % (v0.57.0)
  const share = (v) => (base && v != null ? Number(v) / base : null)
  const rows = (r.rows ?? []).map((x) => ({ kind: 'row', key: x.key, label: x.label, value: x.value, prev: x.prev, share: share(x.value),
    note: x.note, note_en: x.note_en }))
  if (Number(r.rest?.count) > 0) {
    rows.push({ kind: 'rest', key: null, label: labels.rest(r.rest.count), value: r.rest.value, prev: r.rest.prev, share: share(r.rest.value) })
  }
  if (Math.abs(Number(r.none?.value ?? 0)) >= 0.005 || Math.abs(Number(r.none?.prev ?? 0)) >= 0.005) {
    rows.push({ kind: 'none', key: null, label: labels.none, value: r.none.value, prev: r.none.prev, share: share(r.none.value) })
  }
  return rows
}

// Lista de control (v0.57.0): el icono de cada gravedad (siempre acompañado de su texto) y la cifra de cada fila
export const CHECK_ICON = { ok: '✓', info: 'ⓘ', warning: '⚠', error: '✗', na: '—' }

export function checkDetail(r, language, t) {
  if (r.severity === 'na' || r.value == null) return t('dash.check.na')
  const main = r.unit === 'eur' ? fmtMetric(r.value, 'eur', language) : Number(r.value).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES')
  const extra = Number(r.extra ?? 0)
  const tpl = extra > 0 ? t(`dash.check.extra.${r.code}`) : ''
  if (!tpl || tpl === `dash.check.extra.${r.code}`) return main
  return `${main} ${tpl.replace('{x}', r.unit === 'eur' ? fmtMetric(extra, 'eur', language) : extra.toLocaleString(language === 'en' ? 'en-GB' : 'es-ES'))}`
}


// v0.60.7 · MENÚ «AUDITORÍAS» (ADR 0064): cada tablero del catálogo lleva su grupo (erp.dashboards.area). La barra
// superior enseña un botón por grupo: «Tableros» (gestión) y «Auditorías». Sin grupo (antes de la 0096): tablero.
export const DASH_AREAS = ['tablero', 'auditoria']
export function groupDashboards(list) {
  const out = { tablero: [], auditoria: [] }
  for (const d of list ?? []) (out[d.area === 'auditoria' ? 'auditoria' : 'tablero']).push(d)
  return out
}

// v0.60.7 · TABLERO «SALDOS AL REVÉS»: las tarjetas de erp.reverse_cards
//   resumen: cuántas, cuántas imposibles (error) y cuántas por revisar (warning)
export function reverseSummary(cards) {
  const list = cards ?? []
  const errors = list.filter((c) => c.severity === 'error').length
  return { total: list.length, errors, review: list.length - errors }
}
//   filtro: 'all' · 'error' (imposibles) · 'warning' (por revisar)
export const filterCards = (cards, f) => (cards ?? []).filter((c) => f === 'all' || c.severity === f)
//   la partida en la que la presenta el Balance en el modelo elegido (el de la pantalla del Balance); si no, PYMES
export const cardLine = (card, model) => card?.lines?.[model] ?? card?.lines?.pymes ?? null

// ---------------------------------------------------------------------------------------------------------------------
// v0.61.0 · TABLEROS QUE CUENTAN UNA HISTORIA (ADR 0066): las piezas del «Resumen de dirección» por preguntas
// ---------------------------------------------------------------------------------------------------------------------

// Un importe en euros enteros, con el signo menos tipográfico: −6.000 €
export function euros(v, language) {
  if (v == null) return '—'
  const n = Math.round(Number(v))
  const s = Math.abs(n).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { maximumFractionDigits: 0, useGrouping: 'always' })
  return `${n < 0 ? '−' : ''}${s} €`
}
// Un % con su signo: +6,4 % · −13,7 %
export function signedPct(x, language) {
  if (x == null) return '—'
  const s = Math.abs(x * 100).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 1, maximumFractionDigits: 1 })
  return `${x > 0 ? '+' : x < 0 ? '−' : ''}${s} %`
}
const byCode = (items) => Object.fromEntries((items ?? []).map((it) => [it.code, it]))
const num = (x) => (x == null ? null : Number(x))

// LA FRASE RESUMEN: reglas fijas (sin IA), para que con los mismos datos diga siempre lo mismo.
//   title: cómo se mueven las ventas y el resultado frente al año anterior a la misma fecha (upUp, upDown, downUp,
//          downDown) o noPrev (sin año anterior)
//   line: 'inventory' si la variación de existencias (61) se mueve más que las compras (60): el margen no lo explican
//         las compras; si no, 'proc' (ventas y aprovisionamientos)
//   errors: saldos al revés imposibles (los de erp.reverse_cards)
export function storyHeadline(items, cards) {
  const m = byCode(items)
  const v = (c) => num(m[c]?.value), p = (c) => num(m[c]?.prev)
  const errors = (cards ?? []).filter((c) => c.severity === 'error').length
  if (v('SALES') == null || p('SALES') == null || v('RESULT') == null || p('RESULT') == null) {
    return { title: 'noPrev', line: null, errors, params: {} }
  }
  const title = `${v('SALES') >= p('SALES') ? 'up' : 'down'}${v('RESULT') >= p('RESULT') ? 'Up' : 'Down'}`
  const dInv = Math.abs((v('INVVAR') ?? 0) - (p('INVVAR') ?? 0))
  const dPurch = Math.abs((v('PURCH') ?? 0) - (p('PURCH') ?? 0))
  const share = (a, b) => (a == null || !b ? null : a / b)
  return {
    title,
    line: dInv >= 0.005 && dInv > dPurch ? 'inventory' : 'proc',
    errors,
    params: {
      gm: v('GM_PCT'), gmPrev: p('GM_PCT'),
      sales: change(v('SALES'), p('SALES'))?.pct ?? null,
      proc: change(v('PROC'), p('PROC'))?.pct ?? null,
      inv: v('INVVAR') == null ? null : -v('INVVAR'),        // su efecto en el resultado (gasto: negativo)
      purch: share(v('PURCH'), v('SALES')), purchPrev: share(p('PURCH'), p('SALES')),
    },
  }
}
// El texto de la frase, en el idioma: { title, line, warn } (line y warn pueden ser '')
export function headlineText(h, t, language) {
  const pct = (x) => fmtMetric(x, 'pct', language)
  const fill = (s, o) => Object.entries(o).reduce((acc, [k, x]) => acc.replace(`{${k}}`, x), s)
  const P = h.params
  const line = h.line === 'inventory'
    ? fill(t('dash.story.inventory'), { a: pct(P.gmPrev), b: pct(P.gm), x: euros(P.inv, language), c: pct(P.purch), d: pct(P.purchPrev) })
    : h.line === 'proc'
      ? fill(t('dash.story.proc'), { s: signedPct(P.sales, language), p: signedPct(P.proc, language), a: pct(P.gmPrev), b: pct(P.gm) })
      : ''
  const warn = h.errors === 0 ? '' : h.errors === 1 ? t('dash.story.warnOne') : fill(t('dash.story.warn'), { n: h.errors })
  return { title: t(`dash.story.title.${h.title}`), line, warn }
}

// LA CASCADA de las ventas al resultado: el primero es el punto de partida, el último el total; los intermedios suman
// con su signo (sign −1: el gasto llega en positivo y resta). Lo que no está en los pasos sale como «Otras partidas»
// (key 'other'), para que la cascada cuadre siempre con el resultado. Los pasos a cero no se dibujan.
export function waterfallSteps(items) {
  const list = items ?? []
  if (list.length < 2) return null
  const first = list[0], last = list[list.length - 1]
  const steps = list.slice(1, -1).map((it) => ({ key: it.code, label: it, value: (it.sign === -1 ? -1 : 1) * (num(it.value) ?? 0) }))
  const reached = steps.reduce((a, s) => a + s.value, num(first.value) ?? 0)
  const other = Math.round(((num(last.value) ?? 0) - reached) * 100) / 100
  if (Math.abs(other) >= 0.005) steps.push({ key: 'other', label: null, value: other })
  return { start: { key: first.code, label: first, value: num(first.value) ?? 0 }, steps: steps.filter((s) => Math.abs(s.value) >= 0.005),
           end: { key: last.code, label: last, value: num(last.value) ?? 0 }, other }
}

// UN RATIO SOBRE SU ZONA: la escala (de 0, o del valor si es negativo, al mayor de valor y zona × 1,5) y las posiciones
// en % del ancho de la barra
export function zoneBar(value, min, max) {
  const v = num(value)
  const top = Math.max(v ?? 0, num(max) ?? num(min) ?? 0) * 1.5 || 1
  const lo = Math.min(0, v ?? 0)
  const pos = (x) => (x == null ? null : Math.max(0, Math.min(100, ((Number(x) - lo) / (top - lo)) * 100)))
  return { value: pos(v), from: pos(min ?? lo), to: pos(max ?? top) }
}

// LA ALARMA DE LOS RATIOS: la prueba ácida resta las existencias a la liquidez, así que nunca puede ser mayor… salvo
// que las existencias sean negativas (un error contable, no más liquidez)
export function quickAlarm(cr, qr, inventories) {
  return cr != null && qr != null && Number(qr) > Number(cr) + 0.00005 && (inventories == null || Number(inventories) < 0)
}
