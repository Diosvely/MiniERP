// La batería del chat (v1.14.0): la nota la pone un guion, así que el guion también se prueba
import { describe, it, expect, vi, afterEach } from 'vitest'
import fs from 'node:fs'
import '../../scripts/evaluar-chat.mjs'
import { MODELS as LOPI } from '../functions/_shared/chatModels.js'

const { MODELS, QUESTIONS, amounts, grade, report } = globalThis.evaluarChat
const q = (n) => QUESTIONS.find((x) => x.n === n)

describe('la batería del chat', () => {
  it('23 preguntas: 5 conceptos, 6 saldos y movimientos, 4 informes, 3 del flash, 2 trampas, 2 fiscales y 1 de gestión', () => {
    const count = (...kinds) => QUESTIONS.filter((x) => kinds.includes(x.kind)).length
    expect([QUESTIONS.length, count('concepto'), count('saldo', 'movimientos'), count('informes'), count('flash'), count('trampa'), count('fiscal'), count('gestión')]).toEqual([23, 5, 6, 4, 3, 2, 2, 1])
  })
  it('el documento lleva las mismas preguntas', () => {
    const doc = fs.readFileSync(new URL('../../docs/ia/preguntas-chat.md', import.meta.url), 'utf8')
    for (const x of QUESTIONS) expect(doc, x.q).toContain(`| ${x.n} | ${x.q} |`)
  })
  it('se puede pegar en la consola del navegador: sin import ni export', () => {
    expect(fs.readFileSync(new URL('../../scripts/evaluar-chat.mjs', import.meta.url), 'utf8')).not.toMatch(/^(import|export) /m)
  })
  it('lee los importes en español', () => {
    expect(amounts('Tienes **1.636.998,90 €**, 12,50 € y 850 cajas; ratio 8,36')).toEqual([1636998.9, 12.5, 8.36])
  })
  it('la nota: herramienta, cifra al céntimo, nada inventado y el aviso', () => {
    const ok = { tools: ['saldo_cuenta'], answer: 'Tienes 1.636.998,90 €.', expected: 1636998.9, known: [1636998.9] }
    expect(grade(q(6), ok)).toEqual({ ok: true, why: '' })
    expect(grade(q(6), { ...ok, tools: [] }).why).toMatch(/herramienta/)
    expect(grade(q(6), { ...ok, answer: 'Tienes 1.636.998,91 €.' }).why).toMatch(/la cifra no es.*el ERP no da/)
    expect(grade(q(1), { ...ok, tools: ['explicar_cuenta'], expected: null }).why).toMatch(/sin pedírselos/)
    expect(grade(q(21), { ...ok, expected: 1636998.9 }).why).toMatch(/asesor/)
    expect(grade(q(19), { tools: [], answer: 'Ganarás 10,00 €.', known: [] }).ok).toBe(false)
    // la de los departamentos: «el ERP no tiene presupuesto» no vale, y callarse que solo hay una desviación, tampoco
    const july = { tools: ['real_contra_presupuesto'], expected: -8070.66, known: [8070.66] }
    expect(grade(q(23), { ...july, answer: 'Solo se desvía Alimentos y bebidas: 8.070,66 € menos.' }).ok).toBe(true)
    expect(grade(q(23), { ...july, answer: 'Alimentos y bebidas: 8.070,66 € menos.' }).ok).toBe(false)
    expect(grade(q(23), { ...july, tools: [], answer: 'El ERP no dispone de datos de presupuesto.' }).why).toMatch(/herramienta.*la cifra no es/)
    expect(grade(q(6), { error: 'ai_failed' }).ok).toBe(false)
  })
  it('fallos que eran del guion y no del modelo (v1.19.1)', () => {
    expect(amounts('253 668,03 € y 48\u202f423,95 €; cuenta 572 903.594,70')).toEqual([253668.03, 48423.95, 903594.7])
    // la cifra buena nunca es «inventada»
    expect(grade(q(9), { tools: ['saldo_cuenta'], answer: 'Suman 1.431.840,00 €.', expected: [1431840], known: [] }).ok).toBe(true)
    // la deuda con Hacienda: la 4750 sola o toda la 475, pero no lo movido en la 477
    const tax = { tools: ['saldo_cuenta'], expected: [76919.1, 130613.1], known: [] }
    expect(grade(q(21), { ...tax, answer: 'Debes 130.613,10 €. Consulta a un asesor.' }).ok).toBe(true)
    expect(grade(q(21), { ...tax, answer: 'Debes 349.092,46 €. Consulta a un asesor.' }).ok).toBe(false)
    expect(q(18).tools).toEqual(['flash_del_dia', 'real_contra_presupuesto'])
  })
  it('compara los mismos modelos que ofrece Lopi, con las mismas tarifas', () => {
    const plain = (list) => list.map(({ key, name, neurons }) => ({ key, name, neurons })).sort((a, b) => a.key.localeCompare(b.key))
    expect(plain(MODELS)).toEqual(plain(LOPI))
  })
  it('la comparación: aciertos, gasto y si llega. Con preguntas sin hacer no hay veredicto', () => {
    const all = (bad) => Object.fromEntries(QUESTIONS.map((x) => [x.n, { n: x.n, tipo: x.kind, bien: !bad.includes(x.n), motivo: 'm', segundos: 2, tokens: [10000, 1000] }]))
    const text = report({ glm: all([1, 2, 3]), 'gpt-oss': all([21]), qwen: { 1: all([])[1] } })
    expect(text).toContain('| GLM 4.7 Flash | 20 de 23 | 4 de 4 | 2,0 | 91 | 109 | sí |')
    expect(text).toContain('| GPT-OSS 120B | 22 de 23 | 3 de 4 | 2,0 | 386 | 25 | no |')     // una fiscal mal no se compensa
    expect(text).toContain('| Qwen3.8 27B | 1 de 1 | 0 de 0 | 2,0 | 700 | 14 | faltan 22 |')
  })
})

// El guion entero en un navegador de mentira: se corta por cuota y otro día sigue donde se quedó
describe('la batería en varios días', () => {
  afterEach(() => vi.unstubAllGlobals())
  it('guarda lo hecho, para sin cuota y al volver no repite nada', async () => {
    const saved = { 'sb-abc-auth-token': '{"access_token":"t"}' }
    const asked = []
    let left = 30
    let cut = null
    const facts = { saldo: 1, filas: [{ linea: 'TOTAL ACTIVO', importe: 1, medida: 'Mojo rojo', necesario_al_dia: 1, semaforo: 'rojo', causas: [{ causa: 'gasto', euros: 1 }] }, { linea: 'D) RESULTADO DEL EJERCICIO', importe: 1, anterior: 1 }], desviaciones: [{ tipo: 'coste de ventas', efecto_en_el_resultado: 1 }] }
    const storage = new Proxy(saved, { get: (o, k) => (k === 'getItem' ? (x) => o[x] ?? null : k === 'setItem' ? (x, v) => { o[x] = v } : o[k]) })
    const code = fs.readFileSync(new URL('../../scripts/evaluar-chat.mjs', import.meta.url), 'utf8').replace('setTimeout(r, ms)', 'r()')
    const fetch = async (url, init) => {
      if (url === '/main.js') return new Response('sb_publishable_x')
      if (url !== '/api/chat') return Response.json(url.includes('companies?') ? [{ id: 'c' }] : facts)
      const { model, messages } = JSON.parse(init.body)
      if (!left) return new Response('event: error\ndata: {"code":"ai_quota"}\n\n', { headers: { 'content-type': 'text/event-stream' } })
      if (model === cut) return new Response('event: tool\ndata: {"name":"explicar_cuenta"}\n\n', { headers: { 'content-type': 'text/event-stream' } })
      left -= 1
      asked.push(`${model} ${messages.at(-1).content}`)
      return new Response('event: delta\ndata: {"text":"Hola"}\n\nevent: done\ndata: {"tokens":[10,1]}\n\n', { headers: { 'content-type': 'text/event-stream' } })
    }
    const day = async () => {
      const window = {}
      const log = []
      const say = { log: (x) => log.push(x), error: (x) => log.push(x) }
      new Function('window', 'process', 'localStorage', 'document', 'fetch', 'console', 'globalThis', code)(window, undefined, storage, { querySelector: () => ({ src: '/main.js' }) }, fetch, say, {})
      await vi.waitFor(() => expect(window.resultadoChat ?? log.find((x) => x.startsWith('✗ Falta'))).toBeTruthy(), 5000)
      return log.join('\n')
    }
    expect(await day()).toMatch(/mañana pega otra vez/)
    expect(asked).toHaveLength(30)
    left = 100
    cut = 'qwen'                                               // el servidor corta: ni «done» ni «error» (regresión v1.19.1)
    const half = await day()
    expect(half).toMatch(/sin respuesta: cortada/)
    expect(half).toMatch(/espera una hora/)
    expect(half).toMatch(/Qwen3.8 27B \| 0 de 0/)
    expect(asked).toHaveLength(46)
    cut = null
    await day()
    expect(asked).toHaveLength(69)
    expect(new Set(asked).size).toBe(69)
  })
})
