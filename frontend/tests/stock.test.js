import { describe, expect, it } from 'vitest'
import { balanceSteps, lotsText, periodTotals, stepPath, valuate, withTotal, materialChoices, materialMissing, materialTarget, purchaseAccountOf } from '../src/stock'

// v0.81.0 · El aceite de mayo del diseño (§3): las mismas cifras que la fase 104 en SQL
const MAY = [
  { id: 'c1', kind: 'purchase', qty: 600, amount: 3000 },
  { id: 'v1', kind: 'issue', qty: 400 },
  { id: 'c2', kind: 'purchase', qty: 500, amount: 2700 },
  { id: 'v2', kind: 'issue', qty: 450 },
  { id: 'd1', kind: 'return', qty: 10, returnOf: 'v2' },
  { id: 'r1', kind: 'count', counted: 255 },
]

describe('precio medio ponderado (§3.1)', () => {
  const k = valuate(MAY, 'average')
  it('recalcula el precio medio en la entrada: 5,285714', () => {
    expect(k[2].avgCost).toBe(5.285714)
    expect(k[2].balanceValue).toBe(3700)
  })
  it('el vale va al precio medio del momento: 2.378,57', () => {
    expect(k[1].value).toBe(2000)
    expect(k[3].value).toBe(2378.57)
    expect(k[3].balanceValue).toBe(1321.43)
  })
  it('la devolución vuelve al coste de la salida: 52,86', () => {
    expect(k[4].value).toBe(52.86)
    expect(k[4].avgCost).toBe(5.285714)
  })
  it('el recuento: −5 kg, 26,43; saldo 255 kg y 1.347,86', () => {
    expect(k[5].signedQty).toBe(-5)
    expect(k[5].value).toBe(26.43)
    expect(k[5].balanceQty).toBe(255)
    expect(k[5].balanceValue).toBe(1347.86)
  })
})

describe('FIFO (§3.2)', () => {
  const k = valuate(MAY, 'fifo')
  it('el vale toma de dos lotes: 200 × 5,00 + 250 × 5,40 = 2.350,00', () => {
    expect(k[3].value).toBe(2350)
    expect(k[3].lots.map((l) => [l.qty, l.cost])).toEqual([[200, 5], [250, 5.4]])
  })
  it('la devolución vuelve al lote de 5,40: 54,00', () => {
    expect(k[4].value).toBe(54)
    expect(k[4].lots).toEqual([{ lot: 1, qty: 10, cost: 5.4 }])
  })
  it('el recuento sale del lote de 5,40 y queda 255 × 5,40 = 1.377,00', () => {
    expect(k[5].value).toBe(27)
    expect(k[5].balanceValue).toBe(1377)
    expect(k[5].openLots).toEqual([{ id: 'c2', cost: 5.4, left: 255, qtyIn: 500 }])
  })
})

describe('comparación (§3.3)', () => {
  const a = periodTotals(valuate(MAY, 'average'))
  const f = periodTotals(valuate(MAY, 'fifo'))
  it('consumo 4.325,71 / 4.296,00; diferencia 26,43 / 27,00; final 1.347,86 / 1.377,00', () => {
    expect([a.consumption, a.differences, a.closing]).toEqual([4325.71, 26.43, 1347.86])
    expect([f.consumption, f.differences, f.closing]).toEqual([4296, 27, 1377])
  })
  it('el método no cambia el gasto total: los dos suman lo comprado (5.700,00)', () => {
    expect(a.total).toBe(5700)
    expect(f.total).toBe(5700)
    expect(a.purchases).toBe(5700)
  })
})

describe('rechazos y casos límite', () => {
  it('sin stock negativo: un vale de 300 kg con 255', () => {
    expect(() => valuate([...MAY, { id: 'v3', kind: 'issue', qty: 300 }], 'average')).toThrow(/Not enough stock/)
  })
  it('no se devuelve más de lo que salió', () => {
    expect(() => valuate([...MAY, { id: 'd2', kind: 'return', qty: 441, returnOf: 'v2' }], 'average')).toThrow(/More is returned/)
  })
  it('la salida que se lo lleva todo se lleva el saldo exacto', () => {
    const k = valuate([...MAY, { id: 'v4', kind: 'issue', qty: 255 }], 'average')
    expect(k.at(-1).value).toBe(1347.86)
    expect(k.at(-1).balanceValue).toBe(0)
  })
  it('si sobra en el recuento, entra al precio medio', () => {
    const k = valuate([...MAY, { id: 'r2', kind: 'count', counted: 256 }], 'average')
    expect(k.at(-1).value).toBe(5.29)
    expect(k.at(-1).avgCost).toBe(5.285714)
  })
})

describe('el gráfico del saldo', () => {
  const moves = [
    { date: '2026-05-03', balance_qty: '600' }, { date: '2026-05-10', balance_qty: '200' }, { date: '2026-05-15', balance_qty: '700' },
    { date: '2026-05-20', balance_qty: '250' }, { date: '2026-05-25', balance_qty: '260' }, { date: '2026-05-31', balance_qty: '255' },
  ]
  it('escalones desde el día 1 hasta fin de mes', () => {
    const p = balanceSteps(moves, 0, 31)
    expect(p[0]).toEqual({ day: 1, qty: 0 })
    expect(p.at(-1)).toEqual({ day: 32, qty: 255 })
    expect(p.find((x) => x.day === 15).qty).toBe(700)
  })
  it('el camino SVG llega a la altura máxima', () => {
    const { max, d } = stepPath(balanceSteps(moves, 0, 31), 31, 300, 80)
    expect(max).toBe(700)
    expect(d.startsWith('M ')).toBe(true)
  })
  it('totales de la base con su total y el texto de los lotes', () => {
    expect(withTotal({ consumption: '4325.71', differences: '26.43', closing_value: '1347.86' }).total).toBe(5700)
    expect(lotsText([{ qty: 200, cost: 5 }, { qty: 250, cost: 5.4 }], String, (c) => c.toFixed(2))).toBe('200 × 5.00 + 250 × 5.40')
  })
})

// v1.21.11 · ABONOS DEL PROVEEDOR (ADR 0142)
describe('abonos del proveedor y céntimos', () => {
  const mats = [{ id: 'a', code: 'M', name: 'Harina', unit: 'kg', purchase_account: '601' }, { id: 'b', code: 'N', name: 'Cajas', unit: 'unit', purchase_account: '602' }]
  it('la 6081 y la 6091 son de la 601; la 6080, de las mercaderías', () => {
    expect(['60100001', '60810001', '60910001', '60620001', '60800001', '60000001', ''].map(purchaseAccountOf)).toEqual(['601', '601', '601', '602', null, null, null])
  })
  it('en una compra, los materiales de su cuenta; en un abono, los que trajo la factura', () => {
    expect(materialChoices({ accountNo: '60100001', materials: mats }).map((x) => x.key)).toEqual(['M'])
    expect(materialChoices({ accountNo: '60810001', materials: mats })).toEqual([])
    const lines = [{ line_no: 1, material_id: 'a', quantity: 100, amount: 1000 }, { line_no: 2, material_id: 'b', quantity: 5, amount: 50 }]
    expect(materialChoices({ accountNo: '60810001', materials: mats, credit: true, lines }).map((x) => x.key)).toEqual(['M/1'])
    expect(materialChoices({ accountNo: '60910001', materials: mats, credit: true, lines: null }).map((x) => x.key)).toEqual(['M'])
  })
  it('una devolución lleva cantidad; una rebaja, no; y nada se queda a medias', () => {
    const c = materialChoices({ accountNo: '60810001', materials: mats, credit: true, lines: [{ line_no: 1, material_id: 'a', quantity: 100, amount: 1000 }] })
    expect(materialTarget(c, { material_key: 'M/1', credit_mode: 'return', quantity: '2,5' }, true)).toEqual({ material: 'M', quantity: 2.5, corrected_line_no: 1 })
    expect(materialTarget(c, { material_key: 'M/1', credit_mode: 'price', quantity: '2' }, true)).toEqual({ material: 'M', corrected_line_no: 1 })
    expect([{}, { material_key: 'M/1' }, { material_key: 'M/1', credit_mode: 'return' }, { material_key: 'M/1', credit_mode: 'price' }].map((l) => materialMissing(c, l, true, true))).toEqual(['material', 'mode', 'quantity', null])
    expect(materialMissing(materialChoices({ accountNo: '60100001', materials: mats }), { material_key: 'M' }, false)).toBe('quantity')
  })
  it('un vale devuelto entero, de uno en uno, deja el consumo en cero', () => {
    for (const method of ['average', 'fifo']) {
      const rows = valuate([{ id: 'c', kind: 'purchase', qty: 3, amount: 10 }, { id: 'v', kind: 'issue', qty: 3 }, ...[1, 2, 3].map((i) => ({ id: `d${i}`, kind: 'return', qty: 1, returnOf: 'v' }))], method)
      expect(rows.at(-1).balanceValue).toBe(10)
      expect(periodTotals(rows).consumption).toBe(0)
    }
  })
})
