// =====================================================================
// LAS PANTALLAS QUE EL CHAT PUEDE ENLAZAR (v1.14.0, ADR 0126)
// ---------------------------------------------------------------------
// Una lista cerrada, la misma para la función de Cloudflare y para la web. Lo que no esté aquí no se convierte en enlace, venga del
// modelo o de donde venga. Una ruta es lo que va detrás de #/c/<empresa>/ (menos la del plan contable, que es #/pgc/<cuenta>).
// =====================================================================

const PERIOD = '\\d{4}(?:-\\d{2}-\\d{2})?'
const ROUTE = new RegExp(`^(?:pgc/\\d{3,4}|entries|settlement|reports(?:/mayor/\\d{4,12}/\\d{4})?|(?:balance|pyg)(?:/${PERIOD}(?:/3d)?)?`
  + `|(?:ratios|cashflow|together)(?:/\\d{4}(?:/3d)?)?|today(?:/\\d{4}-\\d{2}-\\d{2})?|hotel_usali(?:/\\d{4}-\\d{2}(?:/[a-z_]{3,30})?)?)$`)

export const isScreen = (route) => typeof route === 'string' && ROUTE.test(route)

// Las que puede pedir el modelo con abrir_pantalla: nombre → ruta y rótulo
const SCREENS = {
  balance: { route: (c) => `balance/${c.year}`, es: 'Balance de situación', en: 'Balance sheet' },
  pyg: { route: (c) => `pyg/${c.year}`, es: 'Cuenta de resultados', en: 'Income statement' },
  ratios: { route: (c) => `ratios/${c.year}`, es: 'Ratios', en: 'Ratios' },
  mayor: { route: () => 'reports', es: 'Libro mayor y sumas y saldos', en: 'General ledger and trial balance' },
  flash: { route: (c) => (c.day ? `today/${c.day}` : 'today'), es: 'Hoy', en: 'Today' },
  departamentos: { route: (c) => (c.day ? `hotel_usali/${c.day.slice(0, 7)}` : 'hotel_usali'), es: 'Informe USALI, por departamentos', en: 'USALI statement, by department' },
  asientos: { route: () => 'entries', es: 'Asientos', en: 'Journal entries' },
  impuestos: { route: () => 'settlement', es: 'Liquidación de IVA o IGIC', en: 'VAT or IGIC settlement' },
  balance_3d: { route: (c) => `balance/${c.year}/3d`, es: 'Balance en 3D', en: 'Balance sheet in 3D' },
  efectivo_3d: { route: (c) => `cashflow/${c.year}/3d`, es: 'Efectivo en 3D', en: 'Cash in 3D' },
  resultados_3d: { route: (c) => `pyg/${c.year}/3d`, es: 'Resultados en 3D', en: 'Income statement in 3D' },
  ratios_3d: { route: (c) => `ratios/${c.year}/3d`, es: 'Ratios en 3D', en: 'Ratios in 3D' },
}
export const SCREEN_NAMES = Object.keys(SCREENS)

// { label, screen } o null si no está en la lista
export function openScreen(name, context, language = 'es') {
  if (!Object.hasOwn(SCREENS, name ?? '')) return null
  const s = SCREENS[name]
  const screen = s.route(context)
  return isScreen(screen) ? { label: language === 'en' ? s.en : s.es, screen } : null
}
