import { describe, it, expect } from 'vitest'
import { arrivalBars, bankCheck, cancelDate, cancelOutcome, cancelRate, closeForm, closeOk, closePayload, defaultCut, forecastNights, isFirm, isPace, lastDay, onTheBooks, tillCheck, worstLight } from '../src/bookings'
import { friendlyError } from '../src/errors'
import es from '../src/i18n/es'
import en from '../src/i18n/en'

// v1.7.0 · Reservas futuras y cierre del día (ADR 0118): las mismas cifras de julio que comprueba la fase 127
const CURVES = { tour_operator: 100, direct: 70, online_agency: 40 }
const stay = (segment, nights, booked_on, more) => ({ segment, rooms: nights, check_in: '2026-07-10', check_out: '2026-07-11', booked_on, ...more })
const JULY = [stay('tour_operator', 1196, '2026-03-01'),
  stay('direct', 568, '2026-05-20'), stay('direct', 60, '2026-06-10'), stay('direct', 269, '2026-06-25'),
  stay('online_agency', 135, '2026-06-01'), stay('online_agency', 45, '2026-06-14'), stay('online_agency', 269, '2026-07-02')]

describe('reservas en firme', () => {
  it('el 15 de junio: 2.004 en firme, 105 en 7 días y 2.543 previstas', () => {
    const o = onTheBooks(JULY, '2026-06-15', '2026-07-01', CURVES)
    expect(o.total).toEqual({ final: 2542, firm: 2004, pace: 105, forecast: 2543 })
    expect(o.segments.map((x) => [x.segment, x.firm, x.pace, x.forecast])).toEqual([['tour_operator', 1196, 0, 1196], ['direct', 628, 60, 897], ['online_agency', 180, 45, 450]])
  })
  it('previsión = en firme ÷ proporción; sin proporción, lo que hay', () => expect([forecastNights(628, 70), forecastNights(180, 40), forecastNights(598, 70), forecastNights(158, 40), forecastNights(12, null)]).toEqual([897, 450, 854, 395, 12]))
  it('la reserva del mismo día no cuenta, y la anulada cuenta hasta anularse', () => {
    expect([isFirm({ booked_on: '2026-06-15' }, '2026-06-15'), isFirm({ booked_on: '2026-06-14' }, '2026-06-15')]).toEqual([false, true])
    const s = { booked_on: '2026-06-16', cancelled_on: '2026-07-06' }
    expect(['2026-06-15', '2026-07-06', '2026-07-07'].map((d) => isFirm(s, d))).toEqual([false, true, false])
  })
  it('el ritmo son los siete días anteriores', () => expect(['2026-06-07', '2026-06-08', '2026-06-14'].map((booked_on) => isPace({ booked_on }, '2026-06-15'))).toEqual([false, true, true]))
  it('una fecha posterior a las llegadas no es una previsión', () => expect(onTheBooks(JULY, '2026-07-02', '2026-07-01', CURVES)).toBeNull())
  it('las fechas que propone', () => expect([defaultCut('2026-07-01'), defaultCut('2026-01-01'), lastDay('2026-02-01'), lastDay('2028-02')]).toEqual(['2026-06-15', '2025-12-15', '2026-02-28', '2028-02-29']))
  it('las barras: un día cada una y el más alto llena el alto', () => {
    const bars = arrivalBars([{ day: '2026-07-01', nights: 80, segments: { direct: 20, tour_operator: 60 } }, { day: '2026-07-04', nights: 40, segments: { direct: 40 } }], '2026-07-01')
    expect(bars).toHaveLength(31)
    expect(bars[0].parts).toEqual([{ segment: 'tour_operator', y: 25, h: 75 }, { segment: 'direct', y: 0, h: 25 }])
    expect([bars[1].nights, bars[3].parts[0].h]).toEqual([0, 50])
  })
})

describe('anular', () => {
  const s = { check_in: '2026-07-22', deposit: 336, booked_on: '2026-06-19' }
  it('con más de 7 días se devuelve con su IGIC', () => expect(cancelOutcome(s, '2026-07-14', 7, 7)).toEqual({ kind: 'refunded', daysLeft: 8, tax: 23.52, retained: 0, refund: 359.52 }))
  it('con 7 o menos se retiene, y solo se devuelve el IGIC', () => expect(cancelOutcome(s, '2026-07-15', 7, 7)).toEqual({ kind: 'retained', daysLeft: 7, tax: 23.52, retained: 336, refund: 23.52 }))
  it('sin depósito no pasa nada', () => expect(cancelOutcome({ ...s, deposit: 0 }, '2026-07-20', 7, 7)).toMatchObject({ kind: 'free', refund: 0 }))
  it('la tasa: 70 de 2.612, el 2,68 %', () => expect([cancelRate(70, 2542), cancelRate(0, 0)]).toEqual([2.68, null]))
  it('la fecha que propone no se sale de la reserva', () => expect([cancelDate(s, '2026-07-01'), cancelDate(s, '2027-01-01'), cancelDate(s, '2026-01-01')]).toEqual(['2026-07-01', '2026-07-22', '2026-06-19']))
})

describe('el cierre del 15 de julio', () => {
  it('la caja: faltan 50 € y van a la 678', () => expect(tillCheck(663.4, 400, 213.4)).toEqual({ cash: 263.4, difference: -50, light: 'red', account: '678' }))
  it('si sobra, a la 778; si cuadra, verde', () => expect([tillCheck(663.4, 400, 270).account, tillCheck(663.4, 400, 263.4).light, tillCheck(100, 50, 20, 30).difference]).toEqual(['778', 'green', 0]))
  it('el banco: 1.250,00 menos 5,00', () => expect([bankCheck(1250, 5, 1245), bankCheck(1250, 5, null), bankCheck(1250, 5, 1235).light]).toEqual([{ expected: 1245, difference: 0, light: 'green' }, { expected: 1245, difference: null, light: 'none' }, 'red']))
  it('manda el peor', () => expect([worstLight(['green', 'red', 'green']), worstLight(['none', 'green', 'none']), worstLight(['none'])]).toEqual(['red', 'green', 'none']))
  it('el formulario: lo vacío no se cambia', () => {
    const f = closeForm({ bank: { source: 'typed', received: 1245 }, note: null })
    expect(f).toEqual({ counted: '', card: '', feePct: '', bank: '1245', note: '' })
    expect(closePayload('e', '2026-07-15', { ...f, counted: '213,40' })).toEqual({ company_id: 'e', date: '2026-07-15', note: null, cash_counted: 213.4, card: null, card_fee_pct: null, bank_received: 1245 })
    expect([closeOk(f), closeOk({ ...f, bank: '' }), closeOk({ ...f, counted: '-3' }), closeOk({ ...f, bank: 'x' })]).toEqual([true, false, false, false])
  })
})

describe('los textos', () => {
  const t = (k) => k.split('.').reduce((o, x) => o?.[x], es) ?? k
  it('cada error nuevo se explica', () => {
    for (const m of ['The cut-off date goes before the first arrivals of the month (01/07/2026)', 'Stay DIR-1 is already invoiced: it cannot be cancelled', 'From the check-in date on it is a no-show, not a cancellation (01/01/2027)', 'The card cannot be more than the sales of the day (663.40)', 'There are no sales on 05/01/2027: register the till first'])
      expect(friendlyError(m, t).title, m).not.toBe(m)
    expect(friendlyError('The card cannot be more than the sales of the day (663.40)', t).hint).toContain('663,40')
  })
  // AF-149 · la idea del flujo de efectivo en 3D solo habla de ese informe
  it('AF-149: «No hay más en este informe»', () => {
    expect(es.c3d.text.idea).toMatch(/No hay más en este informe\.$/)
    expect(en.c3d.text.idea).toMatch(/in this report\.$/)
  })
})
