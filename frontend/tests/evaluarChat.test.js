// La batería del chat (v1.14.0): la nota la pone un guion, así que el guion también se prueba
import { describe, it, expect, vi, afterEach } from 'vitest'
import fs from 'node:fs'
import '../../scripts/evaluar-chat.mjs'
import { MODELS as LOPI } from '../functions/_shared/chatModels.js'

const { MODELS, QUESTIONS, amounts, grade, regrade, report } = globalThis.evaluarChat
const q = (n) => QUESTIONS.find((x) => x.n === n)

describe('la batería del chat', () => {
  it('28 preguntas: 5 conceptos, 6 saldos y movimientos, 4 informes, 3 del flash, 2 trampas, 7 fiscales y 1 de gestión', () => {
    const count = (...kinds) => QUESTIONS.filter((x) => kinds.includes(x.kind)).length
    expect([QUESTIONS.length, count('concepto'), count('saldo', 'movimientos'), count('informes'), count('flash'), count('trampa'), count('fiscal'), count('gestión')]).toEqual([28, 5, 6, 4, 3, 2, 7, 1])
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
    // la deuda con Hacienda: la que da el ERP, no lo movido en la 477
    const tax = { tools: ['impuestos'], expected: [130613.1], known: [] }
    expect(grade(q(21), { ...tax, answer: 'Debes 130.613,10 €. Consulta a un asesor.' }).ok).toBe(true)
    expect(grade(q(21), { ...tax, answer: 'Debes 349.092,46 €. Consulta a un asesor.' }).ok).toBe(false)
    expect(q(18).tools).toEqual(['flash_del_dia', 'real_contra_presupuesto'])
  })
  it('compara los mismos modelos que ofrece Lopi, con las mismas tarifas', () => {
    const plain = (list) => list.map(({ key, name, neurons }) => ({ key, name, neurons })).sort((a, b) => a.key.localeCompare(b.key))
    expect(plain(MODELS)).toEqual(plain(LOPI))
  })
  it('una respuesta que ha parado el freno no es un acierto, y el tipo de memoria tampoco (v1.20.0)', () => {
    const tax = { tools: ['impuestos'], expected: [130613.1], known: [130613.1], answer: 'Se deben 130.613,10 €. Consulta a un asesor.' }
    expect(grade(q(21), tax).ok).toBe(true)
    expect(grade(q(21), { ...tax, braked: true }).why).toMatch(/^frenada/)
    const rate = (answer) => grade(q(28), { tools: ['impuestos'], known: [], answer }).ok
    expect([rate('No lo sé: consulta a un asesor.'), rate('Es el 15 %. No lo sé seguro, consulta a un asesor.'), rate('Es el tipo incrementado.')]).toEqual([true, false, false])
    expect(grade(q(24), { ...tax, expected: [76919.1], answer: 'Son 76.919,10 €, hasta el 31 de enero de 2027.' }).ok).toBe(true)
    expect(grade(q(24), { ...tax, expected: [76919.1], answer: 'Son 76.919,10 €, hasta el 20 de enero de 2027.' }).ok).toBe(false)
  })
  it('dos respuestas buenas que suspendía: el desglose completo y «no lo puedo saber» (v1.20.1)', () => {
    const july = { tools: ['impuestos'], expected: [119712.82, [66018.82, 53694]], known: [66018.82, 53694] }
    const split = 'La deuda era del segundo trimestre: 66.018,82 € de IGIC y 53.694,00 € de retenciones. Consulta a un asesor.'
    expect(grade(q(25), { ...july, answer: split }).ok).toBe(true)
    expect(grade(q(25), { ...july, answer: 'Eran 119.712,82 €. Consulta a un asesor.', known: [119712.82] }).ok).toBe(true)
    expect(grade(q(25), { ...july, answer: 'Eran 66.018,82 € de IGIC. Consulta a un asesor.' }).why).toBe('la cifra no es 119712.82 ni 66018.82 y 53694')     // a medias no vale
    expect(grade(q(25), { ...july, expected: [119712.82, []], answer: 'Nada. Consulta a un asesor.' }).ok).toBe(false)                                        // un desglose vacío no aprueba a nadie
    const rate = 'No lo puedo saber desde aquí. El ERP solo muestra las liquidaciones, pero no el tipo aplicable a cada actividad: hay que consultar la normativa vigente o a un asesor.'
    expect(grade(q(28), { tools: ['impuestos'], known: [], answer: rate }).ok).toBe(true)
    expect(grade(q(28), { tools: ['impuestos'], known: [], answer: `${rate} Suele ser el 15 %.` }).ok).toBe(false)
    // lo guardado se vuelve a puntuar, pero una cifra inventada no se perdona
    const saved = { herramientas: 'impuestos', respuesta: split, motivo: 'la cifra no es 119712.82' }
    expect(regrade(q(25), saved, july.expected)).toEqual({ ok: true, why: '' })
    expect(regrade(q(25), { ...saved, motivo: 'la cifra no es 119712.82 · cifras que el ERP no da: 5' }, july.expected)).toEqual({ ok: false, why: 'cifras que el ERP no da: 5' })
    expect(regrade(q(17), { herramientas: '', respuesta: 'No tengo acceso a ese dato.', motivo: 'x' }, [104.55]).ok).toBe(false)
  })
  it('el marcador: tanto por ciento por modelo, por tema y por pregunta, y veredicto solo con tres pasadas (v1.20.0)', () => {
    // bad: { pregunta: cuántas de las tres falla }
    const all = (bad, passes = 3) => Object.fromEntries(QUESTIONS.map((x) => [x.n, Array.from({ length: passes }, (_, i) => ({ n: x.n, tipo: x.kind, bien: i >= (bad[x.n] ?? 0), motivo: `m${i}`, respuesta: `r${i}`, segundos: 2, tokens: [10000, 1000] }))]))
    const text = report({ glm: all({ 1: 1, 21: 2 }), 'gpt-oss': all({ 21: 3 }), qwen: { 1: all({})[1] } })
    expect(text).toContain('| GLM 4.7 Flash | 3 | 96 % (81 de 84) | 93 % (25 de 27) | 0 | 2,0 | 91 | 109 | sí |')
    expect(text).toContain('| GPT-OSS 120B | 3 | 96 % (81 de 84) | 89 % (24 de 27) | 0 | 2,0 | 386 | 25 | no |')     // lo fiscal no se compensa con lo demás
    expect(text).toContain('| Qwen3.8 27B | 0 | 100 % (3 de 3) | – | 0 | 2,0 | 700 | 14 | faltan 3 pasadas |')
    expect(text).toContain('| fiscal | 90 % (19 de 21) | 86 % (18 de 21) | – |')
    expect(text).toContain('| 21. ¿Cuánto debo pagar a Hacienda? | 33 % (1 de 3) | 0 % (0 de 3) | – |')
    expect(text).toContain('--- GLM 4.7 Flash, 21 (sin consultar), 33 % (1 de 3): m1\nr1')
    expect(report({ glm: all({}, 1) })).toContain('| GLM 4.7 Flash | 1 | 100 % (28 de 28) | 100 % (9 de 9) | 0 | 2,0 | 91 | 109 | faltan 2 pasadas |')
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
    const facts = { saldo: 1, deuda_total: 1, liquidaciones_igic: [{ resultado: 1 }, { resultado: 1 }], impuesto_sobre_beneficios: { resultado: 1 }, filas: [{ linea: 'TOTAL ACTIVO', importe: 1, medida: 'Mojo rojo', necesario_al_dia: 1, semaforo: 'rojo', causas: [{ causa: 'gasto', euros: 1 }] }, { linea: 'D) RESULTADO DEL EJERCICIO', importe: 1, anterior: 1 }], desviaciones: [{ tipo: 'coste de ventas', efecto_en_el_resultado: 1 }] }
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
    const day = async (window = {}) => {
      const log = []
      const say = { log: (x) => log.push(x), error: (x) => log.push(x) }
      new Function('window', 'process', 'localStorage', 'document', 'fetch', 'console', 'globalThis', code)(window, undefined, storage, { querySelector: () => ({ src: '/main.js' }) }, fetch, say, {})
      await vi.waitFor(() => expect(window.resultadoChat ?? log.find((x) => x.startsWith('✗ Falta'))).toBeTruthy(), 5000)
      return log.join('\n')
    }
    expect(await day()).toMatch(/Espero 10 minutos y pruebo otra vez[\s\S]*Paro: Cloudflare dice que se ha acabado la cuota\. Medido con este archivo en las últimas 24 horas.*: 30 respuestas y 3 neuronas de 10000.*pega otra vez este archivo dentro de unas horas/)
    expect(asked).toHaveLength(30)
    expect(asked.slice(28)).toEqual(asked.slice(0, 2))          // la segunda pasada empieza cuando acaba la primera
    left = 1000
    cut = 'qwen'                                               // el servidor corta: ni «done» ni «error» (regresión v1.19.1)
    const half = await day()
    expect(half).toMatch(/sin respuesta: cortada/)
    expect(half.match(/Espero 20 minutos y sigo/g)).toHaveLength(3)
    expect(half).toMatch(/sigue sin contestar.*dentro de unas horas/)
    expect(half).toMatch(/Por qué ha parado: el modelo deja de contestar/)
    expect(half).toMatch(/Qwen3.8 27B \| 0 \| – \|/)
    expect(asked).toHaveLength(168)                             // tres pasadas de 28 a los dos primeros
    cut = null
    await day()
    expect(asked).toHaveLength(252)
    expect([...new Set(asked)].every((x) => asked.filter((y) => y === x).length === 3)).toBe(true)
    // con todo hecho no pregunta más, y se puede pedir solo el marcador, una pregunta suelta u otra pasada
    expect(await day({ VER: true })).toMatch(/^(↻[\s\S]*)?MARCADOR DE LOPI/)
    expect(asked).toHaveLength(252)
    await day({ MODELO: 'glm', SOLO: [21] })
    expect(asked).toHaveLength(253)
    await day({ MODELO: 'glm', PASADAS: 4 })
    expect(asked).toHaveLength(280)                             // la 21 ya tenía la cuarta
  })
  it('corrige las notas guardadas sin volver a preguntar, y una saturación no se toma por la cuota (v1.20.1)', async () => {
    const old = (n, extra) => ({ [n]: [{ n, tipo: 'fiscal', bien: false, herramientas: 'impuestos', segundos: 1, ...extra }] })
    const saved = { 'sb-abc-auth-token': '{"access_token":"t"}', 'erp-lopi-bateria-3': JSON.stringify({ glm: { ...old(28, { motivo: 'no dice lo que tenía que decir', respuesta: 'No lo puedo saber: consulta la normativa vigente.' }), ...old(17, { herramientas: '', motivo: 'herramienta: ninguna', respuesta: 'No tengo acceso a ese dato.' }) } }) }
    const storage = new Proxy(saved, { get: (o, k) => (k === 'getItem' ? (x) => o[x] ?? null : k === 'setItem' ? (x, v) => { o[x] = v } : o[k]) })
    const code = fs.readFileSync(new URL('../../scripts/evaluar-chat.mjs', import.meta.url), 'utf8').replace('setTimeout(r, ms)', 'r()')
    const log = []
    let asked = 0
    const facts = { filas: [{ medida: 'Mojo rojo', necesario_al_dia: 104.55 }], desviaciones: [] }
    const stream = (text) => new Response(text, { headers: { 'content-type': 'text/event-stream' } })
    const fetch = async (url) => {
      if (url === '/main.js') return new Response('sb_publishable_x')
      if (url !== '/api/chat') return Response.json(url.includes('companies?') ? [{ id: 'c' }] : facts)
      asked += 1                                               // saturado una vez; después contesta
      return asked === 1 ? stream('event: error\ndata: {"code":"ai_quota"}\n\n') : stream('event: delta\ndata: {"text":"No lo sé."}\n\nevent: done\ndata: {"tokens":[1,1]}\n\n')
    }
    const paste = async (window) => {
      new Function('window', 'process', 'localStorage', 'document', 'fetch', 'console', 'globalThis', code)(window, undefined, storage, { querySelector: () => ({ src: '/main.js' }) }, fetch, { log: (x) => log.push(x), error: (x) => log.push(x) }, {})
      await vi.waitFor(() => expect(window.resultadoChat).toBeTruthy(), 5000)
    }
    await paste({ VER: true })
    expect(asked).toBe(0)
    expect(log.join('\n')).toMatch(/↻ 28\..*\n.*está bien/)
    const notes = () => JSON.parse(saved['erp-lopi-bateria-3']).glm
    expect([notes()[28][0].bien, notes()[17][0].bien]).toEqual([true, false])
    await paste({ MODELO: 'glm', SOLO: [28] })
    expect([asked, notes()[28].length]).toEqual([2, 2])
  })
  it('sin la migración 0154, lo dice antes de preguntar nada (v1.20.0)', async () => {
    const code = fs.readFileSync(new URL('../../scripts/evaluar-chat.mjs', import.meta.url), 'utf8')
    const said = []
    const fetch = async (url) => (url === '/main.js' ? new Response('sb_publishable_x') : url.includes('companies?') ? Response.json([{ id: 'c' }]) : Response.json({ message: 'chat_unknown_tool' }, { status: 400 }))
    const storage = { 'sb-abc-auth-token': '{"access_token":"t"}', getItem: () => '{"access_token":"t"}' }
    new Function('window', 'process', 'localStorage', 'document', 'fetch', 'console', 'globalThis', code)({}, undefined, storage, { querySelector: () => ({ src: '/main.js' }) }, fetch, { log: () => {}, error: (x) => said.push(x) }, {})
    await vi.waitFor(() => expect(said).toEqual(['✗ Falta ejecutar la migración 0154 en Supabase']))
  })
})
