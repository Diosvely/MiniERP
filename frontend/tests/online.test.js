import { describe, expect, it } from 'vitest'
import { contributionPerOrder, expectedReturns, gatewayFee, orderSplit, returnAdjustment, returnGoodsCost, settlementNet } from '../src/online'

// Las cifras del caso «Malpaís Cosmética» (diseño v0.94.0, §3); la fase 117 comprueba las mismas en SQL
describe('la pasarela de pago', () => {
  it('enero: 90.080 € al 1,4 % más 0,25 € por cada uno de los 2.000 pedidos', () => {
    expect(gatewayFee(90080, 1.4, 0.25, 2000)).toBe(1761.12)
  })
  it('sin parte fija, solo el %', () => {
    expect(gatewayFee(6680.7, 0.4)).toBe(26.72)
    expect(gatewayFee('100,50', '1,4', '0,25', '2')).toBe(1.91)
  })
})

describe('la liquidación del marketplace', () => {
  it('la quincena de enero: 20.280 − 3.000 − 2.000 = 15.280', () => {
    expect(settlementNet(20280, 3000, 2000)).toBe(15280)
    expect(settlementNet(40560, 6000, 4000)).toBe(30560)
  })
})

describe('el ajuste de las devoluciones esperadas (enero)', () => {
  it('lo que se espera: 8 % de la web y 12 % del marketplace', () => {
    expect(expectedReturns(80000, 8)).toBe(6400)
    expect(expectedReturns(40000, 12)).toBe(4800)
  })
  it('ajuste de ventas: 7.000 y 5.200 (12.200)', () => {
    expect(returnAdjustment(6400, 5400, 6000)).toBe(7000)
    expect(returnAdjustment(4800, 3600, 4000)).toBe(5200)
  })
  it('la mercancía que volverá: 1.920 y 1.440, con ajuste 2.100 y 1.560', () => {
    expect(returnGoodsCost(6400, 40, 75)).toBe(1920)
    expect(returnGoodsCost(4800, 40, 75)).toBe(1440)
    expect(returnAdjustment(1920, 1620, returnGoodsCost(6000, 40, 75))).toBe(2100)
    expect(returnAdjustment(1440, 1080, returnGoodsCost(4000, 40, 75))).toBe(1560)
  })
  it('si vuelve menos de lo esperado, el ajuste puede ser negativo', () => {
    expect(returnAdjustment(1000, 3000, 500)).toBe(-1500)
  })
})

describe('lo que deja cada pedido', () => {
  it('enero: 11,14 € la web y 4,26 € el marketplace', () => {
    expect(contributionPerOrder(22288.88, 2000)).toBe(11.14)
    expect(contributionPerOrder(4260, 1000)).toBe(4.26)
  })
  it('noviembre: 9,78 € y 2,84 €', () => {
    expect(contributionPerOrder(39112.96, 4000)).toBe(9.78)
    expect(contributionPerOrder(8520, 3000)).toBe(2.84)
  })
  it('sin pedidos, sin cifra', () => {
    expect(contributionPerOrder(100, 0)).toBeNull()
    expect(orderSplit(100, [], 0)).toBeNull()
  })
  it('el pedido medio del marketplace: de 40 € quedan 4,26 €', () => {
    const o = orderSplit(40000, [{ key: 'returns', amount: 5200 }, { key: 'goods', amount: 14440 }, { key: 'delivery', amount: 10100 }, { key: 'fees', amount: 6000 }], 1000)
    expect(o.price).toBe(40)
    expect(o.parts.at(-1)).toEqual({ key: 'left', amount: 4.26 })
    expect(o.parts.reduce((s, p) => s + p.amount, 0)).toBeCloseTo(40, 2)
  })
})
