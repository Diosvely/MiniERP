// v0.59.3 · Portada: enlaces del autor, las secciones y cómo se llega a ellas.
export const REPO = 'https://github.com/Diosvely/MiniERP'
export const LINKEDIN = 'https://www.linkedin.com/in/diosvelyperezarteaga/'
export const YOUTUBE = 'https://www.youtube.com/@DiosvelyPerez'

// Las 6 funciones (texto en i18n: landingFeature.<clave> y landingFeatureShort.<clave>)
export const FEATURES = ['accounting', 'reports', 'dashboards', 'ai', 'trace', 'import']

// v0.66.1 · «Lo que vas a ver»: 4 gráficos de MUESTRA con datos ficticios (no salen de ninguna empresa), en euros.
// Cada dato cuadra: los tests lo comprueban (el activo es igual al PN más el pasivo, la cascada llega al resultado…).
export const SAMPLE = {
  balance: { assets: [['anc', 310000], ['ac', 190000]], funding: [['pn', 240000], ['pnc', 150000], ['pc', 110000]] },
  // null = subtotal que se calcula (EBITDA y resultado de explotación)
  waterfall: [['sales', 100000], ['supplies', -45000], ['staff', -25000], ['other', -12000], ['ebitda', null],
    ['amort', -6000], ['result', null]],
  // 12 meses desde julio: los 6 primeros son reales (hasta «hoy») y los 6 siguientes, previstos
  forecast: { firstMonth: 6, today: 5, balances: [42000, 38000, 45000, 51000, 47000, 40000, 36000, 29000, 24000, 31000, 38000, 44000],
    minimum: 30000 },
  checks: { total: 25, ok: 23, items: ['balance', 'vat', 'close', 'reverse'] },
}
export const CHARTS = ['balance', 'waterfall', 'forecast', 'checks']

// Barras de la cascada: cada paso parte de donde acabó el anterior; los subtotales arrancan en cero
export function waterfallBars(steps = SAMPLE.waterfall) {
  let acc = 0
  return steps.map(([k, v]) => {
    if (v === null) return { k, from: 0, to: acc, kind: 'subtotal' }
    const bar = { k, from: acc, to: acc + v, kind: v >= 0 && acc === 0 ? 'start' : v >= 0 ? 'up' : 'down' }
    acc += v
    return bar
  })
}

// Meses previstos (después de «hoy») por debajo del saldo mínimo
export const monthsBelow = ({ balances, minimum, today } = SAMPLE.forecast) =>
  balances.filter((v, i) => i > today && v < minimum).length

// Suma de una masa del balance
export const total = (parts) => parts.reduce((s, [, v]) => s + v, 0)

// Importe en euros, sin decimales, con el formato del idioma (es-ES: 100.000 €)
export const euros = (v, language = 'es') =>
  new Intl.NumberFormat(language === 'en' ? 'en-GB' : 'es-ES', { style: 'currency', currency: 'EUR', maximumFractionDigits: 0, useGrouping: 'always' })
    .format(v)

// v0.66.2 · La firma de la portada: el recorrido de una factura de venta (datos ficticios).
// Cada importe lleva una «pista» (total, base, iva) para resaltarlo en todos los pasos a la vez.
export const TRIP = (() => {
  const base = 1000, vatRate = 21
  const vat = (base * vatRate) / 100, total = base + vat
  return {
    base, vat, total, vatRate,
    entry: [['a430', total, 0, 'total'], ['a700', 0, base, 'base'], ['a477', 0, vat, 'vat']],
    statements: [['receivables', total, 'total'], ['tax', vat, 'vat'], ['revenue', base, 'base']],
  }
})()

// Importe con dos decimales, como en un asiento (es-ES: 1.210,00 €)
export const euros2 = (v, language = 'es') =>
  new Intl.NumberFormat(language === 'en' ? 'en-GB' : 'es-ES', { style: 'currency', currency: 'EUR', minimumFractionDigits: 2, useGrouping: 'always' })
    .format(v)

// Ir a una sección de la portada SIN tocar el hash: la web enruta con #/… (router.js), y un href="#acceso" cambiaría
// de ruta. Lleva el foco al primer campo (o, si no hay, al primer botón) de la sección, para quien navega con teclado.
export function scrollToSection(id, doc = globalThis.document) {
  const el = doc?.getElementById(id)
  if (!el) return false
  el.scrollIntoView?.({ behavior: 'smooth', block: 'start' })
  const target = el.querySelector?.('input') ?? el.querySelector?.('button')   // el correo antes que las pestañas
  target?.focus?.({ preventScroll: true })
  return true
}
