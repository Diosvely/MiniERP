import { describe, expect, it } from 'vitest'
import es from '../src/i18n/es.js'
import en from '../src/i18n/en.js'
import { AREAS } from '../src/areas.js'
import { fill } from '../src/balance3d.js'
import { ASSETS, FUNDS, applyOp, buildTable, canApply, figuresOf, isEmpty, moved, operations, story, verdict } from '../src/together.js'

// v1.4.0 · Los tres informes juntos (ADR 0115). Importes de los casos del ERP, tal como los dan sus funciones
const rows = (o) => Object.entries(o).map(([code, amount]) => ({ code, amount }))
const data = ({ balance, pyg, opening = 0, closing }) => ({ balance: rows(balance), pyg: rows(pyg), check: { cash_opening: opening, cash_closing: closing } })
const totals = (b) => {   // las masas que da el informe, a partir de sus partidas
  const at = (p) => Math.round(Object.entries(b).filter(([k]) => k.startsWith(p)).reduce((a, [, v]) => a + v, 0) * 100) / 100
  return { ...b, AC: at('AC.'), ANC: at('ANC.'), PC: at('PC.'), PNC: at('PNC.'), PN: at('PN.') }
}
const TALLER = data({ closing: 129860, pyg: { P1: 120000, P4: -37000, P7: -4840, P8: -3000, P9: 1200, PA: 76360, P14: -740.85, PB: -740.85, PC: 75619.15, P18: -11342.87, PD: 64276.28 },
  balance: totals({ 'ANC.II': 37000, 'AC.I': 8000, 'AC.II.1': 21400, 'AC.V': 900, 'AC.VI': 129860, 'PN.A1.I': 60000, 'PN.A1.III': -850, 'PN.A2': 11100, 'PN.A1.VII': 64276.28, 'PNC.II.1': 24000, 'PNC.IV': 3700, 'PC.II.1': 6740.85, 'PC.IV.1': 16602, 'PC.IV.2': 11590.87 }) })
// El año siguiente sin cerrar el anterior: el Balance lleva los dos resultados en la misma partida
const DOS_AÑOS = data({ opening: 10590.28, closing: 10590.28, pyg: { P4: -7657.49, PA: -7657.49, PC: -7657.49, PD: -7657.49 },
  balance: totals({ 'ANC.II': 100000, 'AC.VI': 10590.28, 'PN.A1.I': 60000, 'PN.A1.VII': 29148.11, 'PC.IV.1': 21442.17 }) })
const ROJO = data({ opening: 5000, closing: -3000, pyg: { P1: 40000, P4: -30000, P6: -32000, PA: -22000, PC: -22000, PD: -22000 },
  balance: totals({ 'ANC.II': 18000, 'AC.I': 6000, 'AC.II.1': 4500, 'AC.VI': -3000, 'PN.A1.I': 3000, 'PN.A1.VII': -22000, 'PNC.II.1': 24000, 'PC.II.1': 2500, 'PC.IV.1': 18000 }) })
const SIN_RESULTADO = data({ closing: 5000, pyg: {}, balance: totals({ 'AC.VI': 5000, 'PN.A1.I': 5000 }) })
const ALL = [TALLER, DOS_AÑOS, ROJO, SIN_RESULTADO]
const cents = (x) => Math.round(x * 100)
const by = (d, id) => story(buildTable(figuresOf(d))).find((s) => s.id === id)

describe('Los tres informes · las cifras', () => {
  it('el Balance cuadra y el resultado es el de la cuenta de resultados', () => {
    for (const d of ALL) {
      const g = figuresOf(d), t = buildTable(g)
      expect(t.gap).toBe(0)
      expect(cents(g.income - g.costs)).toBe(cents(g.res))
      expect(t.cashGap).toBe(0)
    }
    expect(figuresOf(TALLER)).toMatchObject({ tank: 129860, cash: 129860, res: 64276.28, prior: 0, own: 70250, loan: 30740.85, pay: 31892.87, fixed: 37000, recv: 21400, stock: 8000, other: 900 })
  })
  it('separa lo de este año de lo que viene de otros', () => {
    expect(figuresOf(DOS_AÑOS)).toMatchObject({ res: -7657.49, prior: 36805.6 })
    expect(by(DOS_AÑOS, 'result')).toMatchObject({ title: 'resultMinus', text: ['resultMinus', 'priorPlus'], money: { x: 7657.49, y: 36805.6 } })
  })
  it('del resultado al dinero: los demás bloques explican toda la diferencia', () => {
    for (const d of ALL) {
      const g = figuresOf(d)
      expect(cents(g.prior + g.own + g.loan + g.pay - g.fixed - g.recv - g.stock - g.other)).toBe(cents(g.cash - g.res))
    }
  })
  it('si el dinero no es el mismo en los dos informes, lo dice', () => {
    const d = { ...TALLER, check: { cash_opening: 0, cash_closing: 129000 } }
    expect(buildTable(figuresOf(d)).cashGap).toBe(-860)
    expect(by(d, 'money').text).toEqual(['moneyGap'])
  })
  it('sin asientos no hay nada que enseñar', () => {
    expect(isEmpty(figuresOf(data({ closing: 0, pyg: {}, balance: {} })))).toBe(true)
    expect(isEmpty(figuresOf(SIN_RESULTADO))).toBe(false)
  })
})

describe('Los tres informes · la mesa', () => {
  it('las torres no tienen saltos y miden su total más los huecos', () => {
    for (const d of ALL) {
      const t = buildTable(figuresOf(d))
      for (const side of [t.left, t.right]) {
        side.parts.forEach((p, i) => { expect(p.to).toBeGreaterThanOrEqual(p.from); expect(cents(p.from)).toBe(i ? cents(side.parts[i - 1].to) : 0) })
        const holes = side.parts.filter((p) => p.hole)
        expect(cents(side.top - side.total)).toBe(cents(holes.reduce((a, p) => a - p.amount, 0)))
      }
    }
  })
  it('una pérdida es un hueco en el Balance y en los resultados', () => {
    const t = buildTable(figuresOf(ROJO))
    expect(t.partOf('res')).toMatchObject({ hole: true, amount: -22000 })
    expect(t.partOf('cash')).toMatchObject({ hole: true, amount: -3000 })
    expect(t.result.map((x) => x.key)).toEqual(['income', 'loss'])
  })
  it('si los ingresos y gastos no caben a la escala del Balance, la columna se corta y lo dice', () => {
    const g = { ...figuresOf(TALLER), income: 3780000, costs: 3715723.72 }, t = buildTable(g)
    expect(t.result.find((x) => x.key === 'costs').cut).toBe(true)
    expect(t.result.at(-1).to).toBeLessThanOrEqual(t.top)
    expect(buildTable(figuresOf(TALLER)).result.some((x) => x.cut)).toBe(false)
  })
})

describe('Los tres informes · ¿y si…?', () => {
  it('cada operación deja el Balance cuadrado y mueve los informes que dice', () => {
    for (const d of ALL) {
      const g = figuresOf(d), copy = { ...g }
      for (const op of operations(g)) {
        const after = applyOp(g, op), t = buildTable(after), m = moved(op)
        expect(t.gap, op.id).toBe(0)
        expect(cents(after.tank - g.tank), op.id).toBe(cents(m.cash))
        expect(cents(after.income - after.costs), op.id).toBe(cents(g.res + m.res))
      }
      expect(g).toEqual(copy)
    }
    expect(operations(figuresOf(TALLER)).map((o) => [o.id, verdict(o)])).toEqual([['sell', 'opAll'], ['invoice', 'opNoCash'], ['collect', 'opNoRes'], ['expense', 'opAll'],
      ['machine', 'opNoRes'], ['wear', 'opNoCash'], ['loan', 'opNoRes'], ['repay', 'opNoRes']])
  })
  it('nadie paga con un dinero que no tiene', () => {
    const g = figuresOf(ROJO), can = operations(g).filter((o) => canApply(g, o)).map((o) => o.id)
    expect(can).not.toContain('machine')
    expect(can).toContain('loan')
    expect(by(ROJO, 'noRes').op.id).toBe('loan')
  })
})

describe('Los tres informes · el menú y los textos', () => {
  it('es la primera pantalla de Informes', () => expect(AREAS.find((a) => a.id === 'reports').groups[0].items).toEqual(['together']))
  it('cada bloque, operación y paso tiene sus textos, en los dos idiomas y sin huecos', () => {
    for (const d of [es, en]) {
      for (const k of [...ASSETS, ...FUNDS]) expect(d.t3d.part[k]?.n && d.t3d.part[k].m && d.t3d.part[k].neg && d.t3d.part[k].d, k).toBeTruthy()
      for (const k of ['tank', 'gain', 'loss', 'income', 'costs']) expect(d.t3d.part[k]?.n && d.t3d.part[k].neg && d.t3d.part[k].d, k).toBeTruthy()
      for (const { id } of operations(figuresOf(TALLER))) expect(d.t3d.op[id]?.n && d.t3d.op[id].d, id).toBeTruthy()
      for (const o of ALL) for (const s of story(buildTable(figuresOf(o)))) for (const x of [d.t3d.head[s.title], d.t3d.kicker[s.id], ...s.text.map((k) => d.t3d.text[k])]) {
        expect(x, `${s.id} ${s.title} ${s.text}`).toBeTruthy()
        expect(fill(x, { ...s.money, ...s.signedMoney })).not.toMatch(/\{|undefined|NaN/)
      }
    }
  })
})
