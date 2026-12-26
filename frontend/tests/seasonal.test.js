import { describe, expect, it } from 'vitest'
import { activeDays, callOk, callOrder, callUpOption, daysBetween, inactiveSince, monthPay, monthShare, nextStart, seniority, workedMonths, yearBar } from '../src/seasonal.js'

// v1.10.0 · fijos discontinuos (ADR 0121): las mismas fórmulas que la 0146, con las cifras del caso del hotel
const p = (start_date, end_date, status = 'ended') => ({ start_date, end_date, status })
const NAYRA = [2022, 2023, 2024, 2025].flatMap((y) => [p(`${y}-11-01`, `${y}-12-31`), p(`${y + 1}-01-01`, `${y + 1}-04-30`)]).concat(p('2026-11-01', '2026-12-31', 'called'))

describe('la antigüedad', () => {
  it('cuenta toda la relación: 4 años y 2 meses', () => {
    expect(seniority('2022-11-01', '2026-12-31')).toEqual({ years: 4, months: 2, days: 0 })
    expect(seniority('2022-11-07', '2026-12-31')).toEqual({ years: 4, months: 1, days: 24 })   // como age() en SQL
    expect(seniority('2022-12-05', '2026-12-31')).toEqual({ years: 4, months: 0, days: 27 })
    expect(seniority('2026-01-01', '2025-12-31')).toEqual({ years: 0, months: 0, days: 0 })
  })
  it('y, aparte, los días trabajados', () => {
    expect(activeDays(NAYRA, '2022-11-01', '2026-12-31')).toBe(786)
    expect(activeDays(NAYRA, '2026-01-01', '2026-12-31')).toBe(181)
    expect(activeDays(NAYRA, '2026-05-01', '2026-05-31')).toBe(0)
    expect(activeDays([p('2026-11-01', null, 'called'), p('2026-01-01', '2026-04-30', 'cancelled')], '2026-01-01', '2026-11-10')).toBe(10)
    expect(workedMonths(786)).toBe(26)
    expect(workedMonths(181)).toBe(6)
  })
})

describe('la nómina por días de actividad', () => {
  it('el mes entero, 1.691,67; desde el 15 de noviembre, 16 días de 30', () => {
    expect(monthPay(1450, 2)).toBe(1691.67)
    expect(daysBetween('2026-11-15', '2026-11-30')).toBe(16)
    expect([monthShare(1450, 16, 30), monthShare(241.67, 16, 30)]).toEqual([773.33, 128.89])
    expect(monthShare(1450, 30, 30)).toBe(1450)
    expect(monthShare(1450, 0, 31)).toBe(0)
  })
})

describe('el llamamiento', () => {
  it('va por antigüedad y, si empatan, por código', () => {
    const l = callOrder([{ code: 'PIS-08', start: '2022-12-05' }, { code: 'PIS-05', start: '2022-11-14' }, { code: 'PIS-04', start: '2022-11-14' }])
    expect(l.map((x) => x.code)).toEqual(['PIS-04', 'PIS-05', 'PIS-08'])
  })
  it('noviembre: faltan 300 horas, se llama a dos y cuesta 4.466,01', () => {
    const pool = [{ id: 'gara', hours: 160, pay: 1691.67 }, { id: 'acerina', hours: 160, pay: 1691.67 }, { id: 'otra', hours: 160, pay: 1691.67 }]
    expect(callUpOption({ missing: 300, pool, ss: 32 })).toMatchObject({ number: 2, hours: 320, gross: 3383.34, cost: 4466.01, left: 0 })
    expect(callUpOption({ missing: 300, pool: pool.slice(0, 1), ss: 32 })).toMatchObject({ number: 1, left: 140 })
    expect(callUpOption({ missing: 0, pool, ss: 32 })).toMatchObject({ number: 0, cost: 0 })
  })
  it('las fechas del formulario', () => {
    const f = { start: '2026-11-01', end: '2026-12-31', notice: '2026-10-15', number: '2' }
    expect(callOk(f)).toBe(true)
    expect(callOk({ ...f, end: '' })).toBe(true)
    for (const bad of [{ start: '' }, { notice: '2026-11-02' }, { end: '2026-10-31' }, { number: '0' }, { number: '1.5' }, { number: '' }]) expect(callOk({ ...f, ...bad })).toBe(false)
    expect(nextStart('2026-12-26')).toBe('2027-01-01')
  })
})

describe('la barra del año', () => {
  it('dibuja los dos periodos de 2026, sin los anulados', () => {
    const bars = yearBar([...NAYRA, p('2026-06-01', '2026-06-30', 'cancelled')], 2026)
    expect(bars.map((b) => [b.from, b.to])).toEqual([['2026-01-01', '2026-04-30'], ['2026-11-01', '2026-12-31']])
    expect(bars[0].left).toBe(0)
    expect(bars[1].left + bars[1].width).toBeCloseTo(100)
    expect(yearBar([p('2025-12-01', null, 'called')], 2026)[0].width).toBe(100)
  })
  it('desde cuándo está en inactividad', () => {
    expect(inactiveSince(NAYRA, '2026-07-01')).toBe('2026-05-01')
    expect(inactiveSince([], '2026-07-01')).toBe(null)
  })
})
