import { describe, expect, it } from 'vitest'
import { labourBars, labourSplit, labourStory } from '../src/costs'

// v0.80.0 · Costes VI (ADR 0091): tarifa y eficiencia de la mano de obra con las cifras de abril (§3.5 del diseño)
const ABRIL = [
  { center: '01', labour: 3145.47, hours: 240, stdHoursPerUnit: 0.16, stdRate: 12.5, activity: 1000, capacity: 1000,
    want: { stdHours: 160, rate: 145.47, efficiency: 1000, subactivity: 0, effect: 1145.47 } },
  { center: '02', labour: 3418.81, hours: 246, stdHoursPerUnit: 0.08, stdRate: 14.5, activity: 2400, capacity: 2500,
    want: { stdHours: 192, rate: -148.19, efficiency: 783, subactivity: 136.75, effect: 498.06 } },
  { center: '03', labour: 1718.83, hours: 120, stdHoursPerUnit: 0.016, stdRate: 15, activity: 9600, capacity: 10000,
    want: { stdHours: 153.6, rate: -81.17, efficiency: -504, subactivity: 68.75, effect: -653.92 } },
  { center: '04', labour: 572.94, hours: 40, stdHoursPerUnit: 0.1, stdRate: 20, activity: 800, capacity: 850,
    want: { stdHours: 80, rate: -227.06, efficiency: -800, subactivity: 33.7, effect: -1060.76 } },
]

describe('labourSplit: tarifa y eficiencia (§2.4)', () => {
  for (const c of ABRIL) {
    it(`centro ${c.center}`, () => {
      const r = labourSplit(c)
      expect(r.stdHours).toBeCloseTo(c.want.stdHours, 6)
      expect(r.rate).toBe(c.want.rate)
      expect(r.efficiency).toBe(c.want.efficiency)
      expect(r.subactivity).toBe(c.want.subactivity)
      expect(r.effect).toBe(c.want.effect)
      // tarifa + eficiencia = MO real − estándar del trabajo
      expect(Math.round((r.rate + r.efficiency) * 100) / 100).toBe(Math.round((c.labour - r.stdLabour) * 100) / 100)
    })
  }
  it('los totales de abril: −310,95 / 479,00 / 239,20 / −71,15', () => {
    const rs = ABRIL.map((c) => labourSplit(c))
    const sum = (k) => Math.round(rs.reduce((s, r) => s + r[k], 0) * 100) / 100
    expect(sum('rate')).toBe(-310.95)
    expect(sum('efficiency')).toBe(479)
    expect(sum('subactivity')).toBe(239.2)
    expect(sum('effect')).toBe(-71.15)
  })
  it('€/h real; sin horas, no hay €/h', () => {
    expect(labourSplit(ABRIL[0]).actualRate).toBeCloseTo(13.106125, 6)
    expect(labourSplit({ ...ABRIL[0], hours: 0 }).actualRate).toBeNull()
  })
  it('sin subactividad por encima de la capacidad normal', () => {
    expect(labourSplit({ ...ABRIL[1], activity: 2600 }).subactivity).toBe(0)
  })
})

describe('labourBars y labourStory', () => {
  const lv = { centers: [
    { center: '01', analysed: true, rate_variance: 145.47, efficiency_variance: 1000, effect: 1145.47, actual_hours: 240, std_hours: 160, actual_rate: 13.106125, std_rate: 12.5 },
    { center: '04', analysed: true, rate_variance: -227.06, efficiency_variance: -800, effect: -1060.76, actual_hours: 40, std_hours: 80, actual_rate: 14.3235, std_rate: 20 },
    { center: '05', analysed: false, other_variance: 1060.97 },
  ] }
  it('solo los centros con análisis y una escala común', () => {
    const b = labourBars(lv)
    expect(b.rows.map((r) => r.center)).toEqual(['01', '04'])
    expect(b.max).toBe(1000)
  })
  it('lo cuenta con palabras: el 01 con horas de más y la hora cara; el 04 con la mitad de las horas', () => {
    const [a, d] = labourBars(lv).rows
    expect(labourStory(a)).toEqual({ hourKey: 'dearer', hoursKey: 'more', diff: 80 })
    expect(labourStory(d)).toEqual({ hourKey: 'cheaper', hoursKey: 'fewer', diff: 40 })
  })
  it('sin datos, sin barras', () => {
    expect(labourBars(null)).toEqual({ rows: [], max: 1 })
  })
})
