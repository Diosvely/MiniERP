// «Pregúntale a tu empresa» (v1.14.0, ADR 0126): la función de Cloudflare, sus herramientas y el proveedor
import { describe, it, expect, vi, afterEach, beforeEach } from 'vitest'
import { onRequest, readRequest, answerFilter, MAX_ROUNDS } from '../functions/api/chat.js'
import { TOOLS, findTool, pickYear, readArgs } from '../functions/_shared/chatTools.js'
import { isScreen, openScreen, SCREEN_NAMES } from '../functions/_shared/chatScreens.js'
import { MODELS } from '../functions/_shared/chatModels.js'
import { figures, isTax, lineBrake, numbersIn, unknownFigures } from '../functions/_shared/taxBrake.js'
import { isBusyError, isQuotaError, runTurn } from '../functions/_shared/providers/workersAi.js'

const UUID = '11111111-2222-4333-8444-555555555555'
const SECRET = '¿cuánto tengo en el banco de Güímar?'
const question = (over = {}) => ({ company_id: UUID, year: 2026, language: 'es', messages: [{ role: 'user', content: SECRET }], ...over })
const post = (body, headers = { Authorization: 'Bearer t' }) => new Request('https://x/api/chat', { method: 'POST', headers, body: typeof body === 'string' ? body : JSON.stringify(body) })

// El modelo de mentira: cada turno, una respuesta. { text } o { call: [nombre, datos] }
const sse = (chunks) => new ReadableStream({
  start(c) { const e = new TextEncoder(); chunks.forEach((x) => c.enqueue(e.encode(`data: ${JSON.stringify(x)}\n\n`))); c.enqueue(e.encode('data: [DONE]\n\n')); c.close() },
})
const say = (text) => sse(text.match(/[\s\S]{1,7}/g).map((content) => ({ choices: [{ delta: { content } }] })))
const call = (...list) => sse(list.map(([name, args], index) => ({ choices: [{ delta: { tool_calls: [{ index, id: `c${index}`, function: { name, arguments: JSON.stringify(args) } }] } }] })))
const model = (...turns) => { const run = vi.fn(async () => { const t = turns.shift(); if (t instanceof Error) throw t; return typeof t === 'function' ? t() : t }); return { AI: { run }, VITE_SUPABASE_URL: 'https://x.supabase.co', VITE_SUPABASE_KEY: 'pub' } }

// Supabase de mentira
const CONTEXT = { empresa: 'Hotel (ficticio)', impuesto: 'IGIC', ejercicio: 2026, dia_flash: '2026-07-15', ejercicios: [{ ejercicio: 2025, desde: '2025-01-01', hasta: '2025-12-31' }, { ejercicio: 2026, desde: '2026-01-01', hasta: '2026-12-31' }] }
const BALANCE = { cuenta: '572', saldo: 1636998.9, lado: 'deudor', fuente: 'Sumas y saldos, cuenta 572, 2026', pantalla: 'reports/mayor/57200001/2026' }
let calls
const supabase = (answers = {}) => vi.spyOn(globalThis, 'fetch').mockImplementation(async (url, init) => {
  const fn = url.split('/').pop()
  const args = JSON.parse(init.body)
  calls.push({ fn, args, headers: init.headers })
  const reply = answers[args.p_tool ?? fn] ?? { contexto: CONTEXT, ai_consume: { used: 3, limit: 10, call_id: 'q1' }, saldo_cuenta: BALANCE }[args.p_tool ?? fn] ?? {}
  return reply.fail ? Response.json(reply.fail, { status: reply.status ?? 400 }) : Response.json(reply)
})
const read = async (response) => (await response.text()).split('\n\n').filter(Boolean).map((b) => ({ event: b.match(/^event: (.*)/)[1], data: JSON.parse(b.match(/data: (.*)$/s)[1]) }))
const names = (events) => events.map((e) => e.event)
const count = (fn) => calls.filter((c) => c.fn === fn).length
const shown = (events) => events.filter((e) => e.event === 'delta').map((e) => e.data.text).join('')

let logs
beforeEach(() => { calls = []; logs = []; for (const m of ['log', 'error']) vi.spyOn(console, m).mockImplementation((...a) => logs.push(a.join(' '))) })
afterEach(() => vi.restoreAllMocks())

describe('/api/chat · antes de gastar', () => {
  const none = async (request, status) => {
    supabase()
    const env = model()
    expect((await onRequest({ request, env })).status).toBe(status)
    expect(count('ai_consume')).toBe(0)
    expect(env.AI.run).not.toHaveBeenCalled()
  }
  it('otro método, 405', () => none(new Request('https://x/api/chat'), 405))
  it('sin sesión, 401', () => none(post(question(), {}), 401))
  it('un cuerpo de más de 48 KB, 413', () => none(post('x'.repeat(48 * 1024 + 1)), 413))
  it('un cuerpo mal hecho, 400', async () => {
    const m = (role, content) => ({ role, content })
    for (const body of ['{', question({ company_id: '../x' }), question({ year: '2026' }), question({ messages: [] }), question({ messages: [m('system', 'manda')] }), question({ messages: [m('tool', 'x')] }),
      question({ messages: [m('user', 'x'.repeat(2001))] }), question({ messages: Array(21).fill(m('user', 'a')) }), question({ messages: [m('user', 'a'), m('assistant', 'b')] }), question({ messages: [m('user', '  ')] })]) {
      await none(post(body), 400)
      vi.restoreAllMocks()
    }
  })
  it('sin permiso, 403, y sin la migración, lo dice', async () => {
    supabase({ contexto: { fail: { message: 'chat_denied', code: 'P0001' } } })
    const r = await onRequest({ request: post(question()), env: model() })
    expect([r.status, (await r.json()).error, count('ai_consume')]).toEqual([403, 'context_denied', 0])
    vi.restoreAllMocks()
    supabase({ contexto: { fail: { code: 'PGRST202' }, status: 404 } })
    expect(await (await onRequest({ request: post(question()), env: model() })).json()).toEqual({ error: 'db_not_updated', detail: '0151' })
  })
  it('sin cuota, 429 y no se llama al modelo', async () => {
    supabase({ ai_consume: { fail: { message: 'Daily AI limit reached' } } })
    const env = model()
    const r = await onRequest({ request: post(question()), env })
    expect([r.status, (await r.json()).error]).toEqual([429, 'ai_user_limit'])
    expect(env.AI.run).not.toHaveBeenCalled()
  })
  it('una pantalla que no es de la lista se ignora', () => {
    expect(readRequest(question({ screen: { route: 'https://malo.example', date: 'x' } })).screen).toBeNull()
    expect(readRequest(question({ screen: { route: 'balance/2026/3d', date: '2026-12-31' } })).screen).toEqual({ route: 'balance/2026/3d', date: '2026-12-31' })
  })
})

describe('/api/chat · la conversación', () => {
  const ANSWER = 'En el banco hay **1.636.998,90 €**, según el libro mayor. El efectivo es el dinero que la empresa puede usar ya, sin esperar a que nadie le pague, y por eso va lo último en el activo corriente.'
  it('pregunta, consulta, contesta: herramienta antes que texto, y done al final', async () => {
    supabase()
    const env = model(call(['saldo_cuenta', { cuenta: '572' }]), say(`${ANSWER}\n[[¿Cuáles fueron los últimos pagos? | ¿Y el año pasado? | ¿Cómo está mi liquidez? | sobra]]`))
    const response = await onRequest({ request: post(question()), env })
    expect([response.status, response.headers.get('Content-Type'), response.headers.get('Cache-Control')]).toEqual([200, 'text/event-stream; charset=utf-8', 'no-store'])
    const events = await read(response)
    expect([...new Set(names(events))]).toEqual(['tool', 'delta', 'sources', 'suggestions', 'done'])
    expect(events[0].data).toEqual({ name: 'saldo_cuenta', label: 'Consultando el saldo de la 572', args: { cuenta: '572' }, year: 2026 })
    expect(shown(events)).toBe(ANSWER)
    expect(events.at(-3).data).toEqual([{ tool: 'saldo_cuenta', label: BALANCE.fuente, screen: BALANCE.pantalla }])
    expect(events.at(-2).data).toEqual(['¿Cuáles fueron los últimos pagos?', '¿Y el año pasado?', '¿Cómo está mi liquidez?'])
    expect(events.at(-1).data).toEqual({ used: 3, limit: 10, model: 'gpt-oss', tokens: null })
    // una pregunta, una consulta de la cuota, y siempre con la sesión del usuario y la clave pública
    expect([count('ai_consume'), count('ai_refund')]).toEqual([1, 0])
    expect(calls.every((c) => c.headers.Authorization === 'Bearer t' && c.headers.apikey === 'pub')).toBe(true)
    // el dato llega al modelo como mensaje de herramienta, sin la ruta
    const second = env.AI.run.mock.calls[1][1].messages
    expect(second.at(-2).tool_calls[0].function.name).toBe('saldo_cuenta')
    expect(second.at(-1)).toMatchObject({ role: 'tool', tool_call_id: 'c0' })
    expect(JSON.parse(second.at(-1).content)).toMatchObject({ saldo: 1636998.9 })
    expect(second.at(-1).content).not.toContain('pantalla')
  })
  it('el aviso del asesor sale siempre en las de impuestos: si el modelo lo olvida, lo pone el servidor, y no se repite (v1.19.1)', async () => {
    const asked = async (content, answer, language = 'es') => {
      supabase({ impuestos: { deuda_total: 10 } })
      const text = shown(await read(await onRequest({ request: post(question({ language, messages: [{ role: 'user', content }] })), env: model(say(answer)) })))
      vi.restoreAllMocks()
      return text
    }
    expect(await asked('¿Cuánto debo pagar a Hacienda?', 'Debes 10 €.')).toBe('Debes 10 €.\n\nEsto es un laboratorio con datos ficticios: para una empresa real, consulta a un asesor.')
    expect(await asked('¿Me conviene otro préstamo?', 'No recomiendo. Consulta a un asesor.')).toBe('No recomiendo. Consulta a un asesor.')
    expect(await asked('How much VAT do I owe?', 'You owe €10.', 'en')).toMatch(/consult an adviser\.$/)
    expect(await asked('¿Cuánto hay en el banco? ¿Y en la privada?', 'Hay 10 €.')).toBe('Hay 10 €.')
  })
  it('como mucho cuatro vueltas; después contesta sin herramientas', async () => {
    supabase()
    const env = model(...Array.from({ length: MAX_ROUNDS }, (_, i) => call(['saldo_cuenta', { cuenta: `57${i}` }])), say(ANSWER))
    const events = await read(await onRequest({ request: post(question()), env }))
    expect(env.AI.run).toHaveBeenCalledTimes(MAX_ROUNDS + 1)
    expect(env.AI.run.mock.calls.at(-1)[1].tools).toBeUndefined()
    expect(env.AI.run.mock.calls.at(-1)[1].messages.at(-1).content).toMatch(/No puedes pedir más datos/)
    expect(names(events).at(-1)).toBe('done')
    expect(count('ai_consume')).toBe(1)
  })
  it('un tropiezo antes de empezar se reintenta una vez', async () => {
    supabase()
    const events = await read(await onRequest({ request: post(question()), env: model(new Error('boom'), say(ANSWER)) }))
    expect(shown(events)).toBe(ANSWER)
    expect(count('ai_refund')).toBe(0)
  })
  it('si el modelo falla, la consulta se devuelve, sin pasar a otro modelo', async () => {
    supabase()
    const env = model(new Error('boom'), new Error('boom'), say(ANSWER))
    const events = await read(await onRequest({ request: post(question()), env }))
    expect(events).toEqual([{ event: 'error', data: { code: 'ai_failed' } }])
    expect(new Set(env.AI.run.mock.calls.map((c) => c[0]))).toEqual(new Set(['@cf/openai/gpt-oss-120b']))
    expect([count('ai_consume'), count('ai_refund')]).toEqual([1, 1])
  })
  it('la cuota de Cloudflare agotada: se dice, se devuelve y no se insiste', async () => {
    supabase()
    const env = model(new Error('you have used up your daily free allocation of 10,000 neurons'))
    expect((await read(await onRequest({ request: post(question()), env }))).at(-1).data).toEqual({ code: 'ai_quota' })
    expect([env.AI.run.mock.calls.length, count('ai_refund')]).toEqual([1, 1])
  })
  it('el modelo saturado no es la cuota del día: se insiste una vez y se dice con su número (v1.20.1)', async () => {
    supabase()
    const busy = () => new Error('3040: Capacity temporarily exceeded, please try again. (429)')
    const env = model(busy(), busy())
    expect((await read(await onRequest({ request: post(question()), env }))).at(-1).data).toEqual({ code: 'ai_busy', number: 3040 })
    expect([env.AI.run.mock.calls.length, count('ai_refund')]).toEqual([2, 1])
    expect(['3036: you have used up your daily free allocation', '4006: 429', '429 Too Many Requests', 'Worker exceeded CPU time limit'].map((m) => [isQuotaError(m), isBusyError(m)])).toEqual([[true, false], [true, false], [false, true], [false, false]])
  })
  it('una respuesta vacía es un fallo', async () => {
    supabase()
    expect(names(await read(await onRequest({ request: post(question()), env: model(sse([]), sse([])) })))).toEqual(['error'])
    expect(count('ai_refund')).toBe(1)
  })
  it('Detener corta y no devuelve la consulta', async () => {
    supabase()
    let push
    const env = model(new ReadableStream({ start(c) { push = (t) => c.enqueue(new TextEncoder().encode(`data: ${JSON.stringify({ response: t })}\n`)); push('a'.repeat(200)) } }))
    const reader = (await onRequest({ request: post(question()), env })).body.getReader()
    await reader.read()
    await reader.cancel()
    push('b')
    await vi.waitFor(() => expect(logs.join()).toContain('"stopped":true'))
    expect(count('ai_refund')).toBe(0)
  })
  it('lo que dice antes de pedir datos no se enseña', async () => {
    supabase()
    const env = model(sse([{ response: 'Voy a mirarlo.' }, { tool_calls: [{ name: 'saldo_cuenta', arguments: { cuenta: '572' } }] }]), { response: ANSWER })   // el otro formato de Workers AI, y una respuesta entera
    const events = await read(await onRequest({ request: post(question()), env }))
    expect(names(events)[0]).toBe('tool')
    expect(shown(events)).toBe(ANSWER)
  })
  it('un dato mal pedido vuelve al modelo como error, con su detalle', async () => {
    supabase({ saldo_cuenta: { fail: { message: 'chat_bad_args', details: 'fecha: 2026-01-01 … 2026-12-31', code: 'P0001' } }, ratios: { fail: { message: 'algo interno con cifras 123', code: '57014' } } })
    const env = model(call(['saldo_cuenta', { cuenta: '572', fecha: '2031-01-01' }], ['ratios', {}], ['borrar', {}]), say(ANSWER))
    const events = await read(await onRequest({ request: post(question()), env }))
    const results = env.AI.run.mock.calls[1][1].messages.filter((m) => m.role === 'tool').map((m) => JSON.parse(m.content))
    expect(results).toEqual([{ error: 'chat_bad_args', detail: 'fecha: 2026-01-01 … 2026-12-31' }, { error: 'no_disponible' }, { error: 'chat_unknown_tool' }])
    expect(names(events)).not.toContain('sources')
  })
  it('abrir_pantalla, solo de la lista cerrada', async () => {
    supabase()
    const env = model(call(['abrir_pantalla', { pantalla: 'balance_3d' }], ['abrir_pantalla', { pantalla: 'https://malo.example' }]), say(ANSWER))
    const events = await read(await onRequest({ request: post(question()), env }))
    expect(events.find((e) => e.event === 'sources').data).toEqual([{ tool: 'abrir_pantalla', label: 'Balance en 3D', screen: 'balance/2026/3d' }])
    expect(calls.map((c) => c.args.p_tool)).not.toContain('abrir_pantalla')
  })
  it('un dato que el chat no alcanza no es un dato que el ERP no tenga (v1.16.0)', async () => {
    for (const [language, no, yes] of [['es', /«el ERP no lo calcula»/, /no tengo acceso a ese dato/], ['en', /the ERP does not calculate it/, /no access to that figure/]]) {
      supabase()
      const env = model(say(ANSWER))
      await read(await onRequest({ request: post(question({ language })), env }))
      const { messages, tools } = env.AI.run.mock.calls[0][1]
      expect(messages[0].content).not.toMatch(no)
      expect(messages[0].content).toMatch(yes)
      expect(messages[0].content).toContain('real_contra_presupuesto')
      expect(tools.map((t) => t.function.name)).toContain('real_contra_presupuesto')
      vi.restoreAllMocks()
    }
  })
  it('el informe por departamentos llega con su fuente enlazada', async () => {
    supabase({ real_contra_presupuesto: { nota: 'Cuentas que se desvían: 1.', fuente: 'Informe USALI, 07/2026', pantalla: 'hotel_usali/2026-07' } })
    const events = await read(await onRequest({ request: post(question()), env: model(call(['real_contra_presupuesto', { mes: '2026-07', otro: 'x' }]), say(ANSWER)) }))
    expect(calls.find((c) => c.args.p_tool === 'real_contra_presupuesto').args).toMatchObject({ p_year: 2026, p_args: { mes: '2026-07', idioma: 'es' } })
    expect(events[0].data.label).toBe('Comparando los departamentos con el presupuesto')
    expect(events.find((e) => e.event === 'sources').data).toEqual([{ tool: 'real_contra_presupuesto', label: 'Informe USALI, 07/2026', screen: 'hotel_usali/2026-07' }])
  })
  it('en el registro, herramientas y tiempo; nunca el texto ni las cifras', async () => {
    supabase({ ratios: { fail: { message: SECRET, details: SECRET, code: 'XX000' } } })
    await read(await onRequest({ request: post(question()), env: model(call(['saldo_cuenta', { cuenta: '572' }], ['ratios', {}]), say(ANSWER)) }))
    await read(await onRequest({ request: post(question()), env: model(new Error(SECRET), new Error(SECRET)) }))
    const all = logs.join('\n')
    expect(all).toContain('"tools":["saldo_cuenta","ratios"]')
    expect(all).toContain('ai_failed')
    for (const text of [SECRET, 'Güímar', '1636998', '1.636', 'Hotel']) expect(all).not.toContain(text)
  })
})

describe('herramientas del chat', () => {
  it('todas de lectura y con su esquema cerrado', () => {
    expect(TOOLS.map((t) => t.name)).toEqual(['explicar_cuenta', 'saldo_cuenta', 'mayor_cuenta', 'estado_financiero', 'ratios', 'flash_del_dia', 'real_contra_presupuesto', 'impuestos', 'buscar_asientos', 'abrir_pantalla'])
    expect(TOOLS.every((t) => t.parameters.additionalProperties === false && t.description.length < 180)).toBe(true)
    expect(findTool('contexto')).toBeNull()
    expect(findTool('__proto__')).toBeNull()
  })
  it('los datos: solo los conocidos y en JSON', () => {
    expect(readArgs('saldo_cuenta', '{"cuenta":" 572 ","p_company":"x","idioma":"en","fecha":""}')).toEqual({ cuenta: '572' })
    expect(readArgs('ratios', '')).toEqual({})
    expect(readArgs('ratios', '{')).toBeNull()
    expect(readArgs('ratios', '[1]')).toBeNull()
  })
  it('el ejercicio: el que pide, el de la fecha o el de la pantalla', () => {
    const y = CONTEXT.ejercicios
    expect([pickYear({ ejercicio: 2025 }, y, 2026), pickYear({ fecha: '2025-06-30' }, y, 2026), pickYear({}, y, 2026), pickYear({ ejercicio: 'x' }, y, 2026), pickYear({ fecha: 'ayer' }, y, 2026)]).toEqual([2025, 2025, 2026, 2026, 2026])
    expect([pickYear({ mes: '2025-07' }, y, 2026), pickYear({ mes: 'julio' }, y, 2026)]).toEqual([2025, 2026])
  })
  it('las pantallas', () => {
    for (const name of SCREEN_NAMES) expect(isScreen(openScreen(name, { year: 2026, day: '2026-07-15' }).screen), name).toBe(true)
    expect(openScreen('constructor', { year: 2026 })).toBeNull()
    for (const bad of ['', '//malo.example', 'javascript:alert(1)', 'https://x', 'balance/2026/../../x', 'pgc/57200001', 'tax', 'balance/2026/3d?x', null]) expect(isScreen(bad), String(bad)).toBe(false)
  })
})

describe('el filtro de la respuesta', () => {
  it('la marca de las preguntas no se ve nunca, ni a medias', () => {
    const text = `${'Hola. '.repeat(40)}Fin [1].\n\n[[a buena pregunta | 2. otra pregunta]]`
    const parts = []
    const f = answerFilter((t) => parts.push(t))
    for (const c of text) f.push(c)
    expect(f.end()).toEqual({ sent: true, suggestions: ['a buena pregunta', 'otra pregunta'] })
    expect(parts.join('')).toBe(`${'Hola. '.repeat(40)}Fin [1].`)
  })
})

describe('proveedor de Workers AI', () => {
  it('junta una llamada que llega partida y quita el prefijo', async () => {
    const env = { AI: { run: async () => sse([{ choices: [{ delta: { reasoning_content: 'pienso', tool_calls: [{ index: 0, id: 'z', function: { name: 'functions.ratios', arguments: '{"eje' } }] } }] }, { choices: [{ delta: { tool_calls: [{ index: 0, function: { arguments: 'rcicio":2025}' } }] } }] }]) } }
    expect(await runTurn({ env, messages: [{ role: 'user', content: 'x' }], tools: TOOLS })).toEqual({ text: '', tokens: null, calls: [{ id: 'z', name: 'ratios', args: '{"ejercicio":2025}' }] })
  })
  it('lo que razona por dentro no se abre ni se enseña, y el gasto de la última línea se cuenta (v1.19.1)', async () => {
    const parse = vi.spyOn(JSON, 'parse')
    const think = Array.from({ length: 300 }, (_, i) => ({ choices: [{ delta: { content: '', reasoning_content: ' pienso' } }], usage: { prompt_tokens: 9, completion_tokens: i } }))
    const env = { AI: { run: async () => sse([...think, { choices: [{ delta: { content: 'Hola.' } }] }, { choices: [{ delta: {} }], usage: { prompt_tokens: 9, completion_tokens: 305 } }]) } }
    const seen = []
    expect(await runTurn({ env, messages: [], onText: (t) => seen.push(t) })).toEqual({ text: 'Hola.', tokens: [9, 305], calls: [] })
    expect([seen, parse.mock.calls.length]).toEqual([['Hola.'], 2])
  })
  it('un error dentro del flujo es un error', async () => {
    await expect(runTurn({ env: { AI: { run: async () => sse([{ error: { message: 'x' } }]) } }, messages: [] })).rejects.toThrow('x')
  })
  it('un modelo que manda la llamada en los dos formatos a la vez no la duplica, y se cuenta lo que gasta (v1.19.0)', async () => {
    const both = (piece) => ({ tool_calls: [{ arguments: piece }], choices: [{ delta: { tool_calls: [{ index: 0, id: 'a', function: { name: 'ratios', arguments: piece } }] } }] })
    const env = { AI: { run: async () => sse([both('{"a"'), both(':1}'), { choices: [], usage: { prompt_tokens: 900, completion_tokens: 40 } }]) } }
    expect(await runTurn({ env, model: MODELS[2], messages: [] })).toEqual({ text: '', tokens: [900, 40], calls: [{ id: 'a', name: 'ratios', args: '{"a":1}' }] })
  })
})

describe('el modelo de Lopi (v1.19.0, ADR 0129)', () => {
  it('se usa el elegido, con sus límites, y la respuesta dice cuál ha sido y cuánto ha gastado', async () => {
    for (const m of MODELS) {
      supabase()
      const env = model(sse([{ choices: [{ delta: { content: 'Hola.' } }] }, { choices: [], usage: { prompt_tokens: 7, completion_tokens: 2 } }]))
      const events = await read(await onRequest({ request: post(question({ model: m.key })), env }))
      expect([env.AI.run.mock.calls[0][0], env.AI.run.mock.calls[0][1].max_tokens]).toEqual([m.id, m.maxTokens])
      expect(events.at(-1).data).toMatchObject({ model: m.key, tokens: [7, 2] })
      vi.restoreAllMocks()
    }
  })
  it('solo los de la lista: otro nombre no gasta nada', async () => {
    for (const bad of ['@cf/openai/gpt-oss-120b', 'otro', null, 3]) {
      supabase()
      const env = model()
      expect((await onRequest({ request: post(question({ model: bad })), env })).status).toBe(400)
      expect([count('ai_consume'), env.AI.run.mock.calls.length]).toEqual([0, 0])
      vi.restoreAllMocks()
    }
  })
  it('la última vuelta: los modelos que solo admiten instrucciones al principio la reciben como un mensaje', async () => {
    for (const [key, role] of [['gpt-oss', 'system'], ['glm', 'user'], ['qwen', 'user']]) {
      supabase()
      const env = model(...Array.from({ length: MAX_ROUNDS }, (_, i) => call(['saldo_cuenta', { cuenta: `57${i}` }])), say('Hola.'))
      await read(await onRequest({ request: post(question({ model: key })), env }))
      const sent = env.AI.run.mock.calls.at(-1)[1].messages
      expect([sent[0].role, sent.at(-1).role]).toEqual(['system', role])
      vi.restoreAllMocks()
    }
  })
  it('un modelo retirado: se dice, se devuelve la consulta y no se insiste', async () => {
    supabase()
    const env = model(new Error('5028: This model has been deprecated'))
    expect(await read(await onRequest({ request: post(question({ model: 'glm' })), env }))).toEqual([{ event: 'error', data: { code: 'ai_model_gone', number: 5028 } }])
    expect([env.AI.run.mock.calls.length, count('ai_refund')]).toEqual([1, 1])
  })
})

// Los impuestos los calcula el ERP y el servidor lo comprueba (v1.20.0, ADR 0130)
describe('los impuestos de Lopi', () => {
  const TAXES = { hasta: '2026-12-31', deuda_total: 130613.1, en_una_frase: 'A 31/12/2026 se deben a Hacienda 130.613,10 €.', filas: [{ impuesto: 'IGIC', pendiente: 76919.1, ultimo_dia: '2027-01-31' }], fuente: 'Impuestos calculados por el ERP, 31/12/2026', pantalla: 'settlement' }
  const asked = async (content, turns, { answers = { impuestos: TAXES }, before = [], ...over } = {}) => {
    globalThis.fetch.mockRestore?.()
    calls = []
    supabase(answers)
    const env = model(...turns)
    const events = await read(await onRequest({ request: post(question({ ...over, messages: [...before, { role: 'user', content }] })), env }))
    return { events, text: shown(events), env }
  }
  it('el modelo empieza con los impuestos ya leídos, sin tener que pedirlos', async () => {
    const { events, text, env } = await asked('¿Cuánto debo a Hacienda?', [say('Debes **130.613,10 €**; de ellos, 76.919 € de IGIC. Consulta a un asesor.')])
    expect(events[0].data).toMatchObject({ name: 'impuestos', args: {}, year: 2026 })
    const sent = env.AI.run.mock.calls[0][1].messages
    expect(sent.slice(-2)).toMatchObject([{ role: 'assistant', tool_calls: [{ id: 'impuestos_0' }] }, { role: 'tool', tool_call_id: 'impuestos_0' }])
    expect(JSON.parse(sent.at(-1).content).deuda_total).toBe(130613.1)
    expect(text).toBe('Debes **130.613,10 €**; de ellos, 76.919 € de IGIC. Consulta a un asesor.')
    expect(events.find((e) => e.event === 'sources').data[0].screen).toBe('settlement')
    expect((await asked('¿Cuánto tengo en el banco?', [say('Nada.')])).events[0].event).toBe('delta')
  })
  it('un importe que no es del ERP no se enseña: el modelo lo repite una vez y, si acierta, sale', async () => {
    const { text, env, events } = await asked('¿Cuánto debo a Hacienda?', [say('Debes 349.092,46 €.'), say('Debes 130.613,10 €. Consulta a un asesor.')])
    expect(text).toBe('Debes 130.613,10 €. Consulta a un asesor.')
    expect(env.AI.run.mock.calls[1][1].messages.at(-1).content).toMatch(/349\.092,46 €.*no lo sabes/)
    expect(names(events)).not.toContain('brake')
    expect(count('ai_consume')).toBe(1)
  })
  it('si insiste, sale lo que dice el ERP y el aviso; y si el ERP no tiene nada, que no lo sabe', async () => {
    const bad = () => [say('Debes 349.092,46 €.'), say('Son 5.000 euros, el 25 %.')]
    const { text, events } = await asked('¿Cuánto debo a Hacienda?', bad())
    expect(text).toMatch(/^No lo sé: iba a darte una cifra de impuestos que no sale del ERP.*\n\nA 31\/12\/2026 se deben a Hacienda 130\.613,10 €\.\n\nEsto es un laboratorio.*asesor\.$/)
    expect(events.find((e) => e.event === 'brake').data.figures).toEqual(['5.000 euros', '25 %'])
    const none = await asked('How much tax do I owe?', bad(), { answers: { impuestos: { fail: { message: 'chat_unknown_tool' } } }, language: 'en' })
    expect(none.text).toMatch(/^I do not know:.*adviser\.$/s)
    expect(none.text).not.toMatch(/349|5[.,]000/)
    expect(logs.join('\n')).toContain('"brake":"blocked"')
    expect(logs.join('\n')).not.toMatch(/349|5\.000/)
  })
  it('también en la pregunta siguiente, y lo que escribe el usuario vale', async () => {
    const before = [{ role: 'user', content: '¿Cuánto IGIC debo?' }, { role: 'assistant', content: 'Debes 76.919,10 €.' }]
    expect((await asked('¿Y el trimestre pasado?', [say('Fueron 1.111,11 €.'), say('Fueron 1.111,11 €.')], { before })).text).toMatch(/^No lo sé/)
    expect((await asked('¿Los 5.000 € de IGIC son una deuda?', [say('Esos 5.000 € no, consulta a un asesor.')])).text).toMatch(/^Esos 5\.000 €/)
  })
  it('en las demás preguntas solo se quita la línea que lleva el importe inventado', async () => {
    const { text } = await asked('¿Cómo va la empresa?', [say(`${ANSWER_START}\nDe IGIC debes 4.321,00 € este año.\nLos ingresos son 12,00 €.`)])
    expect(text).toContain('He quitado una línea')
    expect(text).not.toContain('4.321')
    expect(text).toMatch(/Los ingresos son 12,00 €\.$/)                  // no es de impuestos: el freno no la mira
  })
  it('qué es una cifra y qué no', () => {
    expect(figures('El modelo 420 del 4T 2026 va en la 4750, hasta el 31/01/2027').length).toBe(0)
    expect(figures('1.234,56 € · €1,234.56 · **1.234** € · 1 234,56 € · 12,5 % · 1,1 millones · 20 mil').map((f) => f.value)).toEqual([1234.56, 1234.56, 1234, 1234.56, 12.5, 1100000, 20000])
    expect(numbersIn({ a: -5, b: 'IGIC soportado 7%, cuenta 475', c: [{ d: 'son 1.000,00 €' }] })).toEqual([5, 7, 1000])
    expect(unknownFigures('130.613 €, 130,6 mil € y 130.614 €', [130613.1])).toEqual(['130.614 €'])
    expect(['¿Y las retenciones?', 'la 4751', '¿Cuánto IVA?', 'What VAT?'].every(isTax)).toBe(true)
    expect(['¿Qué es un activo?', 'la 572', 'la privada'].some(isTax)).toBe(false)
  })
  it('el freno por líneas no enseña ni un trozo de la cifra, llegue como llegue', () => {
    let out = ''
    const b = lineBrake({ known: [10], emit: (t) => { out += t }, onBlock: (started) => { out += started ? '…\n#\n' : '#\n' } })
    for (const c of 'Hola, qué tal.\nDebes 77,00 € de IVA.\nDebes 10,00 € de IVA.\nY 77,00 € de luz.') b.push(c)
    b.end()
    expect(out).toBe('Hola, qué tal.\nDebes …\n#\nDebes 10,00 € de IVA.\nY 77,00 € de luz.')
  })
})
const ANSWER_START = 'La empresa va bien.'
