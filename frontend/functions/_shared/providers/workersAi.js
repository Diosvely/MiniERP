// =====================================================================
// PROVEEDOR DEL CHAT: WORKERS AI (v1.14.0, ADR 0126)
// ---------------------------------------------------------------------
// El único sitio que sabe cómo habla el modelo. El resto del chat usa un formato propio y sencillo:
//   mensajes      { role: 'system' | 'user', content } · { role: 'assistant', content, calls } · { role: 'tool', id, name, content }
//   herramientas  { name, description, parameters }
//   runTurn       → { text, calls: [{ id, name, args }], tokens: [entrada, salida] | null }, y va dando el texto por onText
// Para cambiar de proveedor se escribe otro archivo con la misma función runTurn.
// =====================================================================

import { DEFAULT_MODEL } from '../chatModels.js'

const CHUNK = 24
const PATIENCE = 45_000          // sin recibir nada en este tiempo, se da por perdido

const outgoing = (model) => (m, i) => {
  if (m.role === 'assistant' && m.calls?.length) {
    return { role: 'assistant', content: m.content ?? '', tool_calls: m.calls.map((c) => ({ id: c.id, type: 'function', function: { name: c.name, arguments: c.args } })) }
  }
  if (m.role === 'tool') return { role: 'tool', tool_call_id: m.id, name: m.name, content: m.content }
  return { role: m.role === 'system' && i > 0 && model.oneSystem ? 'user' : m.role, content: m.content }
}

const patient = (promise) => {
  let timer
  const late = new Promise((_, reject) => { timer = setTimeout(() => reject(new Error('timeout')), PATIENCE) })
  return Promise.race([promise, late]).finally(() => clearTimeout(timer))
}

// Junta los trozos de un turno. Vale para los dos formatos: el de Workers AI (response, tool_calls) y el de «choices»
function collector(onText) {
  let text = ''
  let tokens = null
  const calls = []
  let waiting = ''                                             // el texto sale en trozos de unas palabras, no letra a letra: menos trabajo
  const flush = () => { if (waiting) { onText?.(waiting); waiting = '' } }
  const addText = (t) => { if (typeof t === 'string' && t) { text += t; waiting += t; if (waiting.length >= CHUNK) flush() } }
  const addCall = (c, i) => {
    const f = c?.function ?? c
    const at = Number.isInteger(c?.index) ? c.index : i
    const piece = f?.arguments
    const call = (calls[at] ??= { id: '', name: '', args: '' })
    if (c?.id) call.id = c.id
    if (f?.name) call.name = f.name
    if (typeof piece === 'string') call.args += piece
    else if (piece && typeof piece === 'object') call.args = JSON.stringify(piece)
  }
  return {
    add(data) {
      if (data?.error) throw new Error(String(data.error?.message ?? data.error))
      if (data?.usage) tokens = [data.usage.prompt_tokens ?? 0, data.usage.completion_tokens ?? 0]   // va subiendo: vale el último
      const choice = data?.choices?.[0]
      const part = choice?.delta ?? choice?.message
      if (part) { addText(part.content); part.tool_calls?.forEach(addCall) } else if (data) { addText(data.response); data.tool_calls?.forEach(addCall) }
    },
    end: () => (flush(), {
      text, tokens,
      // «functions.saldo_cuenta» y restos de su formato interno: se queda el nombre
      calls: calls.filter((c) => c?.name).map((c, i) => ({ id: c.id || `call_${i}`, name: c.name.replace(/^functions\./, '').replace(/<\|.*$/s, ''), args: c.args || '{}' })),
    }),
  }
}

// Lo que el modelo razona por dentro llega en cientos de líneas que no se usan. Abrirlas todas gasta el tiempo de proceso de Cloudflare
// (10 ms por petición en el plan sin coste) y, si se acaba, corta la respuesta sin avisar (v1.19.1)
const USEFUL = /"(?:content|response)":\s*"(?!")|"tool_calls":\s*\[\s*\{|"error"/

async function readEvents(stream, onData, signal) {
  const reader = stream.getReader()
  const decoder = new TextDecoder()
  let pending = ''
  let spent = null
  const line = (l) => {
    if (!l.startsWith('data:')) return
    const data = l.slice(5).trim()
    if (!data || data === '[DONE]') return
    if (!USEFUL.test(data)) { if (data.includes('"usage"')) spent = data; return }
    open(data)
  }
  const open = (data) => {
    let parsed
    try { parsed = JSON.parse(data) } catch { return }        // una línea rota no tira la respuesta entera
    onData(parsed)
  }
  try {
    while (!signal?.aborted) {
      const { done, value } = await patient(reader.read())
      if (done) break
      pending += decoder.decode(value, { stream: true })
      const lines = pending.split('\n')
      pending = lines.pop()
      lines.forEach((l) => line(l.trim()))
    }
    line(pending.trim())
    if (spent) open(spent)                                     // el gasto va en la última línea, casi siempre sin texto
  } finally { reader.cancel().catch(() => null) }
}

export async function runTurn({ env, model = DEFAULT_MODEL, messages, tools = [], stream = true, onText, signal }) {
  const out = await patient(env.AI.run(model.id, {
    messages: messages.map(outgoing(model)),
    ...(tools.length ? { tools: tools.map((t) => ({ type: 'function', function: t })) } : {}),
    max_tokens: model.maxTokens, temperature: 0.2, reasoning_effort: 'low', stream,
  }))
  const turn = collector(onText)
  const events = out instanceof ReadableStream ? out : out instanceof Response ? out.body : null
  if (events) await readEvents(events, (d) => turn.add(d), signal)
  else turn.add(out)                                           // algún modelo contesta entero aunque se le pida por trozos
  return turn.end()
}

// Cloudflare retira modelos: desde ese día contesta 410 con el código 5028
export const isGoneError = (e) => /\b(5028|410)\b|deprecated/i.test(String(e?.message ?? e))
// Los dos llegan como 429 y no son lo mismo: 3036 (o 4006), la cuota del día; 3040, el modelo saturado, que se pasa en un rato (v1.20.1)
export const isQuotaError = (e) => /\b(3036|4006)\b|daily|allocation|neuron|quota/i.test(String(e?.message ?? e))
export const isBusyError = (e) => !isQuotaError(e) && /\b(3040|429)\b|capacity|rate.?limit|too many/i.test(String(e?.message ?? e))
// El número del error de Cloudflare, para saber qué ha pasado. Nunca el texto
export const errorNumber = (e) => Number(/\b([345]\d{3}|429)\b/.exec(String(e?.message ?? e))?.[1]) || undefined
