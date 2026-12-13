// v0.77.0 · Nómina I (ADR 0088): las ayudas de pantalla del recibo, las horas y el zoom (src/nomina.js)
import { describe, expect, it } from 'vitest'
import { barWidth, costFlow, hoursGrid, hoursRows, hoursTotals, lineFormula, receiptBlocks, squares, zoomPeriod } from '../src/nomina'

// La nómina de Marta en abril de 2026 (caso Salsas Laurisilva), tal como la guarda erp.run_payroll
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
  { section: 'irpf', concept: 'irpf', base: 1783.33, pct: 10, amount: 178.33 },
  ...[399.63, 98.08, 3.57, 10.7, 12.7, 53.5, 21.24].map((amount, i) => ({ section: 'employer', concept: `c${i}`, amount })),
]

describe('el recibo de salario', () => {
  it('suma los bloques como el diseño: bruto, deducciones, neto y coste', () => {
    const b = receiptBlocks(marta)
    expect(b.gross).toBe(1783.33)
    expect(b.ssEmployee).toBe(115.78)
    expect(b.irpf).toBe(178.33)
    expect(b.net).toBe(1489.22)
    expect(b.ssEmployer).toBe(599.42)
    expect(b.cost).toBe(2382.75)
    expect(b.bases.map((l) => l.concept)).toEqual(['cc_base', 'cp_base'])
  })
  it('la barra del coste al neto suma el coste y el bruto bajo la llave', () => {
    const f = costFlow({ net: 1489.22, irpf: 178.33, ssEmployee: 115.78, ssEmployer: 599.42 })
    expect(f.total).toBe(2382.75)
    expect(f.gross).toBe(1783.33)
    expect(f.parts.reduce((a, p) => a + p.pct, 0)).toBeCloseTo(100, 6)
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
