import { describe, it, expect } from 'vitest'
import es from '../src/i18n/es.js'
import en from '../src/i18n/en.js'
import { salesShares, effect, bigDeviation, resultBridge, extremes, margins, structure, balanceKeys, overdrafts, BRIDGE_STEPS } from '../src/statementStory.js'

// v0.61.1 · La PyG y el Balance que se explican (ADR 0067). Cifras de La Brújula (datos ficticios): PyG ene–oct 2026
// frente a ene–oct 2025 y Balance a 31-10-2026 frente al 31-12-2025.
const PYG = [
  { code: 'P1', amount: 107600, amount_prev: 101150 }, { code: 'P4', amount: -53400, amount_prev: -45500 },
  { code: 'P5', amount: -900, amount_prev: 0 }, { code: 'P6', amount: -39300, amount_prev: -39300 },
  { code: 'P7', amount: -8350, amount_prev: -9800 }, { code: 'P8', amount: 0, amount_prev: 0 },
  { code: 'PA', amount: 5650, amount_prev: 6550 }, { code: 'P14', amount: -600, amount_prev: -700 },
  { code: 'PB', amount: -600, amount_prev: -700 }, { code: 'PC', amount: 5050, amount_prev: 5850 },
  { code: 'P18', amount: 0, amount_prev: 0 }, { code: 'PD', amount: 5050, amount_prev: 5850 },
]
const BAL = [
  { code: 'ACT', amount: 80707.6, amount_prev: 75550.2 }, { code: 'ANC', amount: 16100, amount_prev: 12800 },
  { code: 'AC', amount: 64607.6, amount_prev: 62750.2 }, { code: 'PNP', amount: 80707.6, amount_prev: 75550.2 },
  { code: 'PN', amount: 47490, amount_prev: 38640 }, { code: 'PNC', amount: 16000, amount_prev: 16000 },
  { code: 'PC', amount: 17217.6, amount_prev: 20910.2 },
]

describe('la PyG que se explica', () => {
  it('% sobre ventas en los dos años: personal pasa del 38,9 % al 36,5 %', () => {
    const s = salesShares(PYG)
    expect(s.P6.cur).toBeCloseTo(-0.3652, 4)
    expect(s.P6.prev).toBeCloseTo(-0.3885, 4)
    expect(s.P1.cur).toBe(1)
    expect(salesShares([{ code: 'P1', amount: 0, amount_prev: 0 }]).P1.cur).toBeNull()
  })
  it('el efecto en el resultado: un gasto que baja mejora; uno que sube empeora', () => {
    expect(effect(-8350, -9800)).toBe('up')      // otros gastos bajan
    expect(effect(-53400, -45500)).toBe('down')  // aprovisionamientos suben
    expect(effect(107600, 101150)).toBe('up')    // ventas suben
    expect(effect(-39300, -39300)).toBe('same')
    expect(effect(1, null)).toBeNull()
  })
  it('desviación grande: al menos 1.000 € y el 10 %, justo en los umbrales', () => {
    expect(bigDeviation(-53400, -45500)).toBe(true)
    expect(bigDeviation(-8350, -9800)).toBe(true)
    expect(bigDeviation(107600, 101150)).toBe(false)   // 6.450 €, pero solo el 6,4 %
    expect(bigDeviation(11000, 10000)).toBe(true)      // 1.000 € y 10 %: justo
    expect(bigDeviation(10999, 10000)).toBe(false)
    expect(bigDeviation(-900, 0)).toBe(false)          // nueva, pero menos de 1.000 €
    expect(bigDeviation(-1500, 0)).toBe(true)
  })
  it('la cascada del cambio: de 5.850 a 5.050, en ocho pasos que cuadran', () => {
    const b = resultBridge(PYG)
    expect(b.start).toBe(5850)
    expect(b.end).toBe(5050)
    expect(b.steps.map((s) => s.key)).toEqual(BRIDGE_STEPS)
    const v = Object.fromEntries(b.steps.map((s) => [s.key, s.value]))
    expect(v).toEqual({ P1: 6450, P4: -7900, P6: 0, P7: 1450, P8: 0, OTHER: -900, PB: 100, TAX: 0 })
    expect(b.steps.reduce((a, s) => a + s.value, b.start)).toBe(b.end)
    expect(resultBridge([{ code: 'PD', amount: 1, amount_prev: null }])).toBeNull()
  })
  it('lo que más empeora y lo que más mejora', () => {
    const e = extremes(resultBridge(PYG).steps)
    expect(e.worst).toEqual({ key: 'P4', value: -7900 })
    expect(e.best).toEqual({ key: 'P1', value: 6450 })
    expect(extremes([{ key: 'P1', value: 5 }]).worst).toBeNull()
  })
  it('los tres márgenes: bruto 50,4 %, explotación 5,3 %, neto 4,7 %', () => {
    const m = margins(PYG)
    expect(m.cur.gross).toBeCloseTo(0.5037, 4)
    expect(m.prev.gross).toBeCloseTo(0.5502, 4)
    expect(m.cur.operating).toBeCloseTo(0.0525, 4)
    expect(m.cur.net).toBeCloseTo(0.0469, 4)
  })
})

describe('el Balance que se explica', () => {
  it('el peso de cada masa: 20/80 y 59/20/21; suman el 100 %', () => {
    const s = structure(BAL)
    expect(s.assets.map((x) => Math.round(x.share * 100))).toEqual([20, 80])
    expect(s.funding.map((x) => Math.round(x.share * 100))).toEqual([59, 20, 21])
    expect(s.funding.reduce((a, x) => a + x.share, 0)).toBeCloseTo(1, 10)
    expect(structure(BAL, 'amount_prev').funding.map((x) => Math.round(x.share * 100))).toEqual([51, 21, 28])
    expect(structure([{ code: 'ACT', amount: 0 }])).toBeNull()
  })
  it('fondo de maniobra 47.390 y endeudamiento 0,41', () => {
    const k = balanceKeys(BAL)
    expect(k.wc).toBeCloseTo(47390, 2)
    expect(k.debt).toBeCloseTo(0.4116, 4)
  })
  it('descubiertos: los bancos acreedores sí; la caja negativa no', () => {
    const cards = [
      { account_no: '57200001', balance: -11680.5 }, { account_no: '57000000', balance: -4074.7 },
      { account_no: '57200002', balance: 100 }, { account_no: '40000001', balance: 2140 },
    ]
    expect(overdrafts(cards)).toBe(11680.5)
    expect(overdrafts(null)).toBe(0)
  })
})

describe('los textos nuevos, en los dos idiomas', () => {
  it('pasos, masas, márgenes y descubiertos', () => {
    for (const d of [es, en]) {
      for (const k of BRIDGE_STEPS) { expect(d.fsStory.step[k]).toBeTruthy(); expect(d.fsStory.stepShort[k]).toBeTruthy() }
      for (const k of ['ANC', 'AC', 'PN', 'PNC', 'PC']) expect(d.fsStory.mass[k]).toBeTruthy()
      for (const k of ['gross', 'operating', 'net']) expect(d.fsStory.margin[k]).toBeTruthy()
      expect(d.dash.overdraft).toContain('{x}')
    }
  })
})
