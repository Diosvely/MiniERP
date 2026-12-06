// v0.59.3 · Portada: enlaces del autor, las secciones y cómo se llega a ellas.
export const REPO = 'https://github.com/Diosvely/MiniERP'
export const LINKEDIN = 'https://www.linkedin.com/in/diosvelyperezarteaga/'
export const YOUTUBE = 'https://www.youtube.com/@DiosvelyPerez'

// Las 6 funciones (texto en i18n: landingFeature.<clave>) y los puntos de «¿Por qué MiniERP?» (landingWhy.<clave>)
export const FEATURES = ['accounting', 'reports', 'dashboards', 'ai', 'trace', 'import']
export const WHY = ['doing', 'practice', 'auditor', 'norm', 'open']

// v0.66.0 · «Lo que vas a ver»: 4 gráficos de MUESTRA con datos ficticios (no salen de ninguna empresa).
// Importes en miles de euros; el balance, en % del total. Cada dato cuadra: los tests lo comprueban.
export const SAMPLE = {
  balance: { assets: [['anc', 62], ['ac', 38]], funding: [['pn', 48], ['pnc', 30], ['pc', 22]] },
  waterfall: [['sales', 100], ['supplies', -45], ['staff', -25], ['other', -12], ['amort', -6]],
  forecast: { weeks: [18, 21, 17, 14, 16, 12, 9, 11, 15, 13, 10, 14, 19], minimum: 10 },
  checks: { total: 25, ok: 23, items: ['balance', 'vat', 'reverse'] },
}
export const CHARTS = ['balance', 'waterfall', 'forecast', 'checks']

// Resultado de la cascada (ventas menos gastos)
export const waterfallResult = (steps = SAMPLE.waterfall) => steps.reduce((s, [, v]) => s + v, 0)

// Semanas de la previsión por debajo del saldo mínimo
export const weeksBelow = ({ weeks, minimum } = SAMPLE.forecast) => weeks.filter((w) => w < minimum).length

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
