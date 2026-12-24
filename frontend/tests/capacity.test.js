import { describe, expect, it } from 'vitest'
import es from '../src/i18n/es'
import en from '../src/i18n/en'
import { PARAMS, balance, bars, bonus, capacityHours, inverse, lost, options, overNorm, overtimeCost, overtimeRoom, paramForm, readParams, realHoursUnit, share, tempCost, tightest } from '../src/capacity'
import { friendlyError } from '../src/errors'
import { receiptCode } from '../src/nomina'

// v1.0.0 · Carga y capacidad (ADR 0111). El caso: Salsas, 15-03-2027. La base de datos hace las mismas cuentas en la fase 123.
const people = (n, before = 10) => Array.from({ length: n }, () => ({ before, hoursDay: 8, days: 11 }))
const caso = { left: 1670, capacity: 440, margin: 6.7, people: people(5), wage: 12, ss: 32, temp: { days: 11, hoursDay: 8, calendarDays: 17, severanceDays: 12, training: 1 } }
const real = realHoursUnit(410, 1330)

describe('la carga y la capacidad', () => {
  it('cinco personas, 8 horas y 11 días son 440 horas', () => expect(capacityHours(people(5))).toBe(440))
  it('con la norma faltan 94,40 horas', () => expect(balance({ left: 1670, hoursUnit: 0.32, capacity: 440 })).toEqual({ hours: 534.4, missing: 94.4, spare: 0 }))
  it('con el ritmo real faltan 74,81', () => expect(balance({ left: 1670, hoursUnit: real, capacity: 440 })).toEqual({ hours: 514.81, missing: 74.81, spare: 0 }))
  it('el día 1 no faltaba nada: 960 y 960', () => expect(balance({ left: 3000, hoursUnit: 0.32, capacity: 960 })).toEqual({ hours: 960, missing: 0, spare: 0 }))
  it('si sobra, se dice cuánto; sin nada hecho no hay ritmo real', () => {
    expect(balance({ left: 100, hoursUnit: 0.32, capacity: 40 })).toEqual({ hours: 32, missing: 0, spare: 8 })
    expect(realHoursUnit(0, 0)).toBeNull()
  })
})

describe('lo que cuesta cada salida', () => {
  it('horas extra: 95 son 1.881,00 y 75 son 1.485,00', () => expect([overtimeCost(95, 12, 125, 32), overtimeCost(75, 12, 125, 32), overtimeCost(15, 12, 125, 32)]).toEqual([1881, 1485, 297]))
  it('temporal: 1.393,92 más 53,65 de indemnización', () => expect(tempCost({ days: 11, hoursDay: 8, wage: 12, ss: 32, calendarDays: 17, severanceDays: 12 })).toEqual({ pay: 1393.92, severance: 53.65, total: 1447.57 }))
  it('no hacer nada: 1.375 cajas y 295 sin hacer', () => expect(lost({ left: 1670, hoursUnit: 0.32, capacity: 440, margin: 6.7 })).toEqual({ units: 295, amount: 1976.5 }))
  it('con la norma: +95,50 las extras y +231,93 el temporal', () => {
    const o = options({ ...caso, hoursUnit: 0.32 })
    expect(o.A).toMatchObject({ hours: 95, people: [19, 19, 19, 19, 19], fits: true, cost: 1881, result: 95.5 })
    expect(o.B).toMatchObject({ productive: 80, overtime: { hours: 15, cost: 297 }, cost: 1744.57, result: 231.93 })
  })
  it('con el ritmo real: 1.485,00 las extras. Contra lo que se perdería a ese ritmo, +143,10; el temporal, +180,53', () => {
    const o = options({ ...caso, hoursUnit: real })
    expect(o.C).toMatchObject({ units: 243, amount: 1628.1 })
    expect(o.A).toMatchObject({ hours: 75, cost: 1485, result: 143.1 })
    expect(o.B).toMatchObject({ overtime: { hours: 0 }, cost: 1447.57, result: 180.53 })
    expect(Math.round((1976.5 - o.A.cost) * 100) / 100).toBe(491.5)   // la cuenta del diseño: contra la pérdida de la norma
  })
})

describe('el tope de las horas extra', () => {
  it('quien lleva 75 solo admite 5 más', () => {
    expect(overtimeRoom({ before: 75, hoursDay: 8, days: 11 })).toBe(5)
    const o = options({ ...caso, hoursUnit: 0.32, people: [{ before: 75, hoursDay: 8, days: 11 }, ...people(4)] })
    expect(o.A).toMatchObject({ people: [5, 22.5, 22.5, 22.5, 22.5], fits: true, cost: 1881 })
  })
  it('si no cabe, lo dice y calcula lo que se queda sin hacer', () => expect(options({ ...caso, hoursUnit: 0.32, people: people(5, 75) }).A).toMatchObject({ hours: 95, covered: 25, fits: false, cost: 495 }))
  it('el descanso de 12 horas deja 4 al día', () => expect(overtimeRoom({ before: 0, hoursDay: 8, days: 1 })).toBe(4))
  it('se reparte sin perder horas', () => {
    expect(share(100, [50, 50, 50])).toEqual([33.34, 33.34, 33.32])
    expect(share(100, [5, 10, 0])).toEqual([5, 10, 0])
  })
})

describe('el plus', () => {
  it('48,75 cajas sobre la norma: 24,38 € y 32,18 € con Seguridad Social', () => expect(bonus({ units: 1330, normHours: 1330 * 0.32, hours: 410, perUnit: 0.5, ss: 32 })).toEqual({ over: 48.75, amount: 24.38, withSs: 32.18 }))
  it('por debajo de la norma no hay plus ni descuento', () => expect([overNorm(1000, 320, 400), overNorm(0, 0, 0)]).toEqual([0, 0]))
  it('en el recibo tiene su código y su nombre', () => {
    expect(receiptCode({ section: 'earning', concept: 'productivity_bonus' })).toBe('030')
    for (const d of [es, en]) expect(d.nomi.c.productivity_bonus && d.nomi.h.productivity_bonus && d.nomi.warn.provisional_rates && d.nom.warn.provisional_rates).toBeTruthy()
  })
})

describe('las pantallas', () => {
  it('las barras: lo cubierto y lo que falta sobre la más larga', () => {
    const b = bars({ capacity: 440, norm: { hours: 534.4, missing: 94.4 }, real: { hours: 514.81, missing: 74.81 } })
    expect(b.capacity).toBe(82.34)
    expect(b.readings.map((r) => [r.key, r.covered, r.gap])).toEqual([['norm', 82.34, 17.66], ['real', 82.34, 14]])
    expect(bars({ capacity: 960, norm: { hours: 960, missing: 0 }, real: null }).readings).toHaveLength(1)
  })
  it('con varios puestos se enseña el que va más justo', () => {
    const p = (post, capacity, hours) => ({ post, capacity, norm: { hours }, real: null })
    expect(tightest([p('socio', 80, 20), p('junior', 160, 185.33), p('senior', 160, 66)]).post).toBe('junior')
    expect(tightest([p('socio', 80, 20), p('senior', 160, 150)]).post).toBe('senior')
  })
  const settings = { overtime_pct: 125, overtime_cap: 80, overtime_warn: 70, rest_hours: 12, ss_pct: null, severance_days: 12, training_days: 1, temp_wage: null, bonus_per_unit: 0.5 }
  it('los números de las salidas: coma, vacío donde el programa sabe calcularlo, y los límites de la ley', () => {
    const f = paramForm(settings)
    expect(f).toMatchObject({ bonus_per_unit: '0,5', ss_pct: '' })
    expect(readParams(f)).toEqual({ values: settings, bad: [] })
    expect(readParams({ ...f, overtime_cap: '90', overtime_pct: '99', rest_hours: '', training_days: '1,5' }).bad).toEqual(['overtime_pct', 'overtime_cap', 'rest_hours', 'training_days'])
    expect(readParams({ ...f, overtime_cap: '60' }).bad).toEqual(['overtime_warn'])
  })
  it('cada número tiene su nombre y su ayuda, y la norma se da la vuelta', () => {
    for (const d of [es, en]) for (const k of PARAMS) expect(d.wf.params[k] && d.wf.params.h[k]).toBeTruthy()
    expect([inverse(3.125), inverse(0)]).toEqual([0.32, null])
  })
})

describe('los errores se explican', () => {
  const t = (k) => k.split('.').reduce((o, p) => o?.[p], es) ?? k
  it.each([
    ['Choose the person', 'Elige la persona'], ['Write the post', 'Escribe el puesto'], ['Check the hours per day (up to 12) and the hourly wage', 'horas al día'],
    ['The end date is before the start date', 'antes que la inicial'], ['An absence cannot be longer than a year: split it', 'pasar de un año'], ['Choose the reason: sick leave, holidays or leave', 'motivo'],
    ['There is no absence on those days', 'ninguna ausencia'], ['The norm must be greater than zero', 'mayor que cero'], ['Capacity parameter out of range: overtime_cap', 'Máximo de horas extra al año'],
  ])('%s', (message, text) => { expect(friendlyError({ message }, t, 'es').title).toContain(text) })
})
