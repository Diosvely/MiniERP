import { describe, expect, it } from 'vitest'
import { NOTE_KEYS, TEXT_ONLY, assetMoves, credit, equityClosing, flow } from './annualReport'

const d = { moves: {
  21: { opening: 0, debit: 5000, credit: 0, closing: 5000 },
  281: { opening: -200, debit: 0, credit: 500, closing: -700 },
  100: { opening: -20000, debit: 0, credit: 0, closing: -20000 },
  640: { opening: 0, debit: 1500, credit: 100, closing: 1400 },
} }

describe('La memoria (v0.65.1)', () => {
  it('las catorce notas del modelo PYMES, las dos de la v0.98.0 y las que solo escribe el alumno', () => {
    expect(NOTE_KEYS).toHaveLength(16)
    for (const k of TEXT_ONLY) expect(NOTE_KEYS).toContain(k)
  })
  it('los fondos propios al cierre llevan el resultado del año (antes salía 0,00)', () => {
    expect(equityClosing({ ...d, pyg: { PD: -121575.06 } }, 'result', ['129'])).toBe(-121575.06)
    expect(equityClosing({ ...d, pyg: { PD: -121575.06 } }, 'capital', ['100'])).toBe(20000)
  })
  it('movimiento del inmovilizado y de su amortización (en positivo)', () => {
    expect(assetMoves(d, ['21'])).toEqual({ opening: 0, in: 5000, out: 0, closing: 5000 })
    expect(assetMoves(d, ['281'], true)).toEqual({ opening: 200, in: 500, out: 0, closing: 700 })
    expect(assetMoves(d, ['22'])).toEqual({ opening: 0, in: 0, out: 0, closing: 0 })
  })
  it('los saldos acreedores se leen en positivo; los gastos, debe − haber', () => {
    expect(credit(d, ['100'])).toBe(20000)
    expect(flow(d, ['640'])).toBe(1400)
  })
})
