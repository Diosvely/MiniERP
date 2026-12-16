// v0.79.0 · Nómina III (ADR 0090): el comparador de causas, el recibo de saldo y finiquito y sus textos «Explicar»
import { describe, expect, it } from 'vitest'
import { AGREED_CAUSES, CAUSES, FINIQUITO_BLOCKS, agreedToSend, compareCauses, finiquitoBlocks, finiquitoLegend, settlementParts, terminationSteps } from '../src/nomina'
import es from '../src/i18n/es'
import en from '../src/i18n/en'

// Luis, despido objetivo el 31-05-2026 (caso Salsas Laurisilva), tal como lo devuelve erp.termination_calc (lo esencial)
const luis = {
  name: 'Luis', gross: 4358.28, ss_employee: 137.46, irpf: 0, net: 4220.82,
  month: { salary: 1576.67 }, holidays: { amount: 537.77 }, extras: { pending: 0, prorated: true },
  indemnity: { paid: 2243.84, legal: 2243.84, exempt: 2243.84, taxable: 0, no_contribution: 2243.84 },
}
// erp.termination_compare de Luis el mismo día (las cuatro causas)
const cmp = { name: 'Luis', causes: [
  { cause: 'resignation', settlement: 2114.44, finiquito: 2114.44, indemnity: 0, exempt: 0, taxable: 0, no_contribution: 0, days_per_year: 0, net: 1976.98 },
  { cause: 'temporary_end', settlement: 3460.74, finiquito: 2114.44, indemnity: 1346.30, exempt: 0, taxable: 1346.30, no_contribution: 1346.30, days_per_year: 12, net: 3323.28, hypothetical: true },
  { cause: 'objective', settlement: 4358.28, finiquito: 2114.44, indemnity: 2243.84, exempt: 2243.84, taxable: 0, no_contribution: 2243.84, days_per_year: 20, net: 4220.82 },
  { cause: 'unfair', settlement: 5816.77, finiquito: 2114.44, indemnity: 3702.33, exempt: 3702.33, taxable: 0, no_contribution: 3702.33, days_per_year: 33, net: 5679.31 },
] }

describe('finiquito e indemnización, por separado', () => {
  it('el finiquito es lo que se debe y la indemnización va aparte (AF-88)', () => {
    const s = settlementParts(luis)
    expect(s.finiquito).toBe(2114.44)
    expect(s.indemnity).toBe(2243.84)
    expect(s.deductions).toBe(137.46)
    expect(s.net).toBe(4220.82)
    expect(s.parts.map((x) => x.id)).toEqual(['finiquito', 'exempt', 'taxable'])
    expect(Math.round(s.parts.reduce((a, x) => a + x.pct, 0))).toBe(100)
  })
  it('los pasos suman el líquido', () => {
    const steps = terminationSteps(luis)
    expect(steps.map((x) => x.id)).toEqual(['month', 'holidays', 'extras', 'indemnity', 'ss', 'irpf', 'net'])
    const sum = steps.filter((x) => x.id !== 'net').reduce((a, x) => a + Math.round(x.amount * 100), 0) / 100
    expect(sum).toBe(steps.at(-1).amount)
  })
  it('las causas: días por año y tope', () => {
    expect(CAUSES.map((c) => [c.id, c.days, c.cap])).toEqual([['resignation', 0, null], ['disciplinary', 0, null],
      ['temporary_end', 12, null], ['objective', 20, 12], ['unfair', 33, 24]])
  })
})

describe('comparador de causas', () => {
  const r = compareCauses(cmp)
  it('la misma persona con cada cese: la barra más larga marca la escala', () => {
    expect(r.max).toBe(5816.77)
    expect(r.rows.map((x) => x.cause)).toEqual(['resignation', 'temporary_end', 'objective', 'unfair'])
    const unfair = r.rows.find((x) => x.cause === 'unfair')
    expect(Math.round(unfair.bars.reduce((a, b) => a + b.pct, 0))).toBe(100)
    expect(r.best).toBe('unfair')
  })
  it('el finiquito es el mismo en todas; cambia la indemnización', () => {
    expect(new Set(r.rows.map((x) => x.finiquito)).size).toBe(1)
    expect(r.rows.find((x) => x.cause === 'resignation').indemnity).toBe(0)
  })
  it('qué tributa y qué cotiza: el fin de temporal tributa y no cotiza; el objetivo, ni lo uno ni lo otro', () => {
    const tmp = r.rows.find((x) => x.cause === 'temporary_end')
    expect(tmp.taxable).toBe(1346.3)
    expect(tmp.contributes).toBe(0)
    expect(tmp.hypothetical).toBe(true)
    const obj = r.rows.find((x) => x.cause === 'objective')
    expect(obj.taxable).toBe(0)
    expect(obj.exempt).toBe(2243.84)
    expect(obj.contributes).toBe(0)
  })
  it('sin datos no se rompe', () => {
    expect(compareCauses(null)).toEqual({ max: 0, rows: [], best: null })
  })
})

describe('recibo de saldo y finiquito', () => {
  const lines = [
    { section: 'earning', concept: 'base_salary', amount: 1300 },
    { section: 'earning', concept: 'TRANSP', amount: 60 },
    { section: 'earning', concept: 'extra_prorata', amount: 216.67 },
    { section: 'earning', concept: 'holidays', qty: 12.41, price: 43.3333, amount: 537.77 },
    { section: 'indemnity', concept: 'indemnity_legal', qty: 2.25, price: 49.863, amount: 2243.84, tax: 'exempt', contributes: false },
    { section: 'base', concept: 'cc_base', amount: 1576.67 },
    { section: 'employee', concept: 'common', amount: 74.1 },
    { section: 'employee', concept: 'comp_common', amount: 25.28 },
    { section: 'irpf', concept: 'irpf', amount: 0 },
    { section: 'employer', concept: 'common', amount: 372.09 },
    { section: 'employer', concept: 'comp_common', amount: 126.91 },
  ]
  it('separa el finiquito, la indemnización y la complementaria', () => {
    const b = finiquitoBlocks(lines)
    expect(b.totalFiniquito).toBe(2114.44)
    expect(b.totalIndemnity).toBe(2243.84)
    expect(b.totalDeductions).toBe(99.38)
    expect(b.employerComp.map((l) => l.concept)).toEqual(['comp_common'])
    expect(b.employerMonth.map((l) => l.concept)).toEqual(['common'])
  })
  it('«Explicar»: ocho bloques con su frase en español e inglés, y el aviso del representante (art. 49.2 ET)', () => {
    for (const dict of [es, en]) {
      for (const id of FINIQUITO_BLOCKS) {
        expect(dict.baja.legend[id]?.title, id).toBeTruthy()
        expect(dict.baja.legend[id]?.text?.length, id).toBeGreaterThan(15)
      }
      expect(dict.baja.representative).toMatch(/49\.2/)
      for (const c of CAUSES) expect(dict.baja.cause[c.id]?.text?.length, c.id).toBeGreaterThan(20)
    }
    const t = (k) => k.split('.').reduce((o, x) => o?.[x], es)
    expect(finiquitoLegend(t).map((x) => x.n)).toEqual([1, 2, 3, 4, 5, 6, 7, 8])
    expect(finiquitoLegend(t)[3].title).toBe('Indemnización')
  })
  it('las frases del §1 del diseño', () => {
    expect(es.baja.faq.what.a).toMatch(/Siempre se cobra/)
    expect(es.baja.faq.refund.a).toMatch(/declaración de la renta/)
  })
})

// v0.80.0 · AF-96: la indemnización pactada solo se envía en improcedente u objetivo
describe('agreedToSend (AF-96)', () => {
  it('solo improcedente y objetivo', () => {
    expect(AGREED_CAUSES).toEqual(['unfair', 'objective'])
    expect(agreedToSend({ cause: 'unfair', agreed: '15000' })).toBe('15000')
    expect(agreedToSend({ cause: 'objective', agreed: '10000,5' })).toBe('10000.5')
  })
  it('con otra causa o vacío, nada', () => {
    expect(agreedToSend({ cause: 'resignation', agreed: '15000' })).toBeNull()
    expect(agreedToSend({ cause: 'temporary_end', agreed: '15000' })).toBeNull()
    expect(agreedToSend({ cause: 'unfair', agreed: '' })).toBeNull()
  })
})
