// v0.63.0 · INTERFAZ POR ÁREAS (ADR 0072; desde la v0.70.0 en la barra lateral, ADR 0081): antes pestañas arriba y cinta, con las
// pantallas del área abierta en grupos con nombre. Sustituye al menú lateral en acordeón, que crecía hacia abajo con
// cada módulo nuevo. Regla para que no se descontrole: como mucho 4 grupos por área y unos 5 botones por grupo.
//
// Cada botón de la cinta es una de estas cosas:
//   'entries'            → una pantalla de la empresa (#/empresa/<id>/entries)
//   'treasury/forecast'  → una pantalla con su pestaña (#/empresa/<id>/treasury/forecast)
//   { to: 'balance' }    → un ACCESO DIRECTO a una pantalla de otra área (no cambia de área: L1, Balance y PyG viven
//                          en Informes y Cierre solo los enlaza)
//   { href: '/practicar', key: 'practice' } → una página del Mini ERP fuera de la empresa (Aprender)
//   { dash: 'tablero' | 'auditoria' } → la lista de tableros de esa clase (se cargan de erp.dashboards)
export const AREAS = [
  { id: 'home', groups: [] },
  // v0.99.0 · DÍA A DÍA (ADR 0110): cómo va el mes con los datos hasta ayer, el parte de la fábrica y el calendario
  { id: 'daily', groups: [{ id: 'daily', items: ['today', 'production_report', 'work_calendar', 'workforce', 'norms'] }] },
  { id: 'accounting', groups: [
    { id: 'record', items: ['entries'] },
    { id: 'consult', items: ['journal', 'reports', 'accounts'] },
    { id: 'close', items: ['adjustments', 'subsequent', 'closing'] },   // v0.70.0 · sin accesos ↗: el Balance y la PyG viven en Informes
  ] },
  { id: 'billing', groups: [
    { id: 'documents', items: ['invoices', 'recurring', 'outlays'] },   // v0.96.0 · facturas periódicas y suplidos (ADR 0107)
    { id: 'partners', items: ['partners'] },
    { id: 'contracts', items: ['contracts', 'retentions'] },   // v0.95.0 · contratos largos y retenciones de garantía (ADR 0106)
    { id: 'hours', items: ['timesheets', 'service_margin'] },   // v0.96.0 · horas del equipo y qué deja cada cliente (ADR 0107)
  ] },
  { id: 'treasury', groups: [
    { id: 'collect', items: ['payments', 'statement'] },   // v1.8.0 · cuenta del cliente (ADR 0119)
    { id: 'cash', items: ['treasury', 'treasury/forecast', 'treasury/reconcile'] },
    { id: 'bills', items: ['treasury/bills', 'treasury/remittances'] },   // v0.64.0 · cartera de efectos
    { id: 'invest', items: ['investments'] },   // v0.89.0 · inversiones financieras (ADR 0100)
  ] },
  { id: 'taxes', groups: [
    { id: 'vat', items: ['settlement', 'forms', 'prorata'] },
    { id: 'withholding', items: ['withholdings'] },
    { id: 'corporate', items: ['corporate_tax', 'ric'] },   // v1.9.0 · reserva para inversiones en Canarias (ADR 0120)
    { id: 'taxSetup', items: ['taxes'] },
  ] },
  { id: 'business', groups: [
    { id: 'assets', items: ['assets', 'ffe_reserve'] },   // v1.9.0 · reserva de reposición (ADR 0120)
    { id: 'funding', items: ['financing', 'grants'] },
    { id: 'company', items: ['equity'] },
  ] },
  // v0.92.0 · COMERCIO (ADR 0103): la caja del día, el recuento por familias y los indicadores del sector. Sirve a
  // cualquier tienda u hostelería, no solo al caso del supermercado
  { id: 'retail', groups: [
    // v0.94.0: caja, recuento y márgenes en un grupo, para dejar sitio a «Tienda online» (máximo 4 grupos por área)
    { id: 'till', items: ['retail_cash', 'retail_count', 'retail_margin', 'recipes', 'daily_close'] },   // v1.6.0 · escandallos (ADR 0117) · v1.7.0 · cierre del día (ADR 0118)
    { id: 'hotel', items: ['bookings', 'allotments', 'hotel_stays', 'hotel_bundles'] },   // v1.8.0 · contratos de cupo (ADR 0119)
    { id: 'online', items: ['online_settlements', 'online_returns'] },
    { id: 'sector', items: ['retail_sector', 'hotel_usali', 'hotel_departments', 'retail_behind'] },   // v1.11.0 · informe USALI (ADR 0122)
  ] },
  // v0.78.0 · PERSONAL, área propia (antes un grupo de Gestión empresarial, que se hacía demasiado largo): la nómina del mes,
  // el recibo y el IRPF; el convenio y las horas; y el coste de personal (ADR 0089)
  { id: 'people', groups: [
    { id: 'payrun', items: ['payroll', 'payroll_slip', 'payroll_irpf', 'payroll_termination'] },   // v0.79.0 · Baja y finiquito
    { id: 'staffSetup', items: ['payroll_agreement', 'seasonal', 'payroll_hours'] },
    { id: 'staffCost', items: ['personnel'] },
  ] },
  // v0.72.0 · Costes por procesos (ADR 0083): la analítica, entre la gestión de la empresa y los informes
  { id: 'costs', groups: [
    { id: 'process', items: ['cost_centers', 'cost_month', 'cost_sheet', 'cost_standard', 'cost_margin'] },
    { id: 'budget', items: ['cost_budget', 'cost_budget_actual', 'decisions', 'accept_order', 'forecast'] },   // v0.76.0 · Costes V (ADR 0087) · v0.84.0 decisiones (ADR 0095) · v0.86.0 previsión (ADR 0097) · v1.6.0 ¿lo acepto? (ADR 0117)
    { id: 'warehouse', items: ['stock'] },   // v0.81.0 · Costes VII: almacén (ADR 0092)
    { id: 'jobs', items: ['orders', 'abc'] },   // v0.82.0 · Costes VIII: costes por pedidos (ADR 0093) · v0.83.0 ABC (ADR 0094)
  ] },
  { id: 'reports', groups: [
    { id: 'together', items: ['together'] },   // v1.4.0 · los tres informes juntos, antes que cada uno (ADR 0115)
    { id: 'statements', items: ['balance', 'pyg', 'cashflow', 'ecpn', 'memory'] },
    { id: 'analysis', items: ['ratios', 'horizontal', { dash: 'tablero' }] },
    { id: 'audit', items: ['checks', { dash: 'auditoria' }] },
  ] },
  { id: 'learn', groups: [
    { id: 'case', items: ['case'] },
    { id: 'study', items: [{ href: '/practicar', key: 'practice' }, { href: '/pgc', key: 'pgc' }] },
  ] },
  { id: 'config', groups: [
    { id: 'access', items: ['access'] },
  ] },
]

// Pantallas que no salen en la cinta pero son de un área (se abren desde otra pantalla)
const EXTRA = { entry: 'accounting', asiento: 'accounting', tableros: 'reports' }

// La pantalla (sin la pestaña) de un botón que es pantalla; null si es acceso directo, enlace o lista de tableros
export const screenOf = (item) => (typeof item === 'string' ? item.split('/')[0] : null)

// El área de una pantalla: la del grupo que la tiene (los accesos directos no cuentan)
export function areaOf(section) {
  if (EXTRA[section]) return EXTRA[section]
  for (const a of AREAS) for (const g of a.groups) if (g.items.some((it) => screenOf(it) === section)) return a.id
  return 'home'
}

// Lo que se ve de un área: solo las pantallas permitidas; un grupo sin botones no sale, y un área sin grupos tampoco
// (salvo Inicio, que no tiene cinta, y Configuración si hay acciones de empresa). El modo NO esconde nada: en Básico
// las pantallas del modo Auditor salen atenuadas con la etiqueta «Auditor» (isAdvanced), para que nadie crea que faltan.
const permitted = (it, { allowed }) => {
  if (typeof it === 'string') return allowed.has(screenOf(it))
  if (it.to) return allowed.has(it.to)
  return true   // tableros y enlaces de Aprender: siempre
}
export function visibleGroups(area, opts) {
  return (AREAS.find((a) => a.id === area)?.groups ?? [])
    .map((g) => ({ ...g, items: g.items.filter((it) => permitted(it, opts)) }))
    .filter((g) => g.items.length > 0)
}

// ¿Es un botón del modo Auditor visto en modo Básico? (los tableros y Aprender nunca lo son)
export function isAdvanced(it, { basic, isBasic }) {
  if (!isBasic) return false
  const s = typeof it === 'string' ? screenOf(it) : it.to
  return Boolean(s) && !basic.has(s)
}

// Las áreas que salen arriba
export function visibleAreas(opts, { companyActions = false } = {}) {
  return AREAS.filter((a) => a.id === 'home' || visibleGroups(a.id, opts).length > 0 || (a.id === 'config' && companyActions))
}

// La primera pantalla de un área (al pulsar su pestaña): la primera del modo en que se está; si no hay, la primera
export function firstScreen(area, opts) {
  const screens = visibleGroups(area, opts).flatMap((g) => g.items).filter((it) => typeof it === 'string')
  return screens.find((it) => !isAdvanced(it, opts)) ?? screens[0] ?? null
}

// ¿Está activo este botón? 'treasury' cuenta como activo con su pestaña por defecto; Nuevo asiento, como Asientos
export function isActive(item, section, param) {
  if (typeof item !== 'string') return false
  const [s, p] = item.split('/')
  if (s === 'entries' && section === 'entry') return true
  if (s !== section) return false
  if (p === undefined) return section !== 'treasury' || !param || param === 'accounts'
  return param === p
}

// =====================================================================================================================
// v0.70.0 · BARRA LATERAL (ADR 0081): las mismas áreas, ahora en una lista a la izquierda con una sola abierta.
// Aprender y Configuración van abajo, separadas de las áreas de trabajo.
export const BOTTOM_AREAS = ['learn', 'config']

// El título de un grupo solo se enseña si el grupo tiene más de un botón (así no sale «Cobros y pagos › Cobros y pagos»)
export const showGroupTitle = (g) => g.items.length > 1

// Todo lo que se puede abrir, para el buscador «Ir a…»: área, grupo y botón (sin las listas de tableros)
export function searchEntries(areas, opts) {
  const out = []
  for (const a of areas) {
    if (a.id === 'home') { out.push({ area: 'home', group: null, item: 'home' }); continue }
    for (const g of visibleGroups(a.id, opts)) for (const it of g.items) if (!it.dash) out.push({ area: a.id, group: showGroupTitle(g) ? g.id : null, item: it })
  }
  return out
}

// Busca sin mayúsculas ni tildes, en el nombre de la pantalla y en el del área («iva» encuentra Liquidar IVA)
export const fold = (s) => String(s ?? '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
export function filterEntries(entries, query, text) {
  const words = fold(query).split(/\s+/).filter(Boolean)
  if (!words.length) return entries
  return entries.filter((e) => { const hay = fold(text(e)); return words.every((w) => hay.includes(w)) })
}

// El botón «+ Nuevo»: lo que se crea más a menudo, cada cosa en su pantalla (solo si se puede escribir)
export const NEW_ACTIONS = [
  { id: 'entry', screen: 'entry' }, { id: 'invoice', screen: 'invoices' },
  { id: 'partner', screen: 'partners' }, { id: 'payment', screen: 'payments' },
]
export const newActions = (allowed) => NEW_ACTIONS.filter((a) => allowed.has(a.screen))

// La barra de abajo del móvil: lo de cada día (el «+» y el «Menú» los pone la barra)
export const MOBILE_BAR = [{ id: 'home', screen: 'home' }, { id: 'journal', screen: 'journal' }, { id: 'reports', screen: 'balance' }]
