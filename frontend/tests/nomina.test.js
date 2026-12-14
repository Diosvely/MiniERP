// v0.77.0 · Nómina I (ADR 0088): las ayudas de pantalla del recibo, las horas y el zoom (src/nomina.js)
import { describe, expect, it } from 'vitest'
import { RECEIPT_BLOCKS, barWidth, conceptTags, costFlow, employerParts, hoursGrid, hoursRows, hoursTotals, irpfSteps, lineFormula, qtyPrice,
  receiptBlocks, receiptCode, receiptFooter, receiptLegend, retribParts, squares, zoomPeriod } from '../src/nomina'
import es from '../src/i18n/es'
import en from '../src/i18n/en'

// La nómina de Marta en abril de 2026 (caso Salsas Laurisilva), tal como la guarda erp.run_payroll
// v0.78.0: AT/EP 1,95 % (AF-84) e IRPF calculado y regularizado (9,60 %)
const marta = [
  { section: 'earning', concept: 'base_salary', amount: 1400 },
  { section: 'earning', concept: 'TRANSP', name: 'Plus de transporte', amount: 60 },
  { section: 'earning', concept: 'extra_prorata', qty: 2, base: 1400, amount: 233.33 },
  { section: 'earning', concept: 'overtime', qty: 6, price: 15, amount: 90 },
  { section: 'base', concept: 'cc_base', amount: 1693.33 },
  { section: 'base', concept: 'cp_base', amount: 1783.33 },
  { section: 'employee', concept: 'common', base: 1693.33, pct: 4.7, amount: 79.59 },
  { section: 'employee', concept: 'unemployment_indefinite', base: 1783.33, pct: 1.55, amount: 27.64 },
  { section: 'employee', concept: 'training', base: 1783.33, pct: 0.1, amount: 1.78 },
  { section: 'employee', concept: 'mei', base: 1693.33, pct: 0.15, amount: 2.54 },
  { section: 'employee', concept: 'overtime', base: 90, pct: 4.7, amount: 4.23 },
  { section: 'irpf', concept: 'irpf', base: 1783.33, pct: 9.6, amount: 171.2 },
  ...[399.63, 98.08, 3.57, 10.7, 12.7, 34.77, 21.24].map((amount, i) => ({ section: 'employer', concept: `c${i}`, amount })),
]

describe('el recibo de salario', () => {
  it('suma los bloques como el diseño: bruto, deducciones, neto y coste', () => {
    const b = receiptBlocks(marta)
    expect(b.gross).toBe(1783.33)
    expect(b.ssEmployee).toBe(115.78)
    expect(b.irpf).toBe(171.2)
    expect(b.net).toBe(1496.35)
    expect(b.ssEmployer).toBe(580.69)
    expect(b.cost).toBe(2364.02)
    expect(b.bases.map((l) => l.concept)).toEqual(['cc_base', 'cp_base'])
  })
  it('la barra del coste al neto suma el coste y el bruto bajo la llave', () => {
    const f = costFlow({ net: 1496.35, irpf: 171.2, ssEmployee: 115.78, ssEmployer: 580.69 })
    expect(f.total).toBe(2364.02)
    expect(f.gross).toBe(1783.33)
    expect(f.parts.reduce((a, p) => a + p.pct, 0)).toBeCloseTo(100, 6)
  })
  it('v0.79.1: todos los tramos enseñan su importe, también los estrechos (caso de Lucía)', () => {
    const f = costFlow({ net: 1534.57, irpf: 135.97, ssEmployee: 116.13, ssEmployer: 574.41 })
    const by = Object.fromEntries(f.parts.map((p) => [p.id, p]))
    // antes solo se pintaban los tramos de más del 9 %: el IRPF (6 %) y la SS del trabajador (5 %) quedaban sin cifra
    expect(f.parts.every((p) => p.inside || !p.hidden)).toBe(true)
    expect([by.net.inside, by.ssEmployer.inside]).toEqual([true, true])
    expect([by.irpf.inside, by.ssEmployee.inside]).toEqual([false, false])
    // los dos estrechos van seguidos: uno hacia la izquierda y otro hacia la derecha, para no pisarse
    expect([by.irpf.row, by.ssEmployee.row]).toEqual([0, 0])
    expect([by.irpf.align, by.ssEmployee.align]).toEqual(['end', 'start'])
    // cada etiqueta apunta al centro de su tramo
    expect(by.irpf.center).toBeCloseTo(by.net.pct + by.irpf.pct / 2, 6)
  })
  it('v0.79.1: un tramo estrecho en el borde se alinea al borde y uno en 0 no se pinta', () => {
    const f = costFlow({ net: 10, irpf: 0, ssEmployee: 5, ssEmployer: 985 })
    const by = Object.fromEntries(f.parts.map((p) => [p.id, p]))
    expect(by.net.align).toBe('start')
    expect(by.irpf.hidden).toBe(true)
    // el neto ya va hacia la derecha desde el borde: la SS del trabajador, pegada, baja a la segunda altura
    expect(by.ssEmployee.row).toBe(1)
  })
  it('explica cada línea con su cálculo', () => {
    const fmt = { m: (v) => Number(v).toFixed(2), q: (v) => String(v), p: (v) => `${Number(v).toFixed(2)} %` }
    expect(lineFormula(marta[6], fmt)).toBe('1693.33 × 4.70 %')
    expect(lineFormula(marta[3], fmt)).toBe('6 × 15.00')
    expect(lineFormula(marta[2], fmt)).toBe('1400.00 × 2 / 12')
    expect(lineFormula(marta[0], fmt)).toBe('')
  })
})

describe('la rejilla de horas', () => {
  const centers = [{ id: 'a', code: '01' }, { id: 'b', code: '02' }]
  const emps = [{ id: 'sara' }, { id: 'marta' }]
  const grid = hoursGrid([
    { employee_id: 'sara', center_id: 'a', normal_hours: 80, extra_hours: 0 },
    { employee_id: 'sara', center_id: 'b', normal_hours: 80, extra_hours: 0 },
    { employee_id: 'marta', center_id: 'b', normal_hours: 160, extra_hours: 6 },
  ], centers)
  it('totales por empleado, por centro y en total', () => {
    const tt = hoursTotals(grid, emps, centers)
    expect(tt.byEmployee.sara.total).toBe(160)
    expect(tt.byEmployee.marta).toEqual({ normal: 160, extra: 6, total: 166 })
    expect(tt.byCenter).toEqual({ '01': 80, '02': 246 })
    expect(tt.total).toBe(326)
  })
  it('solo se guardan las casillas con horas (con coma decimal)', () => {
    const g = { ...grid, luis: { '01': { normal: '7,5', extra: '' }, '02': { normal: '', extra: '' } } }
    const rows = hoursRows(g)
    expect(rows).toHaveLength(4)
    expect(rows.find((r) => r.employee_id === 'luis')).toEqual({ employee_id: 'luis', center_code: '01', normal_hours: 7.5, extra_hours: 0, overtime_kind: 'ordinary' })
  })
})

describe('el zoom', () => {
  it('periodo de un mes o de todo el año', () => {
    expect(zoomPeriod('2026-04')).toEqual({ from: '2026-04-01', to: '2026-04-30' })
    expect(zoomPeriod('2026-02')).toEqual({ from: '2026-02-01', to: '2026-02-28' })
    expect(zoomPeriod('2026')).toEqual({ from: '2026-01-01', to: '2026-12-31' })
    expect(zoomPeriod('')).toBeNull()
  })
  it('cuadra al céntimo y las barras se ven siempre', () => {
    expect(squares(0)).toBe(true)
    expect(squares(0.004)).toBe(true)
    expect(squares(0.01)).toBe(false)
    expect(barWidth(10565, 14102.65)).toBeCloseTo(74.9, 1)
    expect(barWidth(1, 100000)).toBe(2)
    expect(barWidth(0, 100)).toBe(0)
  })
})

// v0.78.0 · Nómina II (ADR 0089): el recibo con la estructura oficial, su leyenda y el IRPF paso a paso
describe('el recibo explicado (v0.78.0)', () => {
  const fmt = { m: (v) => Number(v).toFixed(2), q: (v) => String(v), p: (v) => `${Number(v).toFixed(2)} %`, d: (v) => Number(v).toFixed(3) }
  it('cada bloque del recibo tiene su título y su frase, en español y en inglés', () => {
    expect(RECEIPT_BLOCKS).toHaveLength(8)
    for (const dict of [es, en]) {
      for (const id of RECEIPT_BLOCKS) {
        expect(dict.nomi.legend[id]?.title, id).toBeTruthy()
        expect(dict.nomi.legend[id]?.text?.length, id).toBeGreaterThan(20)
      }
    }
    const t = (k) => k.split('.').reduce((o, x) => o?.[x], es) ?? k
    const legend = receiptLegend(t)
    expect(legend.map((b) => b.n)).toEqual([1, 2, 3, 4, 5, 6, 7, 8])
    expect(legend.every((b) => b.text && !b.text.startsWith('nomi.'))).toBe(true)
  })
  it('el salario por días se lee «30 × precio» y el importe del mes es el mismo', () => {
    const luis = { section: 'earning', concept: 'base_salary', unit: 'day', qty: 30, price: 43.333, amount: 1300 }
    expect(qtyPrice(luis, fmt)).toBe('30 × 43.333')
    expect(lineFormula(luis, fmt)).toBe('30 × 43.333')
    expect(qtyPrice({ ...luis, price: 46.667, amount: 1400 }, fmt)).toBe('30 × 46.667')
    expect(qtyPrice(marta[3], fmt)).toBe('6 × 15.00')
    expect(qtyPrice(marta[0], fmt)).toBe('')
  })
  it('códigos y marcas de cada concepto', () => {
    expect(receiptCode(marta[0])).toBe('001')
    expect(receiptCode(marta[1])).toBe('TRANSP')
    expect(receiptCode(marta[6])).toBe('601')
    expect(receiptCode({ section: 'employer', concept: 'at_ep' })).toBe('607')   // regresion: salia «6..»
    expect(receiptCode({ section: 'employer', concept: 'fogasa' })).toBe('608')
    expect(conceptTags({ section: 'earning', salary_kind: 'salary', contributes: true, tax: 'taxable', variable: true })).toEqual(['salary', 'contrib', 'taxable', 'variable'])
    expect(conceptTags({ section: 'earning', salary_kind: 'non_salary', contributes: true, tax: 'exempt' })).toEqual(['non_salary', 'contrib', 'exempt'])
    expect(conceptTags(marta[6])).toEqual([])
  })
  it('la aportación de la empresa en sus cuatro apartados, siempre visibles', () => {
    const lines = [
      { section: 'employer', concept: 'common', base: 1693.33, amount: 399.63 }, { section: 'employer', concept: 'mei', base: 1693.33, amount: 12.7 },
      { section: 'employer', concept: 'unemployment_indefinite', base: 1783.33, amount: 98.08 }, { section: 'employer', concept: 'fogasa', amount: 3.57 },
      { section: 'employer', concept: 'training', amount: 10.7 }, { section: 'employer', concept: 'at_ep', amount: 34.77 },
      { section: 'employer', concept: 'overtime', base: 90, amount: 21.24 },
    ]
    const parts = employerParts(lines)
    expect(parts.map((p) => p.id)).toEqual(['cc', 'cp', 'overtime', 'solidarity'])
    expect(parts.map((p) => p.total)).toEqual([412.33, 147.12, 21.24, 0])
    expect(parts[3].items).toEqual([])
  })
  it('el pie: remuneración + prorrata = base de comunes; base del IRPF; líquido', () => {
    const f = receiptFooter({ cc_base: 1693.33, cp_base: 1783.33, irpf_base: 1783.33, net: 1496.35 }, marta)
    expect(f.prorata).toBe(233.33)
    expect(f.remuneration).toBe(1460)
    expect(f.ccBase).toBe(1693.33)
    expect(f.irpfBase).toBe(1783.33)
    expect(f.gross).toBe(1783.33)
    expect(f.deductions).toBe(286.98)
  })
  it('el IRPF de Marta, peldaño a peldaño (abril, con la regularización)', () => {
    const c = { retrib: 20409.96, ss: 1326.55, net_income: 19083.41, other_expenses: 2000, reduction: 757.07, base: 16326.34,
      accumulated: { gross: 5079.99 }, current: { gross: 1783.33 }, forecast: { gross: 13546.64 } }
    const steps = irpfSteps(c)
    expect(steps.map((s) => s.id)).toEqual(['retrib', 'ss', 'net_income', 'other_expenses', 'reduction', 'base'])
    expect(steps[0].amount - steps[1].amount).toBeCloseTo(steps[2].amount, 2)
    expect(steps[2].amount - steps[3].amount - steps[4].amount).toBeCloseTo(steps[5].amount, 2)
    const parts = retribParts(c)
    expect(parts.reduce((a, p) => a + p.amount, 0)).toBeCloseTo(20409.96, 2)
    expect(parts.reduce((a, p) => a + p.pct, 0)).toBeCloseTo(100, 6)
  })
})
