import { describe, expect, it } from 'vitest'
import { accrued, barScale, kindShares, linesOf, monthDays, paceEstimate, splitTotal, stackSegments } from '../src/forecast'

// v0.86.0 · Pronóstico I (ADR 0097): el reparto real · comprometido · estimado como funciones puras, con el caso del
// diseño (Salsas Laurisilva, fecha de corte 15-05-2026). Las cifras de verdad las calcula SQL (fase 109).
describe('previsión del cierre de mes', () => {
  it('los días del mes a la fecha de corte', () => {
    expect(monthDays('2026-05-15')).toEqual({ elapsed: 15, left: 16, total: 31 })
    expect(monthDays('2026-02-28')).toEqual({ elapsed: 28, left: 0, total: 28 })
  })

  it('el estimado por ritmo: R 104 · V 54 · P 8 (806 cajas en el mes)', () => {
    const r = paceEstimate(210, 120, 15, 16), v = paceEstimate(135, 90, 15, 16), p = paceEstimate(45, 40, 15, 16)
    expect([r.pace, v.pace, p.pace]).toEqual([224, 144, 48])
    expect([r.estimated, v.estimated, p.estimated]).toEqual([104, 54, 8])
    expect(210 + 135 + 45 + 120 + 90 + 40 + 104 + 54 + 8).toBe(806)
  })

  it('en cajas enteras hacia abajo y nunca negativo', () => {
    expect(paceEstimate(10, 0, 3, 28).estimated).toBe(93)       // 93,33 → 93
    expect(paceEstimate(210, 420, 15, 16).estimated).toBe(0)    // más confirmados que ritmo
    expect(paceEstimate(210, 0, 0, 31).estimated).toBe(0)
    expect(paceEstimate(210, 0, 31, 0).estimated).toBe(0)       // el último día no queda nada
  })

  it('los fijos devengados: 15.669,41 × 15 / 31 = 7.581,97', () => {
    expect(accrued(15669.41, 15, 31)).toBe(7581.97)
    expect(Math.round((15669.41 - accrued(15669.41, 15, 31)) * 100) / 100).toBe(8087.44)
  })

  it('cada fila suma sus tres tipos', () => {
    const sales = { actual: 24120, committed: 15580, estimated: 10148, total: 49848 }
    expect(splitTotal(sales)).toEqual({ parts: [24120, 15580, 10148], total: 49848, ok: true })
    expect(splitTotal({ actual: 7379.55, committed: 4769.5, estimated: 3102.02, total: 15251.07 }).ok).toBe(true)
    expect(splitTotal({ actual: 1, committed: 1, estimated: 1, total: 4 }).ok).toBe(false)
    // solo el 20,4 % de las ventas es estimación
    expect(kindShares(sales)).toEqual([48.4, 31.2, 20.4])
    expect(kindShares(sales).reduce((a, b) => a + b, 0)).toBeCloseTo(100, 6)
    expect(kindShares({})).toEqual([0, 0, 0])
  })

  it('la barra apilada del resultado: real, comprometido (negativo) y estimado', () => {
    const s = stackSegments({ actual: 9158.47, committed: -233.86, estimated: 7045.98 })
    expect(s.map((x) => x.kind)).toEqual(['actual', 'committed', 'estimated'])
    expect(s[0]).toMatchObject({ from: 0, to: 9158.47 })
    expect(s[1].to).toBeCloseTo(8924.61, 2)
    expect(s[2].to).toBeCloseTo(15970.59, 2)
    const sc = barScale(s, 22525.5)
    expect(sc.lo).toBe(0)
    expect(sc.hi).toBeGreaterThanOrEqual(22525.5)
    expect(sc.ticks[0]).toBe(0)
    expect(barScale([], 0).hi).toBeGreaterThan(0)
  })

  it('las líneas de un importe, para el zoom', () => {
    const lines = [{ section: 'sales', kind: 'actual' }, { section: 'sales', kind: 'estimated' }, { section: 'fixed', kind: 'actual' }]
    expect(linesOf(lines, 'sales', 'actual')).toHaveLength(1)
    expect(linesOf(lines, 'sales')).toHaveLength(2)
    expect(linesOf(null, 'fixed', 'actual')).toEqual([])
  })
})
