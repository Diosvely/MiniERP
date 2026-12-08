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

// v0.68.0-boceto · Datos FICTICIOS de la portada copiada del boceto. Las cifras de arriba salen de las de abajo, así que
// cuadran (los tests lo comprueban): los ingresos del año son la suma de los meses y el resultado, ingresos menos gastos.
export const BOCETO = {
  income: [38200, 39400, 40100, 39800, 41200, 40600, 39900, 41800, 40700, 42100, 41300, 41140],
  expense: [35100, 36300, 36500, 36400, 37600, 37100, 36500, 38200, 37200, 38300, 37600, 36580],
  deltas: { income: 8.4, result: 12.1, cash: -2.3 },
  current: { assets: 156200, liabilities: 110000 },          // liquidez = activo corriente / pasivo corriente
  checks: { ok: 18, total: 25 },                              // salud financiera = comprobaciones superadas
  funding: { equity: 291000, debt: 209000 },                  // patrimonio neto y pasivo (el balance)
  assets6: [452000, 461000, 470000, 478000, 489000, 500000],  // activo total de los 6 últimos meses
  waterfall: [120000, -45000, -32140],                        // ventas, costes y gastos → resultado
  forecast: [61000, 66500, 59800, 64200, 68420, 72100],       // saldo de tesorería de enero a junio
  minimum: 60000,
  products: [42, 34, 24],                                     // % del margen por producto
}
const sum = (xs) => xs.reduce((s, v) => s + v, 0)
export function bocetoKpis(d = BOCETO) {
  const income = sum(d.income), expense = sum(d.expense)
  return {
    income, result: income - expense,
    liquidity: Math.round((d.current.assets / d.current.liabilities) * 100) / 100,
    cash: d.forecast[4],
    health: Math.round((d.checks.ok / d.checks.total) * 100),
    equityPct: Math.round((d.funding.equity / (d.funding.equity + d.funding.debt)) * 1000) / 10,
    waterfallResult: sum(d.waterfall),
  }
}
// Mapa de calor del análisis de rentabilidad: 6 × 6 casillas con un valor de 0 a 4 (fijo, para que no cambie)
export const HEAT = [3, 1, 2, 4, 0, 2, 1, 4, 3, 1, 2, 3, 2, 0, 4, 3, 1, 4, 4, 2, 1, 0, 3, 1, 0, 3, 2, 4, 1, 2, 2, 1, 4, 2, 3, 0]
// Cascada del boceto: cada paso parte de donde acabó el anterior; el último es el resultado (desde cero)
export function bocetoSteps(w = BOCETO.waterfall) {
  const out = []
  let acc = 0
  for (const v of w) { out.push({ from: acc, to: acc + v }); acc += v }
  out.push({ from: 0, to: acc })
  return out
}
