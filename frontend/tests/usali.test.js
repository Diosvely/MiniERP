import { describe, it, expect } from 'vitest'
import { LINES, TERMS, diff, groups, lineOf, pctOf, scheduleRows, sectionOf, sheet, tone, valueAt } from '../src/usali'
import { friendlyError } from '../src/errors'
import es from '../src/i18n/es'
import en from '../src/i18n/en'

// v1.11.0 · Informe USALI (ADR 0122): las mismas reglas y las mismas cifras de julio que comprueba la fase 131
describe('a qué línea va cada cuenta', () => {
  it('manda el departamento', () => {
    expect(lineOf('64000003', 'undistributed', 'property_maintenance')).toBe('property_maintenance')
    expect(lineOf('70500001', 'operating', 'rooms')).toBe('rooms')
  })
  it('amortización, intereses e impuesto sobre beneficios, siempre debajo del EBITDA', () => {
    expect(['68100000', '69100000', '79100000'].map((a) => lineOf(a, 'operating', 'rooms'))).toEqual(['depreciation', 'depreciation', 'depreciation'])
    expect(['66200000', '76900000', '69700000'].map((a) => lineOf(a))).toEqual(['interest', 'interest', 'interest'])
    expect(['63000000', '63300000'].map((a) => lineOf(a))).toEqual(['income_tax', 'income_tax'])
  })
  it('el no-show (75) sube a Ingresos varios; alquiler, seguro e IBI bajan; lo demás espera sin clasificar', () => {
    expect(lineOf('75900001', 'below_gop')).toBe('misc_income')
    expect(['62100000', '62500000', '63100000', '67800000'].map((a) => lineOf(a, 'below_gop'))).toEqual(['non_operating', 'non_operating', 'non_operating', 'non_operating'])
    expect(lineOf('62900000')).toBe('unassigned')
  })
  it('un departamento sin línea', () => expect([lineOf('60000000', 'operating'), lineOf('62900000', 'undistributed')]).toEqual(['other_operated', 'admin_general']))
})

describe('qué tipo de gasto es', () => {
  it('ingresos, personal y otros', () => expect(['70500001', '64900001', '62300001'].map((a) => sectionOf(a, 'rooms'))).toEqual(['revenue', 'labor', 'other']))
  it('las compras solo son coste de ventas donde se vende: los amenities de Habitaciones son otros gastos', () => expect([sectionOf('60000001', 'food_beverage'), sectionOf('60200001', 'rooms')]).toEqual(['cogs', 'other']))
})

describe('las cuentas de la pantalla', () => {
  const v = { m: 10863.01, mb: 18933.67, ytd: 97029.65 }
  it('el %: GOP de julio, 34,85 %; comida y bebida, 36 %', () => expect([pctOf(145182.16, 416594.71), pctOf(48423.95, 134510.96), pctOf(-70988, 416594.71), pctOf(5, 0)]).toEqual([34.85, 36, -17.04, null]))
  it('la diferencia con el presupuesto, al céntimo', () => expect([diff(v, 'm', 'mb'), diff(v, 'ytd', 'yb')]).toEqual([-8070.66, null]))
  it('gastar de más es malo; ganar de más, bueno', () => expect([tone(8070.66, 'down'), tone(-8070.66), tone(252), tone(0), tone(null)]).toEqual(['bad', 'bad', 'good', null, null]))
  it('sin año anterior no hay su columna; sin presupuesto, tampoco la diferencia', () => {
    expect(groups(['m', 'mb', 'ytd', 'yb']).map((g) => g.id)).toEqual(['month', 'ytd'])
    expect(groups(['m', 'mb', 'ytd', 'yb', 'mp', 'yp']).map((g) => g.id)).toEqual(['month', 'ytd', 'previous'])
    expect(groups(['m', 'ytd']).flatMap((g) => g.cols)).toEqual(['m', 'ytd'])
  })
})

describe('el Excel lleva las mismas cifras', () => {
  const rows = [{ code: 'food_beverage', values: { m: 10863.01, mb: 18933.67, ytd: 97029.65, yb: 105100.32 }, pct: { m: 2.61, mb: 4.54, ytd: 3.47, yb: 3.76 } }]
  const s = sheet(['m', 'mb', 'ytd', 'yb'], rows, (c) => c, (r) => r.code)
  it('importe, % como fracción y diferencia', () => expect(s.rows[0]).toEqual({ label: 'food_beverage', m: 10863.01, m_pct: 0.0261, mb: 18933.67, mb_pct: 0.0454, dm: -8070.66, ytd: 97029.65, ytd_pct: 0.0347, yb: 105100.32, yb_pct: 0.0376, dy: -8070.67 }))
  it('una columna por dato', () => expect(s.columns.map((c) => c.key)).toEqual(['label', 'm', 'm_pct', 'mb', 'mb_pct', 'dm', 'ytd', 'ytd_pct', 'yb', 'yb_pct', 'dy']))
  it('el anexo: cuentas, total de cada bloque y resultado', () => {
    const r = scheduleRows({ sections: [{ code: 'revenue', values: { m: 100 }, pct: { m: 100 }, lines: [{ account_no: '70500001', name: 'a', values: { m: 100 }, pct: {} }] }, { code: 'labor', values: { m: 40 }, pct: {}, lines: [] }], result: { values: { m: 60 }, pct: { m: 60 } } })
    expect(r.map((x) => [x.kind, x.code ?? x.account_no, valueAt(x, 'm'), x.better])).toEqual([['line', '70500001', 100, 'up'], ['total', 'revenue', 100, 'up'], ['total', 'labor', 40, 'down'], ['total', 'result', 60, 'up']])
  })
})

describe('los textos', () => {
  it('cada línea tiene su nombre en los dos idiomas y su término en inglés', () => {
    for (const l of [...LINES, 'revenue', 'departmental', 'gop', 'ebitda', 'reserve', 'ebitda_after', 'result']) { expect(es.us.line[l], l).toBeTruthy(); expect(en.us.line[l], l).toBeTruthy(); expect(TERMS[l], l).toBeTruthy() }
  })
  it('los errores se explican', () => {
    const t = (k) => k.split('.').reduce((o, x) => o?.[x], es) ?? k
    expect(friendlyError('An income account has no kind of cost: choose only its line', t).title).toBe('Una cuenta de ingresos no tiene tipo de gasto')
  })
})
