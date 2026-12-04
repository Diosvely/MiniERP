import { describe, expect, it } from 'vitest'
import { accountState, available, buildForecast, cashWarning, ibanBlocks, kindsFor, parseAmount, parseStatementCsv, selectionState, STATEMENT_TEMPLATE } from './treasury'
import es from './i18n/es'
import en from './i18n/en'

describe('Tesorería I (v0.62.0)', () => {
  it('el tipo de ficha sale del prefijo de la cuenta', () => {
    expect(kindsFor('57000001')).toEqual(['cash'])
    expect(kindsFor('57200003')).toEqual(['bank'])
    expect(kindsFor('52010001')).toEqual(['credit_line'])
    expect(kindsFor('43000001')).toEqual([])
  })
  it('la caja en negativo es un error; el banco en descubierto, un aviso', () => {
    expect(accountState('cash', -10, 0).level).toBe('error')
    expect(accountState('cash', 10, 0).level).toBe('ok')
    expect(accountState('bank', -500, 1000).key).toBe('overdraft')
    expect(accountState('bank', -1500, 1000).key).toBe('overLimit')
    expect(accountState('credit_line', -12000, 10000).key).toBe('overLimit')
    expect(accountState('credit_line', -8000, 10000).level).toBe('ok')
  })
  it('lo disponible suma el descubierto o lo que queda de la póliza', () => {
    expect(available('cash', 300, 0)).toBe(300)
    expect(available('bank', -200, 1000)).toBe(800)
    expect(available('credit_line', -8000, 10000)).toBe(2000)
  })
  it('el aviso de cash_check y el IBAN en bloques', () => {
    expect(cashWarning({ warning: null })).toBeNull()
    expect(cashWarning({ warning: 'cash_negative', blocked: true, after: -5, limit: 0 })).toEqual({ key: 'cash_negative', blocked: true, after: -5, limit: 0 })
    // G1 (v0.62.1): en modo guiado no se bloquea, solo avisa
    expect(cashWarning({ warning: 'cash_negative', blocked: false, after: -5, limit: 0 }).key).toBe('cash_negative_guided')
    expect(ibanBlocks('ES0012345678901234567890')).toBe('ES00 1234 5678 9012 3456 7890')
  })
  it('los textos existen en los dos idiomas', () => {
    for (const d of [es, en]) {
      expect(d.nav.treasury.label).toBeTruthy()
      for (const k of ['cash_negative', 'cash_negative_guided', 'over_limit']) expect(d.tre.warn[k]).toContain('{x}')
      for (const k of ['collections', 'manual_in', 'payments', 'loans', 'tax', 'withholdings', 'social_security', 'payroll', 'corporate_tax', 'manual_out'])
        expect(d.fc.line[k]).toBeTruthy()
      for (const k of ['delay', 'due']) expect(d.fc.mode[k]).toBeTruthy()
      expect(d.fc.short).toContain('{n}')
      for (const k of ['cash', 'bank', 'credit_line']) expect(d.tre.kinds[k]).toBeTruthy()
      expect(d.adv.deduct).toContain('{n}')
      expect(d.pay.cancelledOn).toContain('{d}')
    }
  })
})

describe('Previsión a 13 semanas (v0.62.1)', () => {
  const rows = [
    { week_no: 0, line: 'opening', amount: 1000 },
    { week_no: 0, line: 'credit', amount: 500 },
    { week_no: 0, line: 'overdue_collections', amount: 535, doc: 'F-1', partner: 'Delta', flow_date: '2026-11-20' },
    { week_no: 1, line: 'payments', amount: -300, flow_date: '2026-12-02' },
    { week_no: 2, line: 'collections', amount: 200, flow_date: '2026-12-10' },
    { week_no: 2, line: 'manual', amount: -1200, flow_date: '2026-12-10' },
    { week_no: 3, line: 'manual', amount: 50, flow_date: '2026-12-15' },
    { week_no: 5, line: 'payroll', amount: -100, estimated: true, flow_date: '2026-12-31' },
    { week_no: 14, line: 'tax', amount: -999, flow_date: '2027-03-01' },
  ]
  it('las semanas empiezan en lunes y son 13', () => {
    const fc = buildForecast(rows, '2026-12-02')
    expect(fc.weeks).toHaveLength(13)
    expect(fc.weeks[0].start).toBe('2026-11-30')
    expect(fc.weeks[12].start).toBe('2027-02-22')
  })
  it('lo vencido sin cobrar no se suma (H1) y las manuales se separan en entradas y salidas', () => {
    const fc = buildForecast(rows, '2026-12-02')
    expect(fc.overdue).toBe(535)
    expect(fc.opening).toBe(1000)
    expect(fc.lines.manual_out.values[1]).toBe(-1200)
    expect(fc.lines.manual_in.values[2]).toBe(50)
    expect(fc.lines.payroll.estimated[4]).toBe(true)
    expect(fc.lines.tax).toBeUndefined()
    expect(fc.closing.slice(0, 5)).toEqual([700, -300, -250, -250, -350])
    expect(fc.available[1]).toBe(200)
  })
  it('la alarma: la primera semana bajo cero, cubierta o no por el crédito', () => {
    expect(buildForecast(rows, '2026-12-02').firstShort).toMatchObject({ n: 2, covered: true, closing: -300 })
    const sin = buildForecast(rows.filter((r) => r.line !== 'credit'), '2026-12-02')
    expect(sin.firstShort).toMatchObject({ n: 2, covered: false, available: -300 })
    expect(buildForecast([{ line: 'opening', amount: 10 }], '2026-12-02').firstShort).toBeNull()
  })
})

describe('Conciliación bancaria (v0.62.2)', () => {
  it('lee importes y fechas en los dos formatos', () => {
    expect(parseAmount('-1.234,56')).toBe(-1234.56)
    expect(parseAmount('1234.5')).toBe(1234.5)
    expect(parseAmount('15 €')).toBe(15)
  })
  it('la plantilla CSV propia: salta la cabecera y avisa de las filas malas', () => {
    const r = parseStatementCsv(STATEMENT_TEMPLATE)
    expect(r.errors).toEqual([])
    expect(r.lines).toEqual([
      { booking_date: '2026-11-05', concept: 'Transferencia recibida', amount: 1070, value_date: '2026-11-05', reference: 'F-1' },
      { booking_date: '2026-11-30', concept: 'Comisión de mantenimiento', amount: -15, value_date: null, reference: null },
    ])
    expect(parseStatementCsv('2026-11-01,Abono,abc\nmal;x;1').errors.map((e) => e.row)).toEqual([1, 2])
  })
  it('se empareja si las sumas coinciden; sin banco, solo apuntes que se anulan', () => {
    expect(selectionState([{ amount: -2140 }], [{ amount: -2140 }]).ok).toBe(true)
    expect(selectionState([{ amount: 1500 }], [{ amount: 1000 }, { amount: 500 }]).ok).toBe(true)
    expect(selectionState([{ amount: -2104 }], [{ amount: -2140 }])).toMatchObject({ ok: false, diff: 36 })
    expect(selectionState([], [{ amount: -2140 }, { amount: 2140 }]).ok).toBe(true)
    expect(selectionState([], [{ amount: -321 }]).ok).toBe(false)
  })
  it('los textos en los dos idiomas', () => {
    for (const d of [es, en]) {
      expect(d.nav.treasury.label).toBeTruthy()
      expect(d.tre.tab.reconcile).toBeTruthy()
      for (const k of ['bank', 'ledgerIn', 'ledgerOut', 'bankOnly', 'adjusted', 'books', 'difference']) expect(d.rec.r[k]).toBeTruthy()
      expect(d.rec.practiceLabel).toMatch(/ficticios|fictitious/)
      expect(d.tre.kinds.bank).toMatch(/banco|Bank account/)
    }
  })
})
