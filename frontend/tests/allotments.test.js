import { describe, expect, it } from 'vitest'
import { agingOf, allotmentNight, allotmentTotals, bucketOf, collectionDays, contractForm, contractNights, contractOk, contractPayload, firstDebtor, overdueItems, prepaidCompare } from '../src/allotments'

// v1.8.0 (ADR 0119): las mismas cifras que comprueba la fase 128 en SQL
describe('cupo · julio del hotel', () => {
  // 45 habitaciones por noche: 39 vendidas del 1 al 18 y 38 del 19 al 31
  const july = (date) => Array.from({ length: 31 }, (_, i) => ({ rooms: 45, ...allotmentNight(45, i < 18 ? 39 : 38, `2026-07-${String(i + 1).padStart(2, '0')}`, 14, date) }))
  it('1.395 noches, 1.196 vendidas, 199 liberadas y un uso del 85,73 %', () => {
    expect(allotmentTotals(july('2026-07-31'))).toEqual({ allotted: 1395, sold: 1196, released: 199, held: 0, use: 85.73 })
  })
  it('antes de la fecha de liberación siguen guardadas; ese día vuelven al hotel', () => {
    expect(allotmentTotals(july('2026-06-16'))).toMatchObject({ released: 0, held: 199 })
    expect(allotmentTotals(july('2026-06-17'))).toMatchObject({ released: 6, held: 193 })
    expect(allotmentTotals(july('2026-07-01'))).toMatchObject({ released: 90, held: 109 })
    expect(allotmentTotals(july('2026-07-17'))).toMatchObject({ released: 199, held: 0 })
  })
  it('vender de más no pasa del 100 %, y sin cupo no hay uso', () => {
    expect(allotmentNight(45, 50, '2026-07-01', 14, '2026-07-01')).toEqual({ sold: 45, released: 0, held: 0 })
    expect(allotmentTotals([]).use).toBeNull()
  })
})

describe('antigüedad', () => {
  it('cada factura, en su tramo', () => {
    const at = (due) => bucketOf(due, '2026-09-30')
    expect(['2026-10-30', '2026-09-30', '2026-09-29', '2026-08-31', '2026-08-30', '2026-08-01', '2026-07-31', '2026-07-02', '2026-07-01'].map(at))
      .toEqual(['not_due', 'not_due', 'd1_30', 'd1_30', 'd31_60', 'd31_60', 'd61_90', 'd61_90', 'd90_plus'])
  })
  it('el turoperador al 30-09, con y sin la factura de ese mismo día', () => {
    const open = [{ due_date: '2026-09-29', pending: 30349.6 }, { due_date: '2026-10-30', pending: 238824 }]
    expect(agingOf(open, '2026-09-30')).toEqual({ not_due: 238824, d1_30: 30349.6, d31_60: 0, d61_90: 0, d90_plus: 0 })
    expect(agingOf([...open, { due_date: '2026-11-29', pending: 203963.4 }], '2026-09-30').not_due).toBe(442787.4)
  })
  it('periodo medio de cobro', () => {
    expect(collectionDays(473137, 673137, 92)).toBe(64.7)
    expect(collectionDays(10, 0, 30)).toBeNull()
  })
  it('solo se reclama lo vencido, de lo más antiguo a lo más nuevo, y se abre con quien más debe fuera de plazo', () => {
    expect(overdueItems([{ due_date: '2026-09-20', days_overdue: 10, pending: 1 }, { due_date: '2026-10-30', days_overdue: 0, pending: 5 }, { due_date: '2026-09-01', days_overdue: 29, pending: 2 }]).map((i) => i.pending)).toEqual([2, 1])
    expect(firstDebtor([{ partner_id: 'a', total: 900, not_due: 900 }, { partner_id: 'b', total: 50, not_due: 10 }])).toBe('b')
    expect(firstDebtor([])).toBeNull()
  })
})

describe('tarjeta virtual · 10 noches a 130, 18 % y 1,5 %', () => {
  const x = prepaidCompare(10, 130, 18, 7, 1.5)
  it('se factura el neto y el banco se queda su comisión', () => {
    expect(x.netPrice).toBe(106.6)
    expect(x.virtual_card).toEqual({ revenue: 1066, commission: 0, fee: 17.11, result: 1048.89, tax: 74.62, invoice: 1140.62, bank: 1123.51 })
  })
  it('en el hotel, la misma estancia deja 1.066 y la diferencia es la comisión del banco', () => {
    expect(x.hotel).toEqual({ revenue: 1300, commission: 234, fee: 0, result: 1066, tax: 91, invoice: 1391, bank: 1157 })
    expect(Math.round((x.hotel.result - x.virtual_card.result) * 100)).toBe(1711)
  })
})

describe('formulario del contrato', () => {
  const f = { ...contractForm(null), partner: 'p', from: '2026-07-01', to: '2026-07-31', rooms: '45', lines: [{ bundle: 'TI', price: '180' }] }
  it('completo, cuenta sus noches y manda números', () => {
    expect(contractOk(f)).toBe(true)
    expect(contractNights(f)).toBe(1395)
    expect(contractPayload('c', f)).toMatchObject({ company_id: 'c', rooms: 45, release_days: 14, code: null, lines: [{ bundle: 'TI', price: 180 }] })
  })
  it('no deja guardar lo que SQL rechazaría', () => {
    for (const bad of [{ partner: '' }, { to: '2026-06-30' }, { rooms: '0' }, { rooms: '4,5' }, { release: '400' }, { lines: [{ bundle: '', price: '' }] }, { lines: [{ bundle: 'TI', price: '0' }] }, { lines: [{ bundle: 'TI', price: '1' }, { bundle: 'TI', price: '2' }] }])
      expect(contractOk({ ...f, ...bad }), JSON.stringify(bad)).toBe(false)
  })
})
