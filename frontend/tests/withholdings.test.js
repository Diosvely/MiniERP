import { describe, expect, it } from 'vitest'
import { annualTotals, bridge, countRecipients } from '../src/withholdings'

// Importes calculados a mano: 1.000 € al 15 % = 150; 1.000 € al 7 % = 70; en tercios de 353,33, 353,33 y 353,34 no se pierde un céntimo
describe('retenciones (v1.21.9)', () => {
  const detail = [{ side: 'withheld', form: '111', source: 'invoice', recipient_key: 'X', amount: 150 }, { side: 'withheld', form: '111', source: 'invoice', recipient_key: 'X', amount: 70 },
    { side: 'withheld', form: '111', source: 'payroll', recipient_key: null, amount: 240 }, { side: 'suffered', form: null, source: 'invoice', recipient_key: 'Y', amount: 10 }]
  it('el mismo perceptor al 15 % y al 7 % cuenta una vez, y los de la nómina se suman', () => {
    expect(countRecipients(detail, [{ form: '111', withholding_code: 'payroll', recipients: 2 }, { form: '111', withholding_code: 'IRPF15', recipients: 1 }], '111')).toBe(3)
    expect(countRecipients(detail, [], '115')).toBe(0)
  })
  it('suma en céntimos', () => {
    expect(bridge([{ amount: '49.99' }, { amount: 50 }, { amount: '50.01' }])).toBe(150)
    expect(annualTotals([{ recipient_key: 'X', base: 1000, amount: 150, q1: 0.1, q2: 0.2 }, { recipient_key: 'X', base: 1000, amount: 70, q1: 0.2, q2: 0 }]))
      .toEqual({ recipients: 1, base: 2000, amount: 220, q1: 0.3, q2: 0.2, q3: 0, q4: 0 })
  })
})
