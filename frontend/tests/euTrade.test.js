import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { EU_VAT, choosePeriod, correctedName, euNature, euNotices, euSupplyDate, periodName, proposedFor, validEuVat } from '../src/euTrade'
import { counts, overall } from '../src/cases'

const sql = readFileSync(new URL('../../database/migrations/0163_intra_eu_periods.sql', import.meta.url), 'utf8')

describe('operaciones con la Unión Europea (ADR 0139, fase 145)', () => {
  it('la forma del NIF-IVA es la misma que comprueba la base de datos', () => {
    const block = sql.slice(sql.indexOf('function erp.valid_eu_vat'), sql.indexOf("], '|')"))
    expect([...block.matchAll(/'([A-Z]{2}[^']*)'/g)].map((m) => m[1])).toEqual(EU_VAT)
    for (const ok of ['DE987654321', 'fr 12 345678901', 'NL123456789B01', 'EL123456789']) expect(validEuVat(ok), ok).toBe(true)
    for (const no of ['HOLA', 'DE12345678', 'ESB12345674', 'GB123456789', '', null]) expect(validEuVat(no), String(no)).toBe(false)
  })
  it('bienes o servicios, por la cuenta y por lo que dice el anticipo', () => {
    expect(['70000001', '70500001', '75900001', '70800001'].map((a) => euNature('sale', a))).toEqual(['goods', 'services', 'services', null])
    expect(['60000001', '60700001', '62300001', '20600001', '21300001', '20900001'].map((a) => euNature('purchase', a))).toEqual(['goods', 'services', 'services', 'services', 'goods', 'services'])
    expect([euNature('sale', '43800001', 'services'), euNature('sale', '43800001')]).toEqual(['services', 'goods'])
  })
  it('una entrega de bienes se declara el día 15 del mes siguiente, o antes si se factura antes (LIVA, art. 75.Uno.8.º)', () => {
    expect(euSupplyDate('2026-03-28', '2026-04-05')).toBe('2026-04-05')
    expect(euSupplyDate('2026-05-10', '2026-07-10')).toBe('2026-06-15')
    expect(euSupplyDate('2026-12-28', '2027-03-01')).toBe('2027-01-15')
  })
  it('avisos: bloquea la entrega de bienes sin NIF-IVA; en servicios y compras, solo avisa', () => {
    const line = (account, category, advanceFor) => ({ account, category, advanceFor })
    expect(euNotices({ type: 'sale', vat: '', lines: [line('70000001', 'intra_eu')] })).toEqual(['block', 'transport'])
    expect(euNotices({ type: 'sale', vat: '', lines: [line('70500001', 'intra_eu')] })).toEqual(['vat'])
    expect(euNotices({ type: 'purchase', vat: 'DE1', lines: [line('60000001', 'intra_eu_acquisition')] })).toEqual(['vat'])
    expect(euNotices({ type: 'purchase', advance: true, vat: 'DE123456789', lines: [line('40700001', 'intra_eu_acquisition', 'goods')] })).toEqual(['advancePurchase'])
    expect(euNotices({ type: 'sale', vat: '', lines: [line('70000001', 'standard')] })).toEqual([])
  })
  it('Canarias: la inversión del sujeto pasivo se propone en servicios, no en mercancía ni en maquinaria', () => {
    const p = (account_no, tax_code = '') => proposedFor({ account_no, tax_code }, 'IGIC7_ISP')
    expect([p('62300001'), p('60700001'), p('60000001'), p('21300001'), p('')]).toEqual(['IGIC7_ISP', 'IGIC7_ISP', '', '', ''])
    expect([p('60000001', 'IGIC7_ISP'), p('60000001', 'IGIC0'), p('62300001', 'IGIC7')]).toEqual(['', 'IGIC0', 'IGIC7'])
    expect(proposedFor({ account_no: '62300001', tax_code: '' }, '')).toBe('')
  })
  it('los periodos del 349, con su nombre', () => {
    expect([periodName('1T', 'es'), periodName('01-02', 'es'), periodName('03', 'es'), periodName('2T', 'en')]).toEqual(['1T', 'enero y febrero', 'marzo', 'Q2'])
    expect(correctedName('01 2026', 'es')).toBe('enero 2026')
    const list = [{ period: '01-02', quarter: 1 }, { period: '03', quarter: 1 }, { period: '04', quarter: 2 }]
    expect([choosePeriod(list, '03', 2).period, choosePeriod(list, '4T', 2).period, choosePeriod([], '', 1)]).toEqual(['03', '04', null])
  })
  it('una cifra del caso que no existe no se da por buena', () => {
    expect(overall(counts([{ status: 'ok' }, { status: 'missing' }]))).toBe('diff')
  })
})
