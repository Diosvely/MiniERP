import { describe, expect, it } from 'vitest'
import es from '../src/i18n/es.js'
import en from '../src/i18n/en.js'
import { ratioText, ratioZone } from '../src/ratioCards.js'
import { GROUPS, HIGH, applyOp, boards, canApply, changes, count, figuresOf, isEmpty, lanes, operations, recompute, shown, story, toneOf, valueOf } from '../src/ratios3d.js'

// v1.5.0 · Los ratios en 3D (ADR 0116). Componentes de los casos del ERP, tal como los da erp.financial_ratios
const DEFS = [['WC', 'liquidity', 'eur', 0], ['CR', 'liquidity', 'ratio', 1.5, 2], ['QR', 'liquidity', 'ratio', 0.75, 1], ['CASH', 'liquidity', 'ratio', 0.1, 0.3],
  ['DEBT', 'solvency', 'ratio', 0.4, 0.6], ['AUT', 'solvency', 'ratio', 0.7, 1.5], ['SOLV', 'solvency', 'ratio', 1.5], ['DQ', 'solvency', 'ratio', null, 0.5], ['FINC', 'solvency', 'pct', null, 0.04],
  ['ROA', 'profitability', 'pct'], ['ROE', 'profitability', 'pct'], ['OPM', 'profitability', 'pct'], ['NPM', 'profitability', 'pct'], ['ATO', 'profitability', 'ratio'], ['EBITDA', 'profitability', 'eur'],
  ['DSO', 'activity', 'days', null, 60], ['DPO', 'activity', 'days', null, 60], ['DIO', 'activity', 'days'], ['CFO', 'cash', 'eur', 0], ['CFQ', 'cash', 'ratio', 1], ['CFD', 'cash', 'ratio']]
const base = DEFS.map(([code, grp, unit, ref_min = null, ref_max = null]) => ({ code, grp, unit, ref_min, ref_max }))
const F = (o) => ({ ac: 0, pc: 0, inv: 0, cash: 0, act: 0, pas: 0, pn: 0, fin: 0, sales: 0, ebit: 0, profit: 0, ebitda: 0, cust: 0, supp: 0, procur: 0, cfo: 0, ...o })
const TALLER = F({ ac: 160160, pc: 38449.98, inv: 8000, cash: 129860, act: 197160, pas: 62633.72, pn: 134526.28, fin: 740.85, sales: 120000, ebit: 76360, profit: 64276.28, ebitda: 79360, cust: 21400, supp: 16050, procur: 37000, cfo: 64860 })
// Vende seis veces lo que tiene · no tiene ventas y pierde · apenas debe · debe más de lo que tiene, con el almacén en negativo
const SUPER = F({ ac: 364598, pc: 316961, inv: 123500, cash: 241098, act: 616598, pas: 316961, pn: 299637, sales: 3780000, ebit: 130137, profit: 130137, ebitda: 166137, supp: 295056, procur: 2823752, cfo: 181098 })
const PIERDE = F({ ac: 236874, pc: 286711, inv: 8536, cash: 10590, act: 396478, pas: 306508, pn: 89970, ebit: -7657, profit: -7657, ebitda: -5800, cust: 202060, supp: 189639, procur: 5000, cfo: -1822 })
const APENAS = F({ ac: 60642, pc: 42, cash: 60000, act: 79842, pas: 42, pn: 79800, sales: 600, ebit: 600, profit: 600, ebitda: 600, cust: 642 })
const QUIEBRA = F({ ac: 4000, pc: 20000, inv: -500, cash: 1000, act: 10000, pas: 30000, pn: -20000, fin: 900, sales: 12000, ebit: -9000, profit: -9900, ebitda: -8000, cust: 3000, supp: 9000, procur: 6000, cfo: -7000 })
const VACIA = F({})
const ALL = { TALLER, SUPER, PIERDE, APENAS, QUIEBRA }
const rows = (f) => recompute(base, f)
const text = (o, path) => path.split('.').reduce((x, k) => x?.[k], o)

describe('Los ratios en 3D · las cifras', () => {
  it('da los mismos ratios que el ERP', () => {
    const erp = { WC: 121710.02, CR: 4.1654, QR: 3.9573, CASH: 3.3774, DEBT: 0.3177, AUT: 2.1478, SOLV: 3.1478, DQ: 0.6139, FINC: 0.0062, ROA: 0.3873, ROE: 0.4778, OPM: 0.6363, NPM: 0.5356, ATO: 0.6086, EBITDA: 79360, DSO: 65.0917, DPO: 158.3311, DIO: 78.9189, CFO: 64860, CFQ: 1.0091, CFD: 1.6869 }
    for (const [code, v] of Object.entries(erp)) expect([code, valueOf(code, TALLER)]).toEqual([code, v])
    expect(count(rows(TALLER))).toEqual({ ok: 5, out: 8, none: 8 })
  })
  it('las cifras salen de los componentes, sin perder nada', () => { for (const f of Object.values(ALL)) expect(figuresOf(rows(f))).toEqual({ ...f, profit: f.profit }) })
  it('lo que no tiene sentido no se calcula', () => {
    expect(valueOf('ROE', QUIEBRA)).toBeNull()      // patrimonio negativo
    expect(valueOf('CFQ', PIERDE)).toBeNull()       // sin beneficio
    expect(valueOf('OPM', PIERDE)).toBeNull()       // sin ventas
    expect(toneOf(null)).toBe('none')
  })
  it('sin movimientos no hay nada que enseñar', () => { expect(isEmpty(figuresOf(rows(VACIA)))).toBe(true); expect(isEmpty(TALLER)).toBe(false) })
})

describe('Los ratios en 3D · las maquetas', () => {
  it('ningún bloque se sale ni mide al revés', () => {
    for (const [name, f] of Object.entries(ALL)) for (const [id, b] of Object.entries(boards(f))) for (const q of b.blocks) {
      const where = `${name} ${id} ${q.key} ${q.kind}`
      expect(Number.isFinite(q.from) && Number.isFinite(q.to), where).toBe(true)
      expect(q.to, where).toBeGreaterThanOrEqual(q.from)
      expect(q.to, where).toBeLessThanOrEqual(HIGH + 0.001)
    }
  })
  it('las copias cuentan las veces que cabe', () => {
    const times = (f) => boards(f).liquidity.blocks.filter((q) => q.kind === 'copy').length
    expect(times(TALLER)).toBe(4)   // 4,17 veces: la primera y cuatro más, la última a medias
    expect(times(APENAS)).toBe(0)   // 1.443 veces: no se dibujan
    expect(boards(PIERDE).liquidity.blocks.filter((q) => q.name === 'gap')).toHaveLength(1)
  })
  it('las dos torres del endeudamiento miden igual si el patrimonio es positivo', () => {
    const top = (col) => Math.max(...boards(TALLER).solvency.blocks.filter((q) => q.col === col).map((q) => q.to))
    expect(top(0)).toBeCloseTo(top(1), 6)
  })
  it('los días que no caben en la regla se cortan', () => {
    expect(lanes(rows(TALLER))).toMatchObject({ max: 180, gate: 60 })
    expect(lanes(rows(PIERDE)).list.find((l) => l.code === 'DPO')).toMatchObject({ cut: true })
    expect(lanes(rows(APENAS)).list.map((l) => l.code)).toEqual(['DSO'])   // sin compras no hay días de pago ni de almacén
  })
})

describe('Los ratios en 3D · los pasos y el ¿Y si…?', () => {
  it('solo salen los pasos que tienen algo que contar', () => {
    expect(story(rows(TALLER)).map((s) => s.id)).toEqual(['hook', 'idea', 'liquidity', 'solvency', 'margin', 'yield', 'activity', 'cash', 'all', 'example', 'sim'])
    const still = story(rows(F({ ac: 100, pc: 50, cash: 100, act: 100, pas: 50, pn: 50 }))).map((s) => s.id)
    for (const id of ['margin', 'yield', 'activity', 'cash']) expect(still).not.toContain(id)
  })
  it('las frases cambian con las cifras', () => {
    const say = (f, id) => story(rows(f)).find((s) => s.id === id).text
    expect(say(PIERDE, 'idea')).toEqual(['ideaLess']); expect(say(PIERDE, 'liquidity')).toContain('short'); expect(say(PIERDE, 'margin')).toEqual(['noSales', 'red'])
    expect(say(APENAS, 'solvency')).toEqual(['ownsAll']); expect(say(QUIEBRA, 'solvency')).toEqual(['owesMore']); expect(say(QUIEBRA, 'yield')).toContain('noRoe')
    expect(say(QUIEBRA, 'liquidity')).toContain('stockNeg'); expect(say(PIERDE, 'cash')).toEqual(['cashOut']); expect(say(TALLER, 'activity')).toContain('late'); expect(say(PIERDE, 'activity')).toContain('overYear')
  })
  it('las operaciones dejan el Balance cuadrado', () => {
    for (const f of Object.values(ALL)) for (const op of operations(f)) {
      const g = applyOp(f, op), cents = (x) => Math.round(x * 100)
      expect(cents(g.act - g.pas - g.pn), op.id).toBe(cents(f.act - f.pas - f.pn))
    }
  })
  it('comprar una máquina al contado solo mueve la liquidez', () => {
    const op = operations(TALLER).find((o) => o.id === 'machine'), delta = changes(rows(TALLER), rows(applyOp(TALLER, op)))
    expect(delta).toEqual({ WC: -1, CR: -1, QR: -1, CASH: -1 })
  })
  it('nadie paga con un dinero que no tiene', () => {
    expect(canApply(PIERDE, operations(PIERDE).find((o) => o.id === 'machine'))).toBe(false)
    expect(canApply(SUPER, operations(SUPER).find((o) => o.id === 'collect'))).toBe(false)
  })
  it('una ficha solo cambia si cambia lo que se lee', () => {
    expect(shown({ value: 0.12345, unit: 'pct' })).toBe(0.123); expect(changes([{ code: 'CR', unit: 'ratio', value: 1.231 }], [{ code: 'CR', unit: 'ratio', value: 1.234 }])).toEqual({})
  })
})

describe('Los ratios en 3D · los textos', () => {
  it('todo lo que se puede enseñar tiene texto en los dos idiomas', () => {
    const keys = [...GROUPS.flatMap((g) => [`group.${g}`, `ask.${g}`]), ...DEFS.flatMap(([c]) => [`code.${c}`, `hint.${c}`]).filter((k) => !/hint\.(DSO|DPO|DIO)/.test(k)), ...operations(TALLER).flatMap((o) => [`op.${o.id}.n`, `op.${o.id}.d`])]
    for (const f of Object.values(ALL)) {
      for (const s of story(rows(f))) keys.push(`kicker.${s.id}`, ...(s.op ? [] : [`head.${s.id}`]), ...s.text.map((k) => `text.${k}`))
      for (const b of Object.values(boards(f))) keys.push(...b.cols.map((c) => `col.${c.name}`), ...b.blocks.filter((q) => q.name).map((q) => `block.${q.name}`))
    }
    for (const lang of [es, en]) for (const k of new Set(keys)) expect(typeof text(lang.r3d, k), k).toBe('string')
  })
  it('los valores y las zonas se leen igual que en la pantalla', () => {
    expect(ratioText(0.6363, 'pct', 'es')).toBe('63,6 %'); expect(ratioText(158.33, 'days', 'es', 'días')).toBe('158 días'); expect(ratioText(null, 'ratio', 'es')).toBe('—')
    expect(ratioZone({ ref_min: 1.5, ref_max: 2, unit: 'ratio' }, 'es')).toBe('1,50 – 2,00'); expect(ratioZone({ ref_max: 60, unit: 'days' }, 'es', 'días')).toBe('≤ 60 días'); expect(ratioZone({ unit: 'pct' }, 'es')).toBeNull()
  })
})
