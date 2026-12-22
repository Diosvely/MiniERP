import { describe, expect, it } from 'vitest'
import { certification, contractBalance, contractIncome, contractProgress, contractProvision, revision } from '../src/contracts'

// Las cifras del caso «Construcciones Jable Oscuro» (diseño v0.95.0, §3); la fase 118 comprueba las mismas en SQL
describe('el grado de avance', () => {
  it('a 31-12: la nave, 60 %; la vivienda, 81,25 %', () => {
    expect(contractProgress(600000, 1000000)).toBe(60)
    expect(contractProgress(260000, 320000)).toBe(81.25)
  })
  it('nunca pasa del 100 %, y sin coste previsto no hay avance', () => {
    expect(contractProgress(110, 100)).toBe(100)
    expect(contractProgress(10, 0)).toBeNull()
  })
})

describe('el ingreso acumulado', () => {
  const months = [[40000, 48000, 70000, -22000], [100000, 120000, 140000, -20000], [170000, 204000, 210000, -6000], [240000, 288000, 280000, 8000], [300000, 360000, 350000, 10000],
    [330000, 396000, 420000, -24000], [400000, 480000, 490000, -10000], [470000, 564000, 560000, 4000], [540000, 648000, 630000, 18000], [600000, 720000, 700000, 20000]]
  it.each(months)('la nave con %d de coste: ingreso %d, certificado %d y saldo %d', (cost, income, certified, balance) => {
    expect(contractIncome(1200000, cost, 1000000)).toBe(income)
    expect(contractBalance(income, certified)).toBe(balance)
  })
  it('la vivienda, al céntimo: 33.333,33 en junio y 20.138,89 de ingreso en septiembre', () => {
    expect(contractIncome(300000, 30000, 270000)).toBe(33333.33)
    expect(contractBalance(contractIncome(300000, 140000, 320000), contractIncome(300000, 100000, 270000))).toBe(20138.89)
  })
})

describe('la provisión de un contrato con pérdidas', () => {
  it.each([[140000, 11250], [180000, 8750], [220000, 6250], [260000, 3750], [320000, 0]])('la vivienda con %d de coste: %d', (cost, provision) => {
    expect(contractProvision(300000, 320000, cost, contractIncome(300000, cost, 320000))).toBe(provision)
  })
  it('sin pérdida prevista no hay provisión', () => {
    expect(contractProvision(300000, 270000, 100000, 111111.11)).toBe(0)
  })
  it('la revisión de septiembre: margen −20.000 y provisión 11.250', () => {
    expect(revision(300000, 140000, 320000)).toEqual({ margin: -20000, income: 131250, provision: 11250 })
  })
})

describe('la certificación', () => {
  it('la vivienda: 35.000 + 2.450 de IGIC, 1.750 retenidos y 35.700 por cobrar', () => {
    expect(certification(35000, 7, 5)).toEqual({ base: 35000, tax: 2450, total: 37450, retention: 1750, toCollect: 35700 })
  })
  it('la nave, con inversión del sujeto pasivo: sin cuota', () => {
    expect(certification('70000', 0, 5)).toEqual({ base: 70000, tax: 0, total: 70000, retention: 3500, toCollect: 66500 })
  })
})
