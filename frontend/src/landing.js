// v0.59.3 · Portada: enlaces del autor, las secciones y cómo se llega a ellas.
export const REPO = 'https://github.com/Diosvely/MiniERP'
export const LINKEDIN = 'https://www.linkedin.com/in/diosvelyperezarteaga/'
export const YOUTUBE = 'https://www.youtube.com/@DiosvelyPerez'

// Las 6 funciones (texto en i18n: landingFeature.<clave>). v0.67.0: se quitan los 5 pasos de «Cómo se aprende aquí»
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
  new Intl.NumberFormat(language === 'en' ? 'en-GB' : 'es-ES', { style: 'currency', currency: 'EUR', maximumFractionDigits: 0 })
    .format(v)

// Vista de la app en la portada (v0.66.1): hecha con código, no una captura. Datos ficticios.
export const PREVIEW = {
  kpis: [['revenue', 292298, 8.4], ['result', 96900, 5.1], ['cash', 147859, -2.3]],
  income: [21, 24, 19, 18, 20, 14, 17, 16, 25, 19, 20, 22],
  expense: [15, 13, 16, 14, 15, 16, 12, 14, 17, 15, 12, 16],
}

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

// v0.67.0 · El asiento de la portada («Cuaderno contable»): una compra de mercaderías con IVA al 21 %, datos ficticios.
// Cada línea: [cuenta, debe, haber]. El test comprueba que cuadra (debe = haber) y que el IVA es el 21 % de la base.
export const ENTRY = {
  number: 14, date: '2026-03-12',
  lines: [['600', 1000, 0], ['472', 210, 0], ['400', 0, 1210]],
}
export const entryTotals = (lines = ENTRY.lines) =>
  lines.reduce((s, [, d, h]) => ({ debit: s.debit + d, credit: s.credit + h }), { debit: 0, credit: 0 })

// Importe con dos decimales (formato de libro: 1.210,00)
export const amount = (v, language = 'es') =>
  new Intl.NumberFormat(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 2, maximumFractionDigits: 2, useGrouping: 'always' }).format(v)

// v0.67.0 · El acceso (entrar y crear cuenta) es un cuadro de diálogo de la portada. La cabecera lo abre con este evento,
// sin tocar el hash de la ruta. Devuelve false si no hay ventana (por ejemplo, en los tests sin DOM).
export const ACCESS_EVENT = 'minierp:acceso'
export function openAccess(win = globalThis.window) {
  if (!win?.dispatchEvent) return false
  win.dispatchEvent(new Event(ACCESS_EVENT))
  return true
}
