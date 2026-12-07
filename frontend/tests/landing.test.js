import { describe, expect, it, vi } from 'vitest'
import es from '../src/i18n/es.js'
import en from '../src/i18n/en.js'
import { CHARTS, FEATURES, LINKEDIN, REPO, SAMPLE, TRIP, YOUTUBE, euros, euros2, monthsBelow, scrollToSection, total, waterfallBars } from '../src/landing.js'

// v0.59.3 · Portada
describe('portada: enlaces del autor', () => {
  it('apuntan a GitHub, LinkedIn y YouTube de Diosvely, por https', () => {
    expect(REPO).toBe('https://github.com/Diosvely/MiniERP')
    expect(LINKEDIN).toBe('https://www.linkedin.com/in/diosvelyperezarteaga/')
    expect(YOUTUBE).toBe('https://www.youtube.com/@DiosvelyPerez')
  })
})

describe('portada: textos', () => {
  it('el lema es el elegido', () => {
    // v0.60.9 (H-19, opción A elegida por Diosvely): dice lo que es, sin promesas ni llamadas a la acción
    expect(es.landingTitle).toBe('Un laboratorio para aprender contabilidad española')
    expect(en.landingTitle).toBe('A lab to learn Spanish accounting')
    expect(es.landingBandTitle).not.toMatch(/empieza hoy/i)
  })
  it('las 6 funciones y los puntos de «¿Por qué?» tienen título y texto en los dos idiomas', () => {
    expect(FEATURES).toHaveLength(6)
    for (const d of [es, en]) {
      for (const k of FEATURES) expect(d.landingFeature[k].title && d.landingFeature[k].text).toBeTruthy()
    }
  })
  it('v0.66.2 · la frase de los hechos dice «datos ficticios» y el acento del título está dentro del título', () => {
    expect(es.landingFacts).toMatch(/datos ficticios/i)
    expect(en.landingFacts).toMatch(/fictitious data/i)
    for (const d of [es, en]) expect(d.landingTitle).toContain(d.landingTitleAccent)
  })
  it('la captura se presenta como datos ficticios, y la portada no habla de datos reales', () => {
    expect(es.landingShotCaption).toMatch(/datos ficticios/)
    expect(en.landingShotCaption).toMatch(/fictitious data/)
    const all = JSON.stringify([es.landingTitle, es.landingSubtitle, es.landingFeature, es.landingFacts, es.landingLead, es.landingTrip, es.landingChart, es.welcomeFirst])
    expect(all).not.toMatch(/datos reales/i)
  })
  it('no nombra ningún programa comercial (regla de contenido público)', () => {
    const all = JSON.stringify([es.landingFeature, en.landingFeature])
    expect(all).not.toMatch(/contasol|sage|a3\b|holded|sap\b/i)
  })
})

describe('portada: scrollToSection', () => {
  it('lleva a la sección y al primer campo sin cambiar el hash (la ruta)', () => {
    const focus = vi.fn(), scrollIntoView = vi.fn()
    const tabFocus = vi.fn()
    const el = { scrollIntoView, querySelector: (q) => (q === 'input' ? { focus } : { focus: tabFocus }) }
    const doc = { getElementById: (id) => (id === 'acceso' ? el : null) }
    globalThis.location = { hash: '#/' }
    expect(scrollToSection('acceso', doc)).toBe(true)
    expect(scrollIntoView).toHaveBeenCalled()
    expect(focus).toHaveBeenCalledWith({ preventScroll: true })   // el campo del correo, no la pestaña
    expect(tabFocus).not.toHaveBeenCalled()
    expect(globalThis.location.hash).toBe('#/')
  })
  it('si la sección no está (por ejemplo, en el glosario), no hace nada', () => {
    expect(scrollToSection('acceso', { getElementById: () => null })).toBe(false)
  })
})

// v0.66.0 / v0.66.1 · Portada: gráficos de muestra (en euros) y sin lenguaje de producto comercial
describe('portada: gráficos de muestra (datos ficticios)', () => {
  it('el activo es igual al patrimonio neto más el pasivo', () => {
    expect(total(SAMPLE.balance.assets)).toBe(total(SAMPLE.balance.funding))
  })
  it('la cascada parte de las ventas, el EBITDA y el resultado de explotación son subtotales que cuadran', () => {
    const bars = waterfallBars()
    const by = Object.fromEntries(bars.map((b) => [b.k, b]))
    expect(by.sales).toMatchObject({ from: 0, to: 100000, kind: 'start' })
    expect(by.ebitda).toMatchObject({ from: 0, to: 18000, kind: 'subtotal' })
    expect(by.amort).toMatchObject({ from: 18000, to: 12000, kind: 'down' })
    expect(by.result).toMatchObject({ from: 0, to: 12000, kind: 'subtotal' })
    // cada gasto arranca donde acabó el paso anterior
    bars.forEach((b, i) => { if (i && b.kind !== 'subtotal') expect(b.from).toBe(bars[i - 1].to) })
  })
  it('la previsión: 12 meses, «hoy» dentro y los meses previstos bajo el mínimo bien contados', () => {
    expect(SAMPLE.forecast.balances).toHaveLength(12)
    expect(SAMPLE.forecast.today).toBeLessThan(11)
    expect(monthsBelow()).toBe(2)
    // un mes real por debajo del mínimo no cuenta como previsto
    expect(monthsBelow({ balances: [5, 50, 5], minimum: 10, today: 0 })).toBe(1)
  })
  it('los importes salen en euros con el formato del idioma', () => {
    expect(euros(100000).replace(/\s/g, ' ')).toBe('100.000 €')
    expect(euros(100000, 'en')).toBe('€100,000')
  })
  it('las comprobaciones cuadran con el aviso que se enseña', () => {
    expect(SAMPLE.checks.ok).toBeLessThanOrEqual(SAMPLE.checks.total)
    expect(es.landingChart.checks.items.reverse).toMatch(String(SAMPLE.checks.total - SAMPLE.checks.ok))
  })
  it('cada gráfico, paso y área de la vista tiene texto en los dos idiomas', () => {
    for (const d of [es, en]) {
      for (const k of CHARTS) expect(d.landingChart[k].title && d.landingChart[k].text).toBeTruthy()
      for (const [k] of SAMPLE.waterfall) expect(d.landingChart.waterfall.steps[k]).toBeTruthy()
      for (const k of FEATURES) expect(d.landingFeatureShort[k]).toBeTruthy()
      for (const k of ['invoice', 'entry', 'ledger', 'statements']) expect(d.landingTrip.steps[k].title).toBeTruthy()
      expect(d.landingSeeList).toHaveLength(4)
    }
  })
  it('sin lenguaje de producto comercial ni cifras de usuarios (ADR 0010, R-08)', () => {
    const all = JSON.stringify(Object.fromEntries(Object.entries(es).filter(([k]) => k.startsWith('landing') || k === 'welcomeFirst')))
    expect(all).not.toMatch(/precio|gratis|prueba gratuita|usuarios ya|soporte|el más completo|vanguardia|gestiona tu empresa|en tiempo real|100 ?% en la nube/i)
  })
})

// v0.66.2 · La firma: el recorrido de una factura cuadra en cada paso
describe('portada: el recorrido de una factura', () => {
  it('total = base + IVA, y el IVA es el 21 % de la base', () => {
    expect(TRIP.total).toBe(TRIP.base + TRIP.vat)
    expect(TRIP.vat).toBe((TRIP.base * TRIP.vatRate) / 100)
  })
  it('el asiento cuadra: debe = haber = total de la factura', () => {
    const debe = TRIP.entry.reduce((s, [, d]) => s + d, 0)
    const haber = TRIP.entry.reduce((s, [, , c]) => s + c, 0)
    expect(debe).toBe(haber)
    expect(debe).toBe(TRIP.total)
  })
  it('cada importe de las cuentas anuales viene de una línea del asiento con su misma pista', () => {
    for (const [, v, track] of TRIP.statements) {
      expect(TRIP.entry.some(([, d, c, tr]) => tr === track && (d === v || c === v))).toBe(true)
    }
  })
  it('importes con dos decimales, como en un asiento', () => {
    // como en contabilidad: punto de miles también con 4 cifras (es-ES, por defecto, no lo pone)
    expect(euros2(1210).replace(/\s/g, ' ')).toBe('1.210,00 €')
    expect(euros2(12100).replace(/\s/g, ' ')).toBe('12.100,00 €')
  })
})
