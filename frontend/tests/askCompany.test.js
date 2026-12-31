// «Pregúntale a tu empresa» (v1.14.0, ADR 0126): la conversación y el formato de las respuestas en la web
import { describe, it, expect } from 'vitest'
import { aboutOf, applyEvent, currentScreen, historyFor, newTurn, readStream, saveModel, savedModel, samplesOf, yearOf } from '../src/askCompany'
import { blocks, inline, plainText } from '../src/chatMarkdown'
import { routePeriod } from '../src/reportPeriod'
import { MODELS } from '../functions/_shared/chatModels.js'
import { isScreen } from '../functions/_shared/chatScreens.js'
import es from '../src/i18n/es.js'
import en from '../src/i18n/en.js'

describe('la pantalla desde la que se pregunta', () => {
  const at = (...rest) => ['empresa', 'x', ...rest]
  it('la maqueta manda; si no, la dirección con el día o el año que se ve', () => {
    const about = aboutOf('balance', { year: '2026', toDate: '2026-06-30' })
    expect(about).toEqual({ route: 'balance/2026-06-30/3d', year: 2026, date: '2026-06-30' })
    expect(currentScreen({ parts: at('balance'), topic: { year: 2026 }, about })).toBe(about)
    expect(currentScreen({ parts: at('balance'), topic: { kind: 'screen', year: 2025 } })).toEqual({ route: 'balance/2025', year: 2025 })
    expect(currentScreen({ parts: at('today'), topic: { kind: 'screen', year: 2026, date: '2026-07-15' } })).toEqual({ route: 'today/2026-07-15', year: 2026, date: '2026-07-15' })
    expect(currentScreen({ parts: at('reports', 'mayor', '57200001', '2026'), topic: null })).toEqual({ route: 'reports/mayor/57200001/2026' })
    expect(currentScreen({ parts: at('taxes'), topic: null })).toBeNull()
    expect(currentScreen({ parts: at(), topic: null })).toBeNull()
  })
  it('los botones de las cinco maquetas llevan a rutas de la lista', () => {
    for (const s of ['balance', 'pyg', 'cashflow', 'ratios', 'together']) expect(isScreen(aboutOf(s, { year: 2026 }).route), s).toBe(true)
  })
  it('el ejercicio: el de la pantalla o el de la fecha de trabajo', () => {
    expect(yearOf({ year: 2025 }, { work_date: '2026-03-01' })).toBe(2025)
    expect(yearOf(null, { work_date: '2026-03-01' })).toBe(2026)
  })
  it('las preguntas de ejemplo salen de la pantalla, en los dos idiomas', () => {
    expect(samplesOf({ route: 'balance/2026/3d' }, es.ask.samples)[0]).toBe('¿Qué es el efectivo y cuánto tengo?')
    expect(samplesOf({ route: 'ratios/2026' }, es.ask.samples)[0]).toBe('¿Por qué mi liquidez está así?')
    expect(samplesOf({ route: 'today/2026-07-15' }, es.ask.samples)[0]).toBe('¿Cómo vamos este mes?')
    expect(samplesOf(currentScreen({ parts: ['empresa', 'x', 'hotel_usali', '2026-07', 'food_beverage'] }), es.ask.samples)[0]).toMatch(/departamentos/)
    expect([isScreen('hotel_usali'), isScreen('hotel_usali/2026-07'), isScreen('hotel_usali/x')]).toEqual([true, true, false])
    expect(samplesOf(null, es.ask.samples)).toBe(es.ask.samples.start)
    expect(samplesOf({ route: 'constructor' }, es.ask.samples)).toBe(es.ask.samples.start)
    expect(Object.keys(en.ask.samples)).toEqual(Object.keys(es.ask.samples))
    expect(Object.keys(en.ask)).toEqual(Object.keys(es.ask))
  })
  it('el aviso fijo, tal como se pidió', () => {
    expect(es.ask.notice).toBe('Laboratorio con datos ficticios: no es asesoramiento fiscal ni contable; para una empresa real, consulte a un asesor.')
    expect(es.ask.noRealData).toBe('No escribas datos reales de personas.')
  })
  it('balance/2026-06-30/3d: el año, el día y la maqueta', () => {
    expect(routePeriod(['2026-06-30', '3d'])).toEqual({ year: 2026, date: '2026-06-30', in3d: true })
    expect(routePeriod(['2026'])).toEqual({ year: 2026, date: '', in3d: false })
    expect(routePeriod(['2026-02-30'])).toEqual({ year: 2026, date: '', in3d: false })
    expect(routePeriod(['x', '3d'])).toEqual({ year: null, date: '', in3d: false })
    expect(routePeriod()).toEqual({ year: null, date: '', in3d: false })
  })
})

describe('la conversación', () => {
  it('se mandan las últimas 20 como mucho, empezando por una pregunta y acabando en la nueva', () => {
    const turns = Array.from({ length: 15 }, (_, i) => ({ ...newTurn(i, `p${i}`), answer: 'r'.repeat(3000) }))
    const sent = historyFor([...turns, { ...newTurn(99, 'falló'), state: 'error' }], '¿Y ahora?')
    expect(sent.length).toBeLessThanOrEqual(20)
    expect(sent[0].role).toBe('user')
    expect(sent.at(-1)).toEqual({ role: 'user', content: '¿Y ahora?' })
    expect(sent.every((m) => m.content.length <= 2000)).toBe(true)
    expect(sent.map((m) => m.content)).not.toContain('falló')
    expect(JSON.stringify(sent).length).toBeLessThan(47 * 1024)
  })
  it('lee los eventos aunque lleguen partidos', async () => {
    const raw = 'event: tool\ndata: {"name":"ratios","label":"Consultando los ratios"}\n\nevent: delta\ndata: {"text":"Tu liquidez es **8,36**."}\n\nevent: sources\ndata: [{"tool":"ratios","label":"Ratios, 2026","screen":"ratios/2026"},{"tool":"x","label":"malo","screen":"https://malo.example"}]\n\nevent: suggestions\ndata: ["¿Y el año pasado?"]\n\nevent: done\ndata: {"used":1,"limit":10}\n\n'
    const bytes = new TextEncoder().encode(raw)
    const body = new ReadableStream({ start(c) { for (let i = 0; i < bytes.length; i += 11) c.enqueue(bytes.slice(i, i + 11)); c.close() } })
    let turn = newTurn(1, 'x')
    await readStream(body, (n, d) => { turn = applyEvent(turn, n, d) })
    expect(turn).toMatchObject({ state: 'done', tools: ['Consultando los ratios'], answer: 'Tu liquidez es **8,36**.', suggestions: ['¿Y el año pasado?'] })
    expect(turn.sources.map((s) => s.screen)).toEqual(['ratios/2026'])
    expect(applyEvent(turn, 'error', { code: 'ai_failed' })).toMatchObject({ state: 'error', error: 'ai_failed' })
  })
})

describe('el formato de las respuestas', () => {
  const text = (list) => list.map((x) => x.text ?? text(x.children)).join('')
  it('el HTML se queda en texto', () => {
    const [p] = blocks('Hola <script>alert(1)</script> <img src=x onerror=alert(1)>')
    expect(p.type).toBe('p')
    expect(p.children).toEqual([{ type: 'text', text: 'Hola <script>alert(1)</script> <img src=x onerror=alert(1)>' }])
  })
  it('un enlace de fuera se queda en su texto; uno a una pantalla, no', () => {
    expect(inline('Mira [esto](https://malo.example) y [esto](javascript:alert(1))').filter((x) => x.type === 'link')).toEqual([])
    expect(text(inline('Mira [esto](https://malo.example)'))).toBe('Mira esto')
    expect(inline('[Balance](balance/2026)')).toEqual([{ type: 'link', to: 'balance/2026', text: 'Balance' }])
    expect(inline('[Balance](#/balance/2026/3d)')[0].to).toBe('balance/2026/3d')
  })
  it('negrita, cursiva, listas y tablas', () => {
    const b = blocks('Tienes **1.636.998,90 €** en *bancos*.\n\n- uno\n- dos\n\n1. a\n2. b\n\n| Cuenta | Saldo |\n|---|---:|\n| 572 | **10,00 €** |\n\n### Título\nfin')
    expect(b.map((x) => x.type)).toEqual(['p', 'ul', 'ol', 'table', 'p', 'p'])
    expect(b[0].children.map((x) => x.type)).toEqual(['text', 'bold', 'text', 'italic', 'text'])
    expect(b[1].items).toHaveLength(2)
    expect([b[3].head.length, b[3].rows.length, text(b[3].rows[0][1])]).toEqual([2, 1, '10,00 €'])
  })
  it('las operaciones con asteriscos no son cursiva, y una negrita a medias no enseña los asteriscos', () => {
    expect(inline('2*3*4')).toEqual([{ type: 'text', text: '2*3*4' }])
    expect(text(blocks('Tienes **1.636')[0].children)).toBe('Tienes 1.636')
    expect(text(blocks('Tienes **')[0].children)).toBe('Tienes')
  })
  it('para copiar, sin marcas', () => {
    expect(plainText('**Hola**\n\n- uno\n\n| a | b |\n|---|---|\n| 1 | 2 |')).toBe('Hola\n\n- uno\n\na\tb\n1\t2')
  })
})

describe('el modelo elegido (v1.19.0)', () => {
  it('se recuerda, y uno que ya no está en la lista vuelve al de siempre', () => {
    const box = {}
    const storage = { getItem: (k) => box[k] ?? null, setItem: (k, v) => { box[k] = v } }
    expect(savedModel(storage)).toBe('gpt-oss')
    saveModel('glm', storage)
    expect(savedModel(storage)).toBe('glm')
    saveModel('retirado', storage)
    expect(savedModel(storage)).toBe('gpt-oss')
  })
  it('cada modelo tiene su explicación en los dos idiomas', () => {
    for (const m of MODELS) expect([es.ask.models[m.key], en.ask.models[m.key]].every(Boolean), m.key).toBe(true)
  })
})

it('las comillas que un modelo escribe como código se leen bien, y nada pasa a ser HTML (v1.19.1)', () => {
  expect(plainText('La cuenta &#34;Compras&#34; &amp; &lt;b&gt;otras&lt;/b&gt;')).toBe('La cuenta "Compras" & <b>otras</b>')
  expect(blocks('&lt;b&gt;x')).toEqual([{ type: 'p', children: [{ type: 'text', text: '<b>x' }] }])
})
