import { describe, expect, it } from 'vitest'
import { abcMonth, allocateActivity, driverRate, pairedScale, verdict } from '../src/abc'

// v0.83.0 · La imprenta del diseño (§3): las mismas cifras que la fase 106 en SQL
const ACTIVITIES = [
  { code: 'PLANCHAS', cost: 2000, normal: 20 },
  { code: 'IMPRIMIR', cost: 4000, normal: 400 },
  { code: 'ACABADO', cost: 1200, normal: 120 },
  { code: 'GESTION', cost: 750, normal: 5 },
]
const USAGE = {
  'P-101': { PLANCHAS: 4, IMPRIMIR: 140, ACABADO: 50, GESTION: 1 },
  'P-102': { PLANCHAS: 6, IMPRIMIR: 60, ACABADO: 10, GESTION: 1 },
  'P-103': { PLANCHAS: 6, IMPRIMIR: 160, ACABADO: 40, GESTION: 1 },
}

describe('coste por inductor (§3.1)', () => {
  it('100 / 10 / 10 / 150 sobre la cantidad normal', () => {
    expect(ACTIVITIES.map((a) => driverRate(a.cost, a.normal, 0))).toEqual([100, 10, 10, 150])
  })
  it('si la real supera la normal, sobre la real', () => expect(driverRate(2000, 20, 25)).toBe(80))
})

describe('el reparto ABC (§3.3)', () => {
  const m = abcMonth(ACTIVITIES, USAGE)
  it('asignado 2.450 / 1.450 / 2.750 = 6.650', () => {
    expect(m.byOrder).toEqual({ 'P-101': 2450, 'P-102': 1450, 'P-103': 2750 })
    expect(m.assigned).toBe(6650)
  })
  it('capacidad no usada 400 / 400 / 200 / 300 = 1.300 y cuadre 7.950', () => {
    expect(m.activities.map((a) => a.unused)).toEqual([400, 400, 200, 300])
    expect([m.unused, m.cost, m.balanced]).toEqual([1300, 7950, true])
  })
  it('con más consumo que el normal: sin capacidad no usada y el redondeo cuadra', () => {
    const a = allocateActivity({ cost: 2000, normal: 20, usage: [4, 24, 6] })
    expect([a.unused, a.total, a.overNormal]).toEqual([0, 2000, true])
  })
})

describe('la comparación con el reparto tradicional (§3.4)', () => {
  it('P-101 y P-103 sobrecosteados; P-102 subcosteado', () => {
    expect([verdict(2800, 2450), verdict(1200, 1450), verdict(3200, 2750), verdict(5, 5)]).toEqual(['over', 'under', 'over', 'equal'])
  })
  it('la escala de las barras es la del mayor importe', () => {
    expect(pairedScale([{ overhead_traditional: 3200, overhead_abc: 2750 }, { overhead_traditional: 1200, overhead_abc: 1450 }])).toBe(3200)
    expect(pairedScale([])).toBe(1)
  })
})
