import { describe, expect, it } from 'vitest'
import es from '../src/i18n/es.js'
import en from '../src/i18n/en.js'
import { fill } from '../src/balance3d.js'
import { CODES, END, STOPS, amountsOf, buildModel, knobs, per100, simulate, story, subtotal } from '../src/pyg3d.js'
import { BRIDGE_STEPS } from '../src/statementStory.js'

// v1.2.0 · La cuenta de resultados en 3D (ADR 0113). Importes de los casos del ERP, tal como los da erp.financial_statement
const rows = (o) => Object.entries(o).map(([code, amount]) => ({ code, amount }))
const model = (o) => buildModel(amountsOf(rows(o)))
const by = (m, id) => story(m).find((s) => s.id === id)

const TALLER = { P1: 120000, P4: -37000, P7: -4840, P8: -3000, P9: 1200, PA: 76360, P14: -740.85, PB: -740.85, PC: 75619.15, P18: -11342.87, PD: 64276.28 }
const SALSAS = { P1: 211970.91, P2: 5289.69, P4: -69539.12, P6: -69445.75, P7: -17142, P8: -14291.67, P11: -1250, PA: 45592.06,
  P13: 105.73, P14: -730.62, P15: 400, P16: 236.37, P17: -280, PB: -268.52, PC: 45323.54, P18: -8517.94, PD: 36805.6 }
const JABLE_MARZO = { P1: 48000, P4: -28000, P6: -27000, P7: -3050, P8: -6000, PA: -16050, PC: -16050, PD: -16050 }
const SIN_VENTAS = { P4: -5000, P7: -800, P8: -1857.49, PA: -7657.49, PC: -7657.49, PD: -7657.49 }
const IMPRENTA = { P1: 14300, P2: 8550, P4: -5700, P6: -8300, P7: -7450, PA: 1400, PC: 1400, PD: 1400 }
const ALL = [TALLER, SALSAS, JABLE_MARZO, SIN_VENTAS, IMPRENTA]

describe('PyG en 3D · la escalera', () => {
  it('termina en el resultado del informe, al céntimo', () => {
    for (const o of ALL) expect(model(o).result).toBe(o.PD)
  })
  it('cada parada empieza donde acaba la anterior', () => {
    for (const o of ALL) model(o).stops.forEach((s, i, l) => expect(s.from).toBe(i ? l[i - 1].to : 0))
  })
  it('las paradas son las de la cascada del informe, y las vacías no salen', () => {
    expect(STOPS.map((s) => s.key)).toEqual(BRIDGE_STEPS)
    expect(model(TALLER).stops.map((s) => s.key)).toEqual(['P1', 'P4', 'P7', 'P8', 'OTHER', 'PB', 'TAX'])
    expect(model(SIN_VENTAS).stops.map((s) => s.key)).toEqual(['P1', 'P4', 'P7', 'P8'])
  })
  it('si se baja de cero, dice cuánto, aunque al final gane', () => {
    expect(model(JABLE_MARZO)).toMatchObject({ low: -16050, top: 48000 })
    expect(model(IMPRENTA)).toMatchObject({ low: -7150, result: 1400 })
  })
  it('una partida que no conoce no se pierde', () => {
    expect(model({ P1: 100, PA: 80, PB: -5, PC: 75, PD: 70 }).result).toBe(70)
  })
  it('sin movimientos no hay nada que dibujar', () => {
    expect(amountsOf(rows({ P1: 0, PA: 0, PD: 0 }))).toEqual({})
  })
  it('los subtotales llevan el nombre del informe solo cuando lo son', () => {
    const m = model(TALLER)
    expect([...m.stops.map((s) => s.key), END].map((k) => subtotal(m, k))).toEqual(['sales', 'gross', 'left', 'left', 'operating', 'beforeTax', 'result', 'result'])
  })
})

describe('PyG en 3D · los pasos', () => {
  it('con ganancia, con pérdida y sin ventas', () => {
    expect(story(model(TALLER)).map((s) => s.id)).toEqual(['sales', 'goods', 'running', 'wear', 'bank', 'result', 'hundred', 'cash', 'sim'])
    expect(by(model(TALLER), 'running')).toMatchObject({ text: ['runningOther', 'left'], money: { x: 4840, y: 78160 } })
    expect(by(model(JABLE_MARZO), 'running').text).toEqual(['runningBoth', 'below'])
    expect(by(model(JABLE_MARZO), 'result').title).toBe('loss')
    expect(by(model(SIN_VENTAS), 'sales').title).toBe('noSales')
    expect(by(model(SIN_VENTAS), 'hundred')).toBeUndefined()
    expect(by(model(IMPRENTA), 'wear')).toMatchObject({ kicker: 'other', title: 'other' })   // sin amortización, no se habla de desgaste
  })
  it('si gana y no hay impuesto contabilizado, avisa', () => {
    expect(by(model(IMPRENTA), 'bank').text).toEqual(['noBankNoTax'])
    expect(by(model(JABLE_MARZO), 'bank').text).toEqual(['noBankNoTaxLoss'])
  })
  it('de cada 100 € vendidos', () => {
    expect(per100(model(TALLER), 64276.28)).toBeCloseTo(53.56, 2)
    expect(per100(model(SIN_VENTAS), -100)).toBeNull()
  })
})

describe('PyG en 3D · ¿y si…?', () => {
  it('sin tocar los mandos sale lo mismo, y las cifras de partida no cambian', () => {
    for (const o of ALL) {
      const a = amountsOf(rows(o)), copy = { ...a }
      expect(buildModel(simulate(a, {})).result).toBe(o.PD)
      simulate(a, { price: 10, goods: 5, team: 5, extra: 100 })
      expect(a).toEqual(copy)
    }
  })
  it('el impuesto va en proporción, y con pérdidas es cero', () => {
    const a = amountsOf(rows(TALLER))
    expect(buildModel(simulate(a, { price: -20 })).result).toBe(43876.28)   // 51.619,15 menos el 15 %
    expect(simulate(a, { extra: 100000 }).P18).toBe(0)
    expect(buildModel(simulate(a, { extra: 100000 })).result).toBe(-24380.85)
  })
  it('los mandos dependen de la empresa: sin género, el equipo; sin ventas, no hay precio', () => {
    expect(knobs(model(TALLER)).map((k) => k.id)).toEqual(['price', 'goods', 'extra'])
    expect(knobs(model({ P1: 322500, P6: -268800 })).map((k) => k.id)).toEqual(['price', 'team', 'extra'])
    expect(knobs(model(SIN_VENTAS)).map((k) => k.id)).toEqual(['goods', 'extra'])
  })
})

describe('PyG en 3D · textos', () => {
  it('cada parada tiene su nombre, su nombre corto y su explicación, en los dos idiomas', () => {
    for (const d of [es, en]) for (const k of [...STOPS.map((s) => s.key), END]) {
      const x = d.p3d.stop[k]
      expect(x?.n && x?.m && x?.d, k).toBeTruthy()
    }
  })
  it('ningún paso deja un hueco sin rellenar, tampoco en cuentas raras', () => {
    const odd = [{ P1: 100, P4: 20 }, { P1: 100, P6: 5, P7: -5 }, { P1: 100, P8: 3 }, { P1: 100, P9: 4, P12: -4 }, { P1: 100, P12: -4 }, { P1: 100, PB: 7, P13: 7 }, { P1: 100, P18: 9 }, { P1: 100, P7: -100 }, { P13: 5 }]
    for (const d of [es, en]) for (const o of [...ALL.map(model), ...odd.map((o) => buildModel(o))]) for (const s of story(o)) {
      const vars = { ...s.money, ...s.numbers, s: 'x' }
      for (const x of [d.p3d.head[s.title], d.p3d.kicker[s.kicker ?? s.id], ...s.text.map((k) => d.p3d.text[k])]) {
        expect(x, `${s.id} ${s.title} ${s.text}`).toBeTruthy()
        expect(fill(x, vars)).not.toMatch(/\{|undefined|NaN/)
      }
    }
  })
  it('todas las partidas del informe tienen parada', () => {
    for (let i = 1; i <= 18; i++) expect(CODES).toContain(`P${i}`)
  })
})
