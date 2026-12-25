import { describe, expect, it } from 'vitest'
import es from '../src/i18n/es.js'
import en from '../src/i18n/en.js'
import { fill } from '../src/balance3d.js'
import { DEND, DIRECT, IEND, INDIRECT, PIPES, buildCash, levelOf, operations, play, range, story } from '../src/cash3d.js'

// v1.3.0 · El flujo de efectivo en 3D (ADR 0114). Importes de los casos del ERP, tal como los dan erp.cash_flow_statement y erp.cash_flow_check
const rows = (o) => Object.entries(o).map(([code, amount]) => ({ code, amount }))
const data = ({ opening = 0, direct, indirect, d, i, cross = [] }) => {
  const flows = (l) => ({ A: l[0], B: l[1], C: l[2] }), total = d.reduce((a, x) => a + x, 0)
  return { check: { balanced: true, cash_opening: opening, cash_closing: opening + total, direct: flows(d), indirect: flows(i ?? d), cross_entries: cross },
           direct: rows({ DA: d[0], ...direct }), indirect: rows({ IA: (i ?? d)[0], ...indirect }) }
}
const TALLER = data({ d: [64860, -40000, 105000], direct: { DA1: 104860, DA2: -37826, DA4: -2174 },
  indirect: { IA1: 75619.15, IA2a: 3000, IA2g: 1680.85, IA3a: -8000, IA3b: -23540, IA3c: -900, IA3d: 17000 } })
const IMPRENTA = data({ d: [-8900, 0, 40000], direct: { DA2: -600, DA3: -8300 }, indirect: { IA1: 1400, IA3b: -10300 } })
const SALSAS = data({ d: [-33413.22, -12680, 56683.5], i: [-33307.49, -42785.73, 86683.5], direct: { DA1: 16689.55, DA2: -50102.77 }, indirect: { IA1: 45323.54, IA3b: -78631.03 },
  cross: [{ activities: { B: -30000, C: 30000 }, description: 'Leasing' }, { activities: { A: 105.73, B: -105.73 }, description: 'Intereses del bono' }] })
const RED = data({ opening: -500, d: [-1000, 0, 0], direct: { DA3: -1000 }, indirect: { IA1: -1000 } })
const STILL = data({ opening: 2000, d: [0, 0, 0], i: [-300, 0, 300], direct: {}, indirect: { IA1: 0, IA2b: -300 } })
const ALL = [TALLER, IMPRENTA, SALSAS, RED, STILL]
const by = (c, id) => story(c).find((s) => s.id === id)

describe('Flujo de efectivo en 3D · el depósito y los dos caminos', () => {
  it('del dinero del principio al del final, por los dos métodos', () => {
    for (const d of ALL) for (const m of ['direct', 'indirect']) {
      const c = buildCash(d, m)
      expect(levelOf(c.opening, c.flows)).toBe(c.closing)
    }
  })
  it('cada escalera acaba en lo que deja el negocio según el informe', () => {
    for (const d of ALL) {
      const c = buildCash(d)
      expect([c.direct.result, c.indirect.result]).toEqual([c.both.direct.neg, c.both.indirect.neg])
    }
  })
  it('una partida que no conoce no se pierde', () => {
    const c = buildCash(data({ d: [90, 0, 0], direct: { DA1: 100, DA9: -10 }, indirect: { IA1: 90 } }))
    expect(c.direct.result).toBe(90)
    expect(c.direct.stops.at(-1)).toMatchObject({ key: 'DA7', amount: -10 })
  })
  it('las tuberías llevan las cifras del método de la pantalla', () => {
    expect(buildCash(SALSAS, 'direct').flows).toEqual({ neg: -33413.22, inv: -12680, fin: 56683.5 })
    expect(buildCash(SALSAS, 'indirect').flows).toEqual({ neg: -33307.49, inv: -42785.73, fin: 86683.5 })
  })
  it('la altura del depósito deja sitio a los números rojos de mitad de camino', () => {
    expect(range(buildCash(IMPRENTA))).toEqual({ top: 31100, low: -8900 })
    expect(range(buildCash(TALLER))).toEqual({ top: 129860, low: 0 })
  })
  it('sin movimientos no hay nada que dibujar', () => {
    expect(buildCash(data({ d: [0, 0, 0], direct: {}, indirect: {} })).empty).toBe(true)
    expect(buildCash(STILL).empty).toBe(false)
  })
})

describe('Flujo de efectivo en 3D · los pasos', () => {
  it('primero el depósito, luego el directo y luego el indirecto', () => {
    expect(story(buildCash(TALLER)).map((s) => s.id)).toEqual(['hook', 'idea', 'neg', 'inv', 'fin', 'dIn', 'dOut', 'iProfit', 'iAdjust', 'iWork', 'both', 'sim'])
    expect(story(buildCash(RED)).map((s) => s.id)).toContain('closed')
    expect(by(buildCash(IMPRENTA), 'fin').text).toEqual(['finPlus', 'noInv', 'ends'])
    expect(by(buildCash(RED), 'hook')).toMatchObject({ title: 'hookNone', text: ['profitMinus', 'cashRed'] })
  })
  it('lo pendiente: le deben más, resta; debe más, suma', () => {
    expect(by(buildCash(TALLER), 'iWork')).toMatchObject({ text: ['RECEIVMinus', 'STOCKMinus', 'PAYPlus', 'left'], money: { r: 23540, k: 8000, d: 17000, y: 64860 } })
  })
  it('si los métodos no coinciden, lo dice y enseña un asiento que afecta al negocio', () => {
    expect(by(buildCash(TALLER), 'both').title).toBe('both')
    expect(by(buildCash(SALSAS), 'both')).toMatchObject({ title: 'bothDiff', entry: 'Intereses del bono', signedMoney: { a: -33413.22, b: -33307.49, t: 10590.28 } })
  })
})

describe('Flujo de efectivo en 3D · ¿y si…?', () => {
  it('cada operación mueve una tubería, y solo la venta cambia el beneficio', () => {
    const c = buildCash(TALLER), start = { flows: c.flows, profit: 75619.15 }
    for (const op of operations(c)) {
      const s = play(start, op)
      expect(levelOf(c.opening, s.flows)).toBeCloseTo(c.closing + op.cash, 2)
      expect(s.profit === start.profit, op.id).toBe(op.id !== 'sale')
    }
    expect(c.flows.neg).toBe(64860)
  })
})

describe('Flujo de efectivo en 3D · textos', () => {
  it('cada parada, tubería y operación tiene sus textos, en los dos idiomas', () => {
    for (const d of [es, en]) {
      for (const k of [...DIRECT, ...INDIRECT, { key: DEND }, { key: IEND }].map((s) => s.key)) expect(d.c3d.stop[k]?.n && d.c3d.stop[k]?.m && d.c3d.stop[k]?.d, k).toBeTruthy()
      for (const { key } of PIPES) expect(d.c3d.pipe[key]?.n && d.c3d.pipe[key]?.d, key).toBeTruthy()
      for (const { id } of operations(buildCash(TALLER))) expect(d.c3d.op[id]?.n && d.c3d.op[id]?.d, id).toBeTruthy()
    }
  })
  it('ningún paso deja un hueco sin rellenar, con cualquier combinación de signos', () => {
    const signs = [-5, 0, 5], odd = []
    for (const a of signs) for (const b of signs) for (const c of signs) for (const x of signs) {
      odd.push(data({ opening: x, d: [a, b, c], i: [a, b, c], direct: { DA1: a }, indirect: { IA1: x, IA2a: b > 0 ? 5 : 0, IA2c: c, IA3a: x, IA3b: a, IA3d: b, IA4a: a - 2 * x - (b > 0 ? 5 : 0) - c - a - b } }))
    }
    for (const d of [es, en]) for (const o of [...ALL, ...odd]) for (const s of story(buildCash(o))) {
      const vars = { ...s.money, ...s.signedMoney, s: 'x', e: s.entry ?? '' }
      for (const x of [d.c3d.head[s.title], d.c3d.kicker[s.id], ...s.text.map((k) => d.c3d.text[k])]) {
        expect(x, `${s.id} ${s.title} ${s.text}`).toBeTruthy()
        expect(fill(x, vars)).not.toMatch(/\{|undefined|NaN/)
      }
    }
  })
})
