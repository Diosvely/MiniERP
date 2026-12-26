// v1.11.0 · INFORME USALI (ADR 0122): las mismas reglas que SQL (0147: erp.usali_line_of y erp.usali_section) como funciones puras, para
// Vitest, y lo que la pantalla y el Excel comparten: diferencias, si son buenas o malas, y las filas de la hoja.
// El término en inglés de cada línea: en español sale debajo, en letra pequeña. La edición está pendiente de validar con el manual.
export const TERMS = {
  revenue: 'Total Operating Revenue', rooms: 'Rooms', food_beverage: 'Food & Beverage', other_operated: 'Other Operated Departments', misc_income: 'Miscellaneous Income', departmental: 'Total Departmental Profit',
  admin_general: 'Administrative & General (A&G)', info_telecom: 'Information & Telecommunications Systems (I&TS)', sales_marketing: 'Sales & Marketing (S&M)', property_maintenance: 'Property Operation & Maintenance (POM)', utilities: 'Utilities',
  gop: 'Gross Operating Profit', management_fees: 'Management Fees', non_operating: 'Non-Operating Expenses', ebitda: 'EBITDA', reserve: 'Replacement Reserve', ebitda_after: 'EBITDA less Replacement Reserve',
  depreciation: 'Depreciation', interest: 'Interest', income_tax: 'Income Tax', result: 'Net Income',
}
// Las líneas a las que se puede mover una cuenta a mano
export const LINES = ['rooms', 'food_beverage', 'other_operated', 'misc_income', 'admin_general', 'info_telecom', 'sales_marketing', 'property_maintenance', 'utilities', 'management_fees', 'non_operating', 'depreciation', 'interest', 'income_tax']
export const SECTIONS = ['labor', 'cogs', 'other']
const SELLS = ['food_beverage', 'other_operated']

export function lineOf(account, kind = null, line = null) {
  const a = String(account)
  if (/^(68|69[012]|79[012])/.test(a)) return 'depreciation'
  if (/^(66|76|69[6789]|79[6789])/.test(a)) return 'interest'
  if (/^63[038]/.test(a)) return 'income_tax'
  if (line) return line
  if (kind === 'operating') return 'other_operated'
  if (kind === 'undistributed') return 'admin_general'
  if (a.startsWith('75')) return 'misc_income'
  return kind === 'below_gop' || /^(621|625|631|634|639|67|77)/.test(a) ? 'non_operating' : 'unassigned'
}

export function sectionOf(account, line) {
  const a = String(account)
  if (a.startsWith('7')) return 'revenue'
  if (a.startsWith('64')) return 'labor'
  return /^6[01]/.test(a) && SELLS.includes(line) ? 'cogs' : 'other'
}

const round = (v) => { const r = Math.round((Math.abs(v) + 1e-9) * 100) / 100; return r === 0 ? 0 : v < 0 ? -r : r }
// El % de una línea sobre su base (los ingresos del departamento o los totales); sin ingresos no hay %
export const pctOf = (value, base) => (Number(base) > 0 ? round(100 * Number(value) / Number(base)) : null)
// Real menos presupuesto
export const diff = (values, real, budget) => (values?.[real] == null || values?.[budget] == null ? null : round(Number(values[real]) - Number(values[budget])))
// ¿Es buena la diferencia? En un gasto, gastar más es malo. null: no hay diferencia
export const tone = (d, better = 'up') => (!d ? null : (d > 0) === (better === 'up') ? 'good' : 'bad')

// Los grupos de columnas que se enseñan: el mes, el acumulado y, si hay datos, el año anterior
export function groups(columns) {
  const has = (c) => columns.includes(c)
  return [
    { id: 'month', cols: has('mb') ? ['m', 'mb', 'dm'] : ['m'] },
    { id: 'ytd', cols: has('yb') ? ['ytd', 'yb', 'dy'] : ['ytd'] },
    ...(has('yp') ? [{ id: 'previous', cols: ['mp', 'yp'] }] : []),
  ]
}
const PAIR = { dm: ['m', 'mb'], dy: ['ytd', 'yb'] }
export const valueAt = (row, col) => (PAIR[col] ? diff(row.values, ...PAIR[col]) : row.values?.[col] ?? null)

// El anexo, en filas: cada bloque con sus cuentas, su total y, al final, el resultado
export function scheduleRows(s) {
  return [
    ...s.sections.flatMap((x) => [
      ...x.lines.map((l) => ({ ...l, kind: 'line', section: x.code, better: x.code === 'revenue' ? 'up' : 'down' })),
      { code: x.code, kind: 'total', values: x.values, pct: x.pct, better: x.code === 'revenue' ? 'up' : 'down' }]),
    { code: 'result', kind: 'total', values: s.result.values, pct: s.result.pct, better: 'up' },
  ]
}

// La hoja de Excel: por cada columna, el importe y su % (como fracción: Excel le pone el formato)
export function sheet(columns, rows, head, label) {
  const cols = groups(columns).flatMap((g) => g.cols)
  return {
    columns: [{ header: head('line'), key: 'label', type: 'text', width: 46 },
      ...cols.flatMap((c) => [{ header: head(c), key: c, type: 'money', width: 16 }, ...(PAIR[c] ? [] : [{ header: `${head(c)} %`, key: `${c}_pct`, type: 'pct', width: 10 }])])],
    rows: rows.map((r) => ({ label: label(r), ...Object.fromEntries(cols.flatMap((c) => [[c, valueAt(r, c)], ...(PAIR[c] || r.pct?.[c] == null ? [] : [[`${c}_pct`, Math.round(Number(r.pct[c]) * 100) / 10000]])])) })),
  }
}
