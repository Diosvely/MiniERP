import { describe, expect, it } from 'vitest'
import { hourCost, hoursBill, idleCost, realization, utilization, wipValue } from '../src/services'

// Las cifras del caso «Asesores Mareta Alta» (diseño v0.96.0, §3); la fase 119 comprueba las mismas en SQL
describe('el coste por hora', () => {
  it.each([['socio', 6000, 43.5], ['sénior', 3520, 28], ['júnior', 2400, 21]])('%s: %d al mes, %d € la hora', (_, cost, expected) => {
    expect(hourCost(cost, 160, 5760, 960)).toBe(expected)
  })
  it('sin horas no hay coste por hora', () => { expect(hourCost(6000, 0, 5760, 960)).toBeNull() })
})

describe('la realización', () => {
  it.each([[18000, 17700, 101.69], [1800, 800, 225], [9900, 9900, 100], [1500, 1400, 107.14], [31200, 29800, 104.7], [9000, 9900, 90.91], [6650, 7000, 95]])('%d de ingreso sobre %d a tarifa: %d %%', (income, standard, pct) => {
    expect(realization(income, standard)).toBe(pct)
  })
  it('sin horas a tarifa no hay realización', () => { expect(realization(100, 0)).toBeNull() })
})

describe('el trabajo en curso', () => {
  it('la revisión de enero: 30, 80 y 60 horas valen 9.900', () => {
    expect(wipValue([{ hours: 30, rate: 90 }, { hours: 80, rate: 60 }, { hours: 60, rate: 40 }])).toBe(9900)
  })
  it('se factura por 9.000 lo que estaba en 9.900: 900 menos de ingreso y 90,91 % de realización', () => {
    expect(hoursBill('9000', 9900, 9900)).toEqual({ base: 9000, wip: 9900, income: -900, gap: -900, realization: 90.91 })
  })
  it('si se factura el mismo mes, todo es ingreso', () => {
    expect(hoursBill(6650, 0, 7000)).toEqual({ base: 6650, wip: 0, income: 6650, gap: -350, realization: 95 })
  })
})

describe('las horas que nadie factura', () => {
  it('enero: 580 de 960 horas, el 60,42 %, y 11.210 de capacidad ociosa', () => {
    expect(utilization(580, 960)).toBe(60.42)
    expect(idleCost(26000, 14790)).toBe(11210)
  })
})
