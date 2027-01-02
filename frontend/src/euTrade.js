// v1.21.8 · OPERACIONES CON LA UNIÓN EUROPEA (ADR 0139). Las mismas reglas que la 0163: aquí solo sirven para avisar antes de registrar.

// La forma del NIF-IVA de cada país. No es una consulta al censo VIES (erp.valid_eu_vat)
export const EU_VAT = ['ATU\\d{8}', 'BE[01]\\d{9}', 'BG\\d{9,10}', 'CY\\d{8}[A-Z]', 'CZ\\d{8,10}', 'DE\\d{9}', 'DK\\d{8}', 'EE\\d{9}', 'EL\\d{9}',
  'FI\\d{8}', 'FR[A-Z0-9]{2}\\d{9}', 'HR\\d{11}', 'HU\\d{8}', 'IE\\d[A-Z0-9+*]\\d{5}[A-Z]{1,2}', 'IT\\d{11}', 'LT(\\d{9}|\\d{12})',
  'LU\\d{8}', 'LV\\d{11}', 'MT\\d{8}', 'NL\\d{9}B\\d{2}', 'PL\\d{10}', 'PT\\d{9}', 'RO\\d{2,10}', 'SE\\d{12}', 'SI\\d{8}', 'SK\\d{10}',
  'XI(\\d{9}|\\d{12}|GD\\d{3}|HA\\d{3})']
const EU_VAT_RE = new RegExp(`^(${EU_VAT.join('|')})$`)
export const validEuVat = (v) => EU_VAT_RE.test(String(v ?? '').replace(/[^A-Za-z0-9+*]/g, '').toUpperCase())

// ¿Bienes o servicios? Por la cuenta. null: descuentos y devoluciones, que siguen a lo que corrigen (erp.eu_nature)
export function euNature(type, account, advanceFor = null) {
  const a = String(account ?? '').trim()
  if (/^(438|407|239|209)/.test(a)) return advanceFor ?? (a.startsWith('209') ? 'services' : 'goods')
  if (/^(606|608|609|706|708|709)/.test(a)) return null
  return (type === 'sale' ? /^(705|75|20)/ : /^(607|62|20)/).test(a) ? 'services' : 'goods'
}
export const isEu = (category) => category === 'intra_eu' || category === 'intra_eu_acquisition'

// Cuándo se declara una entrega de bienes: el día 15 del mes siguiente al envío, o la fecha de la factura si es anterior (erp.eu_supply_date)
export function euSupplyDate(operation, invoice) {
  const [y, m] = operation.split('-').map(Number)
  const limit = new Date(Date.UTC(y, m, 15)).toISOString().slice(0, 10)
  return invoice < limit ? invoice : limit
}

// Qué avisar en una factura con operaciones de la UE. lines: [{ account, category, advanceFor }]
export function euNotices({ type, credit, advance, vat, lines }) {
  const eu = lines.filter((l) => isEu(l.category) && l.account)
  if (!eu.length) return []
  const goods = eu.some((l) => euNature(type, l.account, l.advanceFor) === 'goods'), out = []
  if (!validEuVat(vat)) out.push(type === 'sale' && goods && !credit ? 'block' : 'vat')
  if (type === 'sale' && goods && !credit && !advance) out.push('transport')
  if (advance && goods && !credit) out.push(type === 'sale' ? 'advanceSale' : 'advancePurchase')
  return out
}

// La inversión del sujeto pasivo que se propone en Canarias vale para servicios. La mercancía de fuera se importa por la aduana
export const importedGoods = (account) => /^(60[0-689]|2[1-3]|407)/.test(String(account ?? '').trim())
export function proposedFor(line, proposal) {
  if (!proposal || line.advance_invoice_id || !String(line.account_no ?? '').trim()) return line.tax_code
  if (importedGoods(line.account_no)) return line.tax_code === proposal ? '' : line.tax_code
  return line.tax_code || proposal
}

// Los periodos del 349 (erp.form_349_periods): '1T', '04' o '01-02'
export function periodName(period, language) {
  if (/T$/.test(period)) return language === 'en' ? `Q${period[0]}` : period
  const month = (m) => new Date(Date.UTC(2026, Number(m) - 1, 1)).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'long', timeZone: 'UTC' })
  return period.split('-').map(month).join(language === 'en' ? ' and ' : ' y ')
}
export function correctedName(text, language) {
  const [period, year] = String(text ?? '').split(' ')
  return period ? `${periodName(period, language)} ${year}` : ''
}
// El periodo elegido, o el primero del trimestre de trabajo
export const choosePeriod = (periods, chosen, quarter) => periods.find((p) => p.period === chosen) ?? periods.find((p) => p.quarter === Number(quarter)) ?? periods[0] ?? null
