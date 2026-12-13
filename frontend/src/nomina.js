// v0.77.0 · NÓMINA I (ADR 0088): ayudas de pantalla del convenio, el recibo, las horas y el zoom. Quien calcula de verdad
// es la base de datos (0116: erp.payslip_calc, erp.run_payroll, erp.payroll_center_split, erp.personnel_drilldown);
// aquí solo se ordena lo que devuelve para enseñarlo de forma gráfica.
import { cents } from './assets'

const num = (v) => Number(v) || 0
const sum = (xs, f = (x) => x) => xs.reduce((a, x) => a + cents(f(x)), 0) / 100

// ¿Cuadra? (diferencia 0 al céntimo)
export const squares = (diff) => Math.abs(num(diff)) < 0.005

// Las líneas de una nómina (erp.payslip_lines) por bloque del recibo de salario:
//   devengos (lo que suma el bruto: earning + accrual), paga extra que se paga, deducciones del trabajador
//   (cuotas + IRPF), bases y aportación de la empresa. Con los totales de cada bloque.
export function receiptBlocks(lines) {
  const of = (...secs) => lines.filter((l) => secs.includes(l.section))
  const earnings = of('earning', 'accrual')
  const extraPaid = of('extra_paid')
  const deductions = of('employee', 'irpf')
  const bases = of('base')
  const employer = of('employer')
  const gross = sum(earnings, (l) => l.amount)
  const paid = sum(extraPaid, (l) => l.amount)
  const withheld = sum(deductions, (l) => l.amount)
  const ssEmployee = sum(of('employee'), (l) => l.amount)
  const irpf = sum(of('irpf'), (l) => l.amount)
  const accrual = sum(of('accrual'), (l) => l.amount)
  const ssEmployer = sum(employer, (l) => l.amount)
  return {
    earnings, extraPaid, deductions, bases, employer,
    gross, ssEmployee, irpf, ssEmployer,
    net: Math.round((gross - accrual + paid - withheld) * 100) / 100,
    cost: Math.round((gross + ssEmployer) * 100) / 100,
  }
}

// La barra «del coste de la empresa al neto»: cuatro tramos que suman el coste (neto + IRPF + SS del trabajador = bruto;
// + SS de la empresa = coste). Cada tramo con su % del coste, para dibujarlo a escala.
export function costFlow({ net, irpf, ssEmployee, ssEmployer }) {
  const parts = [
    { id: 'net', amount: num(net) },
    { id: 'irpf', amount: num(irpf) },
    { id: 'ssEmployee', amount: num(ssEmployee) },
    { id: 'ssEmployer', amount: num(ssEmployer) },
  ]
  const total = sum(parts, (p) => p.amount)
  return { total, gross: sum(parts.slice(0, 3), (p) => p.amount),
    parts: parts.map((p) => ({ ...p, pct: total > 0 ? (p.amount / total) * 100 : 0 })) }
}

// Lo que dice cada línea, para la explicación: «1.693,33 × 23,60 %», «6 h × 15,00 €», «2 trienios × 30,00 €»…
//   fmt: { m: dinero, q: cantidad, p: porcentaje }
export function lineFormula(l, { m, q, p, d }) {
  if (l.pct != null && l.base != null) return `${m(l.base)} × ${p(l.pct)}`
  if (l.concept === 'extra_prorata' || l.concept === 'extra_accrual') return `${m(l.base)} × ${q(l.qty)} / 12`
  if (l.qty != null && l.price != null) return `${q(l.qty)} × ${(l.unit === 'day' && d ? d : m)(l.price)}`   // v0.78.0 · «30 × 43,333»
  return ''
}

// Rejilla de horas: { [employee_id]: { [center_code]: { normal, extra, kind } } } desde las filas de erp.payroll_hours
export function hoursGrid(rows, centers) {
  const code = Object.fromEntries(centers.map((c) => [c.id, c.code]))
  const grid = {}
  for (const r of rows) {
    const c = r.center_code ?? code[r.center_id]
    if (!c) continue
    grid[r.employee_id] ??= {}
    grid[r.employee_id][c] = { normal: String(num(r.normal_hours) || ''), extra: String(num(r.extra_hours) || ''), kind: r.overtime_kind ?? 'ordinary' }
  }
  return grid
}

const hrs = (v) => num(String(v ?? '').replace(',', '.'))

// Totales de la rejilla: por empleado, por centro y en total (normales y extra)
export function hoursTotals(grid, employees, centers) {
  const byEmployee = {}, byCenter = {}
  let normal = 0, extra = 0
  for (const e of employees) {
    const row = grid[e.id] ?? {}
    let n = 0, x = 0
    for (const c of centers) {
      const cell = row[c.code]
      if (!cell) continue
      n += hrs(cell.normal); x += hrs(cell.extra)
      byCenter[c.code] = (byCenter[c.code] ?? 0) + hrs(cell.normal) + hrs(cell.extra)
    }
    byEmployee[e.id] = { normal: n, extra: x, total: n + x }
    normal += n; extra += x
  }
  return { byEmployee, byCenter, normal, extra, total: normal + extra }
}

// Las filas que se guardan (erp.save_payroll_hours): solo las celdas con horas
export function hoursRows(grid) {
  const out = []
  for (const [employee_id, row] of Object.entries(grid)) {
    for (const [center_code, cell] of Object.entries(row)) {
      const normal = hrs(cell.normal), extra = hrs(cell.extra)
      if (normal || extra) out.push({ employee_id, center_code, normal_hours: normal, extra_hours: extra, overtime_kind: cell.kind ?? 'ordinary' })
    }
  }
  return out
}

// Periodo del zoom: 'AAAA' (todo el año) o 'AAAA-MM' (un mes) → { from, to }
export function zoomPeriod(value) {
  const s = String(value ?? '')
  if (/^\d{4}$/.test(s)) return { from: `${s}-01-01`, to: `${s}-12-31` }
  const [y, mm] = s.slice(0, 7).split('-').map(Number)
  if (!y || !mm) return null
  const last = new Date(Date.UTC(y, mm, 0)).getUTCDate()
  return { from: `${y}-${String(mm).padStart(2, '0')}-01`, to: `${y}-${String(mm).padStart(2, '0')}-${String(last).padStart(2, '0')}` }
}

// Ancho de una barra (en %) frente al mayor de la lista; nunca 0 si hay importe (para que se vea)
export function barWidth(value, max) {
  const v = Math.abs(num(value)), m = Math.abs(num(max))
  if (!m || !v) return 0
  return Math.max(2, (v / m) * 100)
}

// Las migas de pan del zoom: PyG → cuenta → asiento → empleado → concepto (solo los niveles elegidos)
export function zoomCrumbs(path, { account, entry, employee, concept }) {
  const out = [{ level: 0, label: 'pyg' }]
  if (path.account) out.push({ level: 1, label: account })
  if (path.entry) out.push({ level: 2, label: entry })
  if (path.employee) out.push({ level: 3, label: employee })
  if (path.concept) out.push({ level: 4, label: concept })
  return out
}

// =====================================================================================================================
// v0.78.0 · NÓMINA II (ADR 0089): el recibo con la estructura del recibo de salarios, su leyenda y el IRPF paso a paso.
// Quien calcula sigue siendo la base de datos (0117: erp.irpf_calc, erp.payslip_calc); aquí solo se ordena para verlo.

// Código de cada concepto en el recibo (los pluses llevan el suyo del convenio)
const CODES = { salary: '001', base_salary: '001', seniority: '002', extra_prorata: '010', extra_accrual: '011', extra_paid: '012',
  overtime: '020', overtime_force_majeure: '021', irpf: '700' }
const SS_CODES = { common: '601', mei: '602', unemployment_indefinite: '603', unemployment_temporary: '603', training: '604',
  overtime: '605', overtime_force_majeure: '605', solidarity_1: '606', solidarity_2: '606', solidarity_3: '606',
  at_ep: '607', fogasa: '608' }
export const receiptCode = (l) => {
  if (l.section === 'employee' || l.section === 'employer') return SS_CODES[l.concept] ?? '6..'
  return CODES[l.concept] ?? String(l.concept ?? '')
}

// «Cuantía × precio» de una línea: 30 días × 43,333 (salario por días), 6 h × 15,00, 2 trienios × 30,00
//   fmt: { m: dinero, q: cantidad, d: precio por día con 3 decimales }
export function qtyPrice(l, { m, q, d }) {
  if (l.qty == null || l.price == null) return ''
  if (l.unit === 'day') return `${q(l.qty)} × ${d(l.price)}`
  return `${q(l.qty)} × ${m(l.price)}`
}

// Las marcas de cada concepto: salarial o no, si cotiza y si tributa (o está exento / no sujeto), y si es variable
export function conceptTags(l) {
  if (!['earning', 'accrual', 'extra_paid'].includes(l.section) || !l.salary_kind) return []
  const tags = [l.salary_kind === 'non_salary' ? 'non_salary' : 'salary', l.contributes === false ? 'no_contrib' : 'contrib',
    l.tax === 'exempt' ? 'exempt' : l.tax === 'not_subject' ? 'not_subject' : 'taxable']
  if (l.variable) tags.push('variable')
  return tags
}

// La aportación de la empresa en sus CUATRO apartados (siempre visibles, aunque estén a cero):
//   1. contingencias comunes (con el MEI) · 2. AT/EP y conceptos de recaudación conjunta (desempleo, formación, FOGASA)
//   3. horas extra · 4. cotización de solidaridad
const EMPLOYER_PARTS = [
  { id: 'cc', concepts: ['common', 'mei'] },
  { id: 'cp', concepts: ['at_ep', 'unemployment_indefinite', 'unemployment_temporary', 'training', 'fogasa'] },
  { id: 'overtime', concepts: ['overtime', 'overtime_force_majeure'] },
  { id: 'solidarity', concepts: ['solidarity_1', 'solidarity_2', 'solidarity_3'] },
]
export function employerParts(lines) {
  const emp = lines.filter((l) => l.section === 'employer')
  return EMPLOYER_PARTS.map((p) => {
    const items = emp.filter((l) => p.concepts.includes(l.concept))
    return { id: p.id, items, base: items[0]?.base ?? null, total: sum(items, (l) => l.amount) }
  })
}

// El pie del recibo: remuneración mensual + prorrata = base de contingencias comunes; base de AT y desempleo; base del
// IRPF; total devengado, total a deducir y líquido. Las cifras salen de las líneas y de la nómina guardada.
export function receiptFooter(slip, lines) {
  const of = (sec, c) => lines.find((l) => l.section === sec && l.concept === c)
  const prorata = num(of('earning', 'extra_prorata')?.amount ?? of('accrual', 'extra_accrual')?.amount)
  const cc = num(slip.cc_base ?? slip.ss_base)
  const earnings = lines.filter((l) => l.section === 'earning' || l.section === 'accrual')
  const deduct = sum(lines.filter((l) => l.section === 'employee' || l.section === 'irpf'), (l) => l.amount)
  return {
    remuneration: Math.round((cc - prorata) * 100) / 100, prorata, ccBase: cc, cpBase: num(slip.cp_base ?? slip.ss_base),
    irpfBase: num(slip.irpf_base ?? (num(slip.salary) + num(slip.extra_paid))),
    gross: sum(earnings, (l) => l.amount), deductions: deduct, net: num(slip.net),
  }
}

// Los bloques numerados del recibo («Explicar»), en el orden en que se leen. Cada uno tiene su frase en el i18n
// (nomi.legend.<id>) y en la impresión «recibo explicado» van en una segunda página.
export const RECEIPT_BLOCKS = ['header', 'worker', 'earnings', 'deductions', 'footer', 'net', 'employer', 'cost']
export const receiptLegend = (t) => RECEIPT_BLOCKS.map((id, i) => ({ n: i + 1, id, title: t(`nomi.legend.${id}.title`), text: t(`nomi.legend.${id}.text`) }))

// IRPF paso a paso (lo que devuelve erp.irpf_calc), como una escalera: cada peldaño con su importe y su signo
export function irpfSteps(c) {
  if (!c) return []
  return [
    { id: 'retrib', sign: '', amount: num(c.retrib) },
    { id: 'ss', sign: '−', amount: num(c.ss) },
    { id: 'net_income', sign: '=', amount: num(c.net_income) },
    { id: 'other_expenses', sign: '−', amount: num(c.other_expenses) },
    { id: 'reduction', sign: '−', amount: num(c.reduction) },
    { id: 'base', sign: '=', amount: num(c.base) },
  ]
}

// Las retribuciones del año en tres trozos: lo ya cobrado, este mes y lo que se prevé (para la barra apilada)
export function retribParts(c) {
  if (!c) return []
  const parts = [
    { id: 'accumulated', amount: num(c.accumulated?.gross) },
    { id: 'current', amount: num(c.current?.gross) },
    { id: 'forecast', amount: num(c.forecast?.gross) },
  ]
  const total = parts.reduce((a, p) => a + p.amount, 0)
  return parts.map((p) => ({ ...p, pct: total > 0 ? (p.amount / total) * 100 : 0 }))
}
