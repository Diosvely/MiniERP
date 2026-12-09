import { describe, expect, it, vi } from 'vitest'
import es from '../src/i18n/es.js'
import en from '../src/i18n/en.js'
import { CHARTS, ENTRY, FEATURES, LINKEDIN, REPO, PREVIEW, SAMPLE, YOUTUBE, euros, monthsBelow, scrollToSection, total, waterfallBars, entryTotals, amount, ACCESS_EVENT, openAccess, BOCETO, bocetoKpis, bocetoSteps } from '../src/landing.js'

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
  it('las 6 funciones tienen título y texto en los dos idiomas', () => {
    expect(FEATURES).toHaveLength(6)
    for (const d of [es, en]) {
      for (const k of FEATURES) expect(d.landingFeature[k].title && d.landingFeature[k].text).toBeTruthy()
      expect(d.landingAccessButton && d.landingCloseText).toBeTruthy()
    }
  })
  it('v0.66.0 · la línea de arriba dice «datos ficticios» y el acento del título está dentro del título', () => {
    expect(es.landingKicker).toMatch(/datos ficticios/i)
    expect(en.landingKicker).toMatch(/fictitious data/i)
    for (const d of [es, en]) expect(d.landingTitle).toContain(d.landingTitleAccent)
  })
  it('la captura se presenta como datos ficticios, y la portada no habla de datos reales', () => {
    expect(es.landingShotCaption).toMatch(/datos ficticios/)
    expect(en.landingShotCaption).toMatch(/fictitious data/)
    const all = JSON.stringify([es.landingTitle, es.landingSubtitle, es.landingFeature, es.landingCloseText, es.landingKicker, es.landingChart, es.welcomeFirst])
    expect(all).not.toMatch(/datos reales/i)
  })
  it('no nombra ningún programa comercial (regla de contenido público)', () => {
    const all = JSON.stringify([es.landingFeature, en.landingFeature, es.landingCloseText, en.landingCloseText])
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
      for (const [k] of PREVIEW.kpis) expect(d.landingPreview.kpis[k]).toBeTruthy()
    }
    expect(PREVIEW.income).toHaveLength(12)
    expect(PREVIEW.expense).toHaveLength(12)
  })
  it('sin lenguaje de producto comercial ni cifras de usuarios (ADR 0010, R-08)', () => {
    const all = JSON.stringify(Object.fromEntries(Object.entries(es).filter(([k]) => k.startsWith('landing') || k === 'welcomeFirst')))
    expect(all).not.toMatch(/precio|gratis|prueba gratuita|usuarios ya|soporte|el más completo|vanguardia|gestiona tu empresa|en tiempo real|100 ?% en la nube/i)
  })
  // Regresión v0.69.1: el título de la portada decía «Tu ERP contable y financiero más completo y visual»
  it('el título no presume de ser «el más completo» (en ningún idioma)', () => {
    for (const d of [es, en]) {
      const title = `${d.landingB.titleTop} ${d.landingB.titleAccent}`
      expect(title).not.toMatch(/más completo|more complete|most complete|mejor|best/i)
    }
    expect(`${es.landingB.titleTop} ${es.landingB.titleAccent}`).toMatch(/laboratorio/)
  })
})

// v0.67.0 · «Cuaderno contable»: el asiento de la portada cuadra y está en los dos idiomas
describe('portada: el asiento de muestra (datos ficticios)', () => {
  it('cuadra: la suma del debe es igual a la del haber', () => {
    const { debit, credit } = entryTotals()
    expect(debit).toBe(credit)
    expect(debit).toBeGreaterThan(0)
    expect(entryTotals([['600', 10, 0], ['400', 0, 9]])).toEqual({ debit: 10, credit: 9 })
  })
  it('el IVA soportado es el 21 % de la base y el proveedor recibe base más IVA', () => {
    const by = Object.fromEntries(ENTRY.lines.map(([acc, d, h]) => [acc, d || h]))
    expect(by['472']).toBe(by['600'] * 0.21)
    expect(by['400']).toBe(by['600'] + by['472'])
  })
  it('cada cuenta tiene nombre y la empresa se marca como ficticia en los dos idiomas', () => {
    for (const d of [es, en]) for (const [acc] of ENTRY.lines) expect(d.landingEntry.accounts[acc]).toBeTruthy()
    expect(es.landingEntry.company).toMatch(/\(ficticia\)/)
    expect(en.landingEntry.company).toMatch(/\(fictitious\)/)
  })
  it('los importes salen con dos decimales y separador de miles, como en el libro', () => {
    expect(amount(1210)).toBe('1.210,00')
    expect(amount(1210, 'en')).toBe('1,210.00')
  })
})

// v0.67.0 · El acceso es un cuadro de diálogo: la cabecera lo abre con un evento, sin cambiar la ruta
describe('portada: openAccess', () => {
  it('lanza el evento del acceso en la ventana', () => {
    const dispatchEvent = vi.fn()
    expect(openAccess({ dispatchEvent })).toBe(true)
    expect(dispatchEvent).toHaveBeenCalledTimes(1)
    expect(dispatchEvent.mock.calls[0][0].type).toBe(ACCESS_EVENT)
  })
  it('sin ventana no hace nada', () => {
    expect(openAccess(null)).toBe(false)
  })
})

// v0.68.0-boceto · Portada copiada del boceto: las cifras de arriba salen de los datos ficticios y cuadran
describe('portada del boceto: datos ficticios que cuadran', () => {
  const k = bocetoKpis()
  it('los ingresos del año son la suma de los meses y el resultado, ingresos menos gastos', () => {
    expect(BOCETO.income).toHaveLength(12)
    expect(BOCETO.expense).toHaveLength(12)
    expect(k.income).toBe(486240)
    expect(k.result).toBe(42860)
  })
  it('la cascada llega al mismo resultado y cada paso parte de donde acabó el anterior', () => {
    const s = bocetoSteps()
    expect(k.waterfallResult).toBe(k.result)
    expect(s.at(-1)).toEqual({ from: 0, to: k.result })
    s.slice(1, -1).forEach((x, i) => expect(x.from).toBe(s[i].to))
  })
  it('liquidez, tesorería, salud y balance salen de sus datos', () => {
    expect(k.liquidity).toBe(1.42)
    expect(k.cash).toBe(BOCETO.forecast[4])
    expect(k.health).toBe(72)
    expect(k.equityPct).toBe(58.2)
    expect(BOCETO.products.reduce((a, b) => a + b, 0)).toBe(100)
  })
  it('cada texto tiene su versión en inglés y los datos se marcan como ficticios', () => {
    for (const d of [es, en]) {
      expect(d.landingB.strip).toHaveLength(6)
      expect(d.landingB.why).toHaveLength(4)
      expect(d.landingB.charts.products).toHaveLength(BOCETO.products.length)
    }
    expect(es.landingB.dash.fictitious).toMatch(/datos ficticios/i)
    expect(en.landingB.dash.fictitious).toMatch(/fictitious data/i)
  })
  it('no inventa usuarios: sin cifras de usuarios en la portada (R-08)', () => {
    expect(JSON.stringify(es.landingB)).not.toMatch(/\d[\d.]* usuarios/)
  })
})

// v0.68.1 · El menú no lleva «Documentación» ni «Vídeos»: solo llevaban a GitHub y YouTube, que ya están en el pie
describe('portada: menú', () => {
  it('Inicio, Características y Beneficios, sin «Documentación» ni «Vídeos»', () => {
    for (const d of [es, en]) expect(Object.keys(d.landingB.nav)).toEqual(['home', 'features', 'benefits'])
  })
})
