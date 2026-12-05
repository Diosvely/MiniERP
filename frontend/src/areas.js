// v0.63.0 · INTERFAZ POR ÁREAS (ADR 0072): las pestañas de arriba (una por área) y la cinta de debajo, con las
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
  { id: 'accounting', groups: [
    { id: 'record', items: ['entries'] },
    { id: 'consult', items: ['journal', 'reports', 'accounts'] },
    { id: 'close', items: ['adjustments', 'closing', { to: 'balance' }, { to: 'pyg' }] },
  ] },
  { id: 'billing', groups: [
    { id: 'documents', items: ['invoices'] },
    { id: 'partners', items: ['partners'] },
  ] },
  { id: 'treasury', groups: [
    { id: 'collect', items: ['payments'] },
    { id: 'cash', items: ['treasury', 'treasury/forecast', 'treasury/reconcile'] },
    { id: 'bills', items: ['treasury/bills', 'treasury/remittances'] },   // v0.64.0 · cartera de efectos
  ] },
  { id: 'taxes', groups: [
    { id: 'vat', items: ['settlement', 'forms', 'prorata'] },
    { id: 'withholding', items: ['withholdings'] },
    { id: 'corporate', items: ['corporate_tax'] },
    { id: 'taxSetup', items: ['taxes'] },
  ] },
  { id: 'business', groups: [
    { id: 'assets', items: ['assets'] },
    { id: 'people', items: ['payroll'] },
    { id: 'funding', items: ['financing', 'grants'] },
    { id: 'company', items: ['equity'] },
  ] },
  { id: 'reports', groups: [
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
