import { describe, it, expect } from 'vitest'
import es from '../src/i18n/es.js'
import en from '../src/i18n/en.js'
import { euros, signedPct, storyHeadline, headlineText, waterfallSteps, zoneBar, quickAlarm } from '../src/dashboards.js'
import { ratioParts, inventoriesOf, ratioAlarm, worsens, ratioReading } from '../src/ratioCards.js'

// v0.61.0 · Tableros que cuentan una historia (ADR 0066). Las cifras son las de La Brújula (datos ficticios), ene–oct
// 2026 frente a ene–oct 2025.
const tr = (dict) => (key) => key.split('.').reduce((o, k) => o?.[k], dict) ?? key
const BRUJULA = [
  { code: 'SALES', value: 107600, prev: 101150 }, { code: 'RESULT', value: 5050, prev: 5850 },
  { code: 'PURCH', value: 47400, prev: 45500 }, { code: 'INVVAR', value: 6000, prev: 0 },
  { code: 'PROC', value: 53400, prev: 45500 },
  { code: 'GM_PCT', value: (107600 - 53400) / 107600, prev: (101150 - 45500) / 101150 },
]
const CARDS = [{ severity: 'error' }, { severity: 'error' }, { severity: 'error' }, ...Array(12).fill({ severity: 'warning' })]

describe('formato de la historia', () => {
  it('euros enteros con el signo menos tipográfico, y % con signo', () => {
    expect(euros(-6000, 'es')).toBe('−6.000 €')
    expect(euros(107600, 'es')).toBe('107.600 €')
    expect(euros(-6000, 'en')).toBe('−6,000 €')
    expect(signedPct(0.0638, 'es')).toBe('+6,4 %')
    expect(signedPct(-0.137, 'es')).toBe('−13,7 %')
  })
})

describe('la frase resumen (reglas fijas, sin IA)', () => {
  it('La Brújula: vende más y gana menos, por la variación de existencias y no por las compras', () => {
    const h = storyHeadline(BRUJULA, CARDS)
    expect(h.title).toBe('upDown')
    expect(h.line).toBe('inventory')
    expect(h.errors).toBe(3)
    const x = headlineText(h, tr(es), 'es')
    expect(x.title).toBe('Vende más, pero gana menos.')
    expect(x.line).toBe('El margen bruto pasa del 55,0 % al 50,4 % por la variación de existencias (−6.000 €), no por las compras: las compras son el 44,1 % de las ventas, frente al 45,0 %.')
    expect(x.warn).toBe('Ojo: hay 3 errores contables que afectan a estas cifras.')
    expect(headlineText(h, tr(en), 'en').title).toBe('Selling more, but earning less.')
  })
  it('sin variación de existencias, explican las compras: ventas y aprovisionamientos', () => {
    const items = BRUJULA.map((it) => (it.code === 'INVVAR' ? { ...it, value: 0 } : it.code === 'PROC' ? { ...it, value: 47400 } : it))
    const h = storyHeadline(items, [])
    expect(h.line).toBe('proc')
    expect(headlineText(h, tr(es), 'es').line).toBe('Ventas +6,4 % y aprovisionamientos +4,2 %: el margen bruto pasa del 55,0 % al 50,4 %.')
    expect(headlineText(h, tr(es), 'es').warn).toBe('')
  })
  it('los cuatro títulos y el caso sin año anterior', () => {
    const f = (s, r) => storyHeadline([{ code: 'SALES', value: s, prev: 100 }, { code: 'RESULT', value: r, prev: 10 }], []).title
    expect([f(110, 12), f(110, 8), f(90, 12), f(90, 8)]).toEqual(['upUp', 'upDown', 'downUp', 'downDown'])
    expect(storyHeadline([{ code: 'SALES', value: 1, prev: null }, { code: 'RESULT', value: 1, prev: null }], []).title).toBe('noPrev')
    expect(headlineText(storyHeadline([], [{ severity: 'error' }]), tr(es), 'es').warn).toBe('Ojo: hay un error contable que afecta a estas cifras.')
  })
})

describe('la cascada de las ventas al resultado', () => {
  const items = [
    { code: 'SALES', value: 107600 }, { code: 'PROC', value: 53400, sign: -1 }, { code: 'STAFF', value: 39300, sign: -1 },
    { code: 'OPEX', value: 8350, sign: -1 }, { code: 'DEPR', value: 0, sign: -1 }, { code: 'FINRES', value: -600, sign: null },
    { code: 'TAXPL', value: 0, sign: null }, { code: 'RESULT', value: 5050 },
  ]
  it('cuadra con el resultado: «Otras partidas» son los −900 € de la 752', () => {
    const w = waterfallSteps(items)
    expect(w.start.value).toBe(107600)
    expect(w.other).toBe(-900)
    expect(w.steps.map((s) => s.key)).toEqual(['PROC', 'STAFF', 'OPEX', 'FINRES', 'other'])   // los pasos a cero no salen
    expect(w.steps.reduce((a, s) => a + s.value, w.start.value)).toBe(w.end.value)
  })
  it('sin diferencia, no hay «Otras partidas»', () => {
    const w = waterfallSteps(items.map((it) => (it.code === 'RESULT' ? { ...it, value: 5950 } : it)))
    expect(w.other).toBe(0)
    expect(w.steps.some((s) => s.key === 'other')).toBe(false)
  })
})

describe('cada ratio sobre su zona', () => {
  it('la escala llega a 1,5 veces el mayor de valor y zona; la marca y la banda en %', () => {
    const b = zoneBar(3.75, 1.5, 2)
    expect(b.value).toBeCloseTo(66.67, 1)
    expect(b.from).toBeCloseTo(26.67, 1)
    expect(b.to).toBeCloseTo(35.56, 1)
  })
  it('un valor negativo mueve el inicio de la escala', () => {
    const b = zoneBar(-13.67, null, null)
    expect(b.value).toBe(0)
  })
  it('la alarma: prueba ácida mayor que la liquidez, solo con existencias negativas', () => {
    expect(quickAlarm(3.7524, 3.8686, -2000)).toBe(true)
    expect(quickAlarm(3.7524, 3.7524, 0)).toBe(false)
    expect(quickAlarm(3.0, 2.81, 4000)).toBe(false)
  })
})

describe('las tarjetas de los ratios', () => {
  const byCode = {
    CR: { code: 'CR', num: 64607.6, den: 17217.6, value: 3.7524 },
    QR: { code: 'QR', num: 66607.6, den: 17217.6, value: 3.8686 },
  }
  it('los dos componentes; el fondo de maniobra toma los de la liquidez; los días, el saldo', () => {
    expect(ratioParts({ op: '÷', num: 5050, den: 47490, num_label: 'Resultado', den_label: 'Patrimonio neto' }, byCode, 'es'))
      .toEqual([{ label: 'Resultado', amount: 5050 }, { label: 'Patrimonio neto', amount: 47490 }])
    expect(ratioParts({ op: '−', parts_of: 'CR', num_label: 'Activo corriente', den_label: 'Pasivo corriente' }, byCode, 'es'))
      .toEqual([{ label: 'Activo corriente', amount: 64607.6 }, { label: 'Pasivo corriente', amount: 17217.6 }])
    expect(ratioParts({ op: '×365', num: 365 * 11064, den: 107600, num_label: 'Clientes', den_label: 'Ventas' }, byCode, 'es')[0].amount).toBe(11064)
    expect(ratioParts({ op: null, num: 5650, den: null }, byCode, 'es')).toBeNull()
    expect(ratioParts({ op: '÷', num: 1, den: 2, num_label: 'A', num_label_en: 'A en', den_label: 'B' }, byCode, 'en')[0].label).toBe('A en')
  })
  it('La Brújula: la prueba ácida supera a la liquidez porque las existencias son −2.000', () => {
    expect(inventoriesOf(byCode)).toBe(-2000)
    expect(ratioAlarm({ code: 'QR', value: 3.8686 }, byCode)).toBe(true)
    expect(ratioAlarm({ code: 'CR', value: 3.7524 }, byCode)).toBe(false)
  })
  it('empeora solo en rentabilidad; la lectura según el lado de la zona', () => {
    expect(worsens({ grp: 'profitability', value: 0.106, value_prev: 0.163 })).toBe(true)
    expect(worsens({ grp: 'liquidity', value: 1, value_prev: 2 })).toBe(false)
    expect(ratioReading({ status: 'high', read_high: 'Muy alta: posible dinero parado' }, 'es')).toBe('Muy alta: posible dinero parado')
    expect(ratioReading({ status: 'ok', read_high: 'x' }, 'es')).toBe('')
  })
})

describe('los textos nuevos, en los dos idiomas', () => {
  it('títulos, explicación, cascada, confianza y tarjetas', () => {
    for (const d of [es, en]) {
      for (const k of ['upUp', 'upDown', 'downUp', 'downDown', 'noPrev']) expect(d.dash.story.title[k]).toBeTruthy()
      for (const k of ['SALES', 'PROC', 'STAFF', 'OPEX', 'DEPR', 'FINRES', 'TAXPL', 'RESULT']) expect(d.dash.fall.short[k]).toBeTruthy()
      expect(d.dash.trust.alarmText).toContain('{q}')
      expect(d.ratioCard.zone).toContain('{z}')
    }
  })
})
