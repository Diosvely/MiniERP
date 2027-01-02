// INMOVILIZADO (v0.35.0): cálculos de la pantalla. Quien decide y contabiliza es la base de datos (0041); aquí solo se
// prepara lo que se le envía y se enseña antes: el % anual, el aviso fiscal y la vista previa de la amortización.

const cents = (v) => Math.round((parseFloat(String(v ?? '').replace(',', '.')) || 0) * 100)
export { cents }

// % anual de una vida útil en meses (48 meses → 25 %)
export const annualPct = (months) => (Number(months) > 0 ? Math.round(120000 / Number(months)) / 100 : 0)

// Avisos fiscales (art. 12.1.a LIS): coeficiente por encima del máximo o vida por encima del período máximo
//   cls: fila de depreciation_classes { max_pct, max_years } · months: vida útil contable
export function taxWarnings(cls, months) {
  if (!cls || !(Number(months) > 0)) return []
  const out = []
  const rate = annualPct(months)
  if (rate > Number(cls.max_pct)) out.push({ code: 'above_tax_max', rate, max: Number(cls.max_pct) })
  if (Number(months) > Number(cls.max_years) * 12) out.push({ code: 'below_tax_min', years: Math.round(Number(months) / 1.2) / 10, maxYears: Number(cls.max_years) })
  return out
}

// Fechas ISO sin husos horarios (yyyy-mm-dd)
const parse = (iso) => { const [y, m, d] = String(iso).slice(0, 10).split('-').map(Number); return { y, m, d } }
const iso = (y, m, d) => `${y}-${String(m).padStart(2, '0')}-${String(d).padStart(2, '0')}`
const daysIn = (y, m) => new Date(Date.UTC(y, m, 0)).getUTCDate()
// Sumar meses como PostgreSQL: el día se queda en el último del mes si no existe (31/01 + 1 mes = 28/02)
export function addMonths(isoDate, n) {
  const { y, m, d } = parse(isoDate)
  const t = y * 12 + (m - 1) + n
  const ny = Math.floor(t / 12), nm = (t % 12) + 1
  return iso(ny, nm, Math.min(d, daysIn(ny, nm)))
}
const dayNo = (isoDate) => { const { y, m, d } = parse(isoDate); return Date.UTC(y, m - 1, d) / 86400000 }
const nextDay = (isoDate) => { const dt = new Date((dayNo(isoDate) + 1) * 86400000); return dt.toISOString().slice(0, 10) }

// Amortización acumulada a una fecha: lineal por meses, el primer mes por días (la misma regla que
// erp.asset_accumulated_at). Para la vista previa: lo que cuenta es lo que calcula la base de datos.
export function accumulatedAt(cost, residual, months, start, date) {
  if (!start || !date || date < start || !(Number(months) > 0)) return 0
  const base = cents(cost) - cents(residual)
  const d1 = nextDay(date)
  let full = 0
  while (addMonths(start, full + 1) <= d1) full++
  const from = addMonths(start, full), to = addMonths(start, full + 1)
  const fraction = full + (dayNo(d1) - dayNo(from)) / (dayNo(to) - dayNo(from))
  return Math.min(base, Math.round(base * fraction / Number(months))) / 100
}

// Último día del mes de una fecha (la amortización se suele contabilizar a fin de mes)
export function endOfMonth(isoDate) {
  const { y, m } = parse(isoDate)
  return iso(y, m, daysIn(y, m))
}

// Cuentas de activo amortizable: 20x / 21x / 22x salvo los terrenos (210, 220)
export const isAssetAccount = (no) => /^2[012]/.test(String(no ?? '')) && !/^2[12]0/.test(String(no))

// Líneas de facturas que pueden ser un activo
//   purchase: las de facturas recibidas a una cuenta 2x con coste sin ficha (alta)
//   sale: las de facturas emitidas a la cuenta del activo que aún no se han usado en una baja (venta)
//   lines: invoice_lines { invoice_id, line_no, amount, sign, gl_account_id } · accounts: { id, account_no, name }
//   invoices: v_invoices
// 0162: el impuesto que no se deduce es parte del coste del activo (PGC, NRV 12.ª)
export function withCosts(lines, costs) {
  const nd = new Map(costs.map((c) => [`${c.invoice_id}/${c.line_no}`, Number(c.nondeductible)]))
  return lines.map((l) => ({ ...l, nondeductible: nd.get(`${l.invoice_id}/${l.line_no}`) ?? 0 }))
}

// v1.21.10 · lo que queda de cada línea: menos lo abonado y, en una compra, menos el coste de las fichas que ya salieron de ella.
//   links: [{ invoice_id, line_no, cost }] (fichas dadas de alta, o ventas ya usadas en una baja: sin cost) · credits: { rectificativa: factura que corrige }
export function invoiceAssetLines(lines, accounts, invoices, type, links = [], accountNo = null, credits = new Map()) {
  const acc = new Map(accounts.map((a) => [a.id, a]))
  const inv = new Map(invoices.filter((i) => i.invoice_type === type && i.document_kind === 'invoice').map((i) => [i.id, i]))
  const signed = (l) => cents(l.amount) * Number(l.sign ?? 1)
  const own = (l) => lines.filter((x) => x.invoice_id === l.invoice_id && x.gl_account_id === l.gl_account_id && !x.advance_invoice_id).length === 1
  const creditsOf = (l) => lines.filter((x) => credits.get(x.invoice_id) === l.invoice_id && x.gl_account_id === l.gl_account_id
    && (x.corrected_line_no === l.line_no || (x.corrected_line_no == null && own(l))))
  const linked = (l) => links.filter((x) => x.invoice_id === l.invoice_id && (x.line_no === l.line_no || (x.line_no == null && own(l))))
  return lines
    .filter((l) => !l.advance_invoice_id)
    .map((l) => ({ l, a: acc.get(l.gl_account_id), i: inv.get(l.invoice_id) }))
    .filter(({ l, a, i }) => a && i && isAssetAccount(a.account_no) && (!accountNo || a.account_no === accountNo) && !linked(l).some((x) => x.cost === undefined))
    .map(({ l, a, i }) => {
      const back = creditsOf(l)
      const nd = cents(l.nondeductible) + back.reduce((s, x) => s + cents(x.nondeductible), 0)
      const amount = signed(l) + back.reduce((s, x) => s + signed(x), 0)
      const cost = amount + nd - linked(l).reduce((s, x) => s + cents(x.cost), 0)
      return { a, i, nd, amount, cost, line_no: l.line_no, description: l.description ?? i.description }
    })
    .filter((x) => x.cost > 0)
    .map(({ a, i, nd, amount, cost, line_no, description }) => ({ key: `${i.id}/${line_no}`, invoice_id: i.id, line_no, invoice_no: i.external_document_no || i.invoice_no,
                             partner_name: i.partner_name, date: i.invoice_date, account_no: a.account_no, account_name: a.name,
                             amount: amount / 100, cost: cost / 100, nondeductible: nd / 100, description }))
    .sort((x, y) => (x.date < y.date ? 1 : x.date > y.date ? -1 : x.key.localeCompare(y.key)))
}

// Clases fiscales: primero las del grupo del PGC de la cuenta elegida (217 → equipos informáticos)
export function classesFor(classes, accountNo) {
  const p = String(accountNo ?? '').slice(0, 3)
  return classes.toSorted((a, b) => (b.pgc_prefix === p) - (a.pgc_prefix === p) || a.sort - b.sort)
}

// Totales de la lista: coste, amortización acumulada y valor neto contable de los activos en uso
export function assetTotals(assets) {
  const live = assets.filter((a) => a.status === 'active')
  const sum = (k) => live.reduce((s, a) => s + cents(a[k]), 0) / 100
  return { count: live.length, cost: sum('cost'), accumulated: sum('accumulated'), net: sum('net_book_value') }
}

// v1.21.10 · rectificativa: los bienes de la factura en esa cuenta (credit_asset_options) y lo que se manda al elegir uno.
// Con un solo bien no se pregunta: la base de datos ya sabe cuál es
export const creditChoices = (rows, accountNo) => rows.filter((r) => r.account_no === String(accountNo ?? '').trim())
  .map((r) => ({ ...r, key: `${r.line_no ?? ''}/${r.asset_id ?? ''}` }))
export function creditTarget(choices, key) {
  const c = choices.length > 1 ? choices.find((x) => x.key === key) : null
  return c ? { corrected_line_no: c.line_no, credited_asset: c.asset_id } : {}
}
