import { describe, expect, it } from 'vitest'
import es from '../src/i18n/es.js'
import en from '../src/i18n/en.js'
import { LEAVES, amountsOf, applyOp, buildModel, canApply, fill, labelGroups, leafKey, operations, simAmount, story } from '../src/balance3d.js'

// v1.1.0 · El Balance en 3D (ADR 0112). Importes de los casos del ERP, tal como los da erp.financial_statement
const rows = (o) => Object.entries(o).map(([code, amount]) => ({ code, amount }))
const model = (o) => buildModel(amountsOf(rows(o)))
const by = (m, id) => story(m).find((s) => s.id === id)
const solid = (m, side) => Math.round(m.blocks.filter((b) => b.side === side).reduce((a, b) => a + b.solid, 0) * 100) / 100

const TALLER = { ACT: 197160, ANC: 37000, 'ANC.II': 37000, AC: 160160, 'AC.I': 8000, 'AC.II': 21400, 'AC.II.1': 21400, 'AC.V': 900, 'AC.VI': 129860,
  PNP: 197160, PN: 134526.28, 'PN.A1': 123426.28, 'PN.A1.I': 60000, 'PN.A1.III': -850, 'PN.A1.VII': 64276.28, 'PN.A2': 11100,
  PNC: 24183.74, 'PNC.II': 20483.74, 'PNC.II.1': 20483.74, 'PNC.IV': 3700, PC: 38449.98, 'PC.II': 10257.11, 'PC.II.1': 10257.11, 'PC.IV': 28192.87, 'PC.IV.1': 16050, 'PC.IV.2': 12142.87 }
const JABLE_MARZO = { ACT: 495338.42, AC: 309338.42, 'AC.II': 71050, 'AC.II.1': 70000, 'AC.II.3': 1050, 'AC.VI': 238288.42, ANC: 186000, 'ANC.II': 186000,
  PNP: 495338.42, PN: 435950, 'PN.A1': 435950, 'PN.A1.I': 150000, 'PN.A1.III': 302000, 'PN.A1.VII': -16050,
  PC: 59388.42, 'PC.I': 22000, 'PC.IV': 37388.42, 'PC.IV.1': 28840, 'PC.IV.2': 8548.42 }
const ROJO = { ACT: 28500, AC: 10500, 'AC.I': 6000, 'AC.II.1': 4500, ANC: 18000, 'ANC.II': 18000, PNP: 28500, PN: -19000, 'PN.A1.I': 3000, 'PN.A1.VII': -22000,
  PNC: 24000, 'PNC.II.1': 24000, PC: 23500, 'PC.II.1': 2500, 'PC.IV.1': 21000 }

describe('balance en 3D · las dos torres', () => {
  it('miden lo mismo que el informe, al céntimo', () => {
    const m = model(TALLER)
    expect([m.assets, m.funding, m.gap]).toEqual([197160, 197160, 0])
    expect([solid(m, -1), solid(m, 1)]).toEqual([197160, 197160])
  })
  it('una pérdida se quita de lo de los socios y deja su hueco encima', () => {
    const m = model(JABLE_MARZO)
    expect(m.holes).toEqual([{ side: 1, amount: 16050, mass: 'PN' }])
    expect(solid(m, 1)).toBe(495338.42)
    expect(by(m, 'result')).toMatchObject({ title: 'loss', text: 'loss', money: { x: 16050, z: 435950 } })
  })
  it('patrimonio neto negativo: el hueco va en el activo y las dos torres llegan igual de alto', () => {
    const m = model(ROJO)
    expect(m.holes).toEqual([{ side: -1, amount: 19000, mass: 'PN' }])
    expect([solid(m, -1) + 19000, solid(m, 1)]).toEqual([47500, 47500])
    expect(story(m).map((s) => s.text)).toEqual(['sidesNegative', 'assets', 'originNegative', 'detail', 'lossNegative', 'wcShort', 'sim'])
    expect(labelGroups(m).filter((g) => g.id.startsWith('PN.')).map((g) => [g.id, g.amount])).toEqual([['PN.negative', -19000]])   // regresión: «Capital 3.000 €» salía sin bloque
  })
  it('sin movimientos no hay nada que dibujar', () => {
    expect(amountsOf(rows({ ACT: 0, AC: 0, PNP: 0 }))).toEqual({})
    expect(buildModel({}).empty).toBe(true)
  })
  it('si no cuadra (asientos en edición), lo dice', () => {
    const m = model({ AC: 9000, 'AC.VI': 9000, PN: 7000, 'PN.A1.I': 7000 })
    expect(m.gap).toBe(2000)
    expect(by(m, 'sides')).toMatchObject({ title: 'sidesGap', text: 'sidesGap' })
  })
  it('una partida que no conoce no se pierde', () => {
    expect(model({ AC: 500, 'AC.VI': 300 }).assets).toBe(500)
  })
})

describe('balance en 3D · los pasos', () => {
  it('siete, con el fondo de maniobra del informe', () => {
    const m = model(TALLER)
    expect(story(m).map((s) => s.id)).toEqual(['sides', 'assets', 'origin', 'detail', 'result', 'wc', 'sim'])
    expect(by(m, 'wc').wc).toBe(121710.02)
  })
  it('recién constituida: sin deudas ni resultado', () => {
    const m = model({ AC: 40000, 'AC.VI': 40000, PN: 40000, 'PN.A1.I': 40000 })
    expect(story(m).map((s) => s.text)).toEqual(['sides', 'assetsDay', 'originOwn', 'detail', 'zero', 'wcNoDebt', 'sim'])
  })
})

describe('balance en 3D · ¿y si…?', () => {
  it('el importe va con el tamaño de la empresa', () => {
    expect([1000, 109084, 197160, 6118486].map(simAmount)).toEqual([100, 5000, 10000, 200000])
  })
  it('ninguna operación descuadra ni toca las cifras de partida', () => {
    for (const o of [TALLER, JABLE_MARZO, ROJO]) {
      const a = amountsOf(rows(o)), copy = { ...a }
      for (const op of operations(buildModel(a))) expect(buildModel(applyOp(a, op)).gap, op.id).toBe(0)
      expect(a).toEqual(copy)
    }
  })
  it('sin dinero no se puede pagar; sin existencias se factura un servicio', () => {
    const a = amountsOf(rows(ROJO)), ops = operations(buildModel(a))
    expect(canApply(a, ops.find((o) => o.id === 'pay'))).toBe(false)
    expect(operations(model(JABLE_MARZO)).some((o) => o.id === 'service')).toBe(true)
  })
})

describe('balance en 3D · textos', () => {
  it('cada partida tiene su nombre, su nombre corto y su explicación, en los dos idiomas', () => {
    for (const d of [es, en]) for (const { code } of LEAVES) {
      const x = d.b3d.leaf[leafKey(code)]
      expect(x?.n && x?.m && x?.d, code).toBeTruthy()
    }
  })
  it('ningún paso deja un hueco sin rellenar', () => {
    for (const d of [es, en]) for (const o of [TALLER, JABLE_MARZO, ROJO]) for (const s of story(model(o))) {
      const vars = { ...s.money, ...s.numbers, ...s.names }
      expect(fill(d.b3d.head[s.title] + d.b3d.text[s.text], vars), s.text).not.toMatch(/\{|undefined/)
    }
  })
})
