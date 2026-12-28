// =====================================================================
// PROVEEDOR DEL CHAT: WORKERS AI (v1.14.0, ADR 0126)
// ---------------------------------------------------------------------
// El único sitio que sabe cómo habla el modelo. El resto del chat usa un formato propio y sencillo:
//   mensajes      { role: 'system' | 'user', content } · { role: 'assistant', content, calls } · { role: 'tool', id, name, content }
//   herramientas  { name, description, parameters }
//   runTurn       → { text, calls: [{ id, name, args }] }, y va dando el texto por onText
// Para cambiar de proveedor se escribe otro archivo con la misma función runTurn.
// =====================================================================

export const DEFAULT_MODEL = '@cf/openai/gpt-oss-120b'
const MAX_TOKENS = 1500          // incluye lo que el modelo razona por dentro
const PATIENCE = 45_000          // sin recibir nada en este tiempo, se da por perdido

const outgoing = (m) => {
  if (m.role === 'assistant' && m.calls?.length) {
    return { role: 'assistant', content: m.content ?? '', tool_calls: m.calls.map((c) => ({ id: c.id, type: 'function', function: { name: c.name, arguments: c.args } })) }
  }
  if (m.role === 'tool') return { role: 'tool', tool_call_id: m.id, name: m.name, content: m.content }
  return { role: m.role, content: m.content }
}

const patient = (promise) => {
  let timer
  const late = new Promise((_, reject) => { timer = setTimeout(() => reject(new Error('timeout')), PATIENCE) })
  return Promise.race([promise, late]).finally(() => clearTimeout(timer))
}

// Junta los trozos de un turno. Vale para los dos formatos: el de Workers AI (response, tool_calls) y el de «choices»
function collector(onText) {
  let text = ''
  const calls = []
  const addText = (t) => { if (typeof t === 'string' && t) { text += t; onText?.(t) } }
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
      const choice = data?.choices?.[0]
      const part = choice?.delta ?? choice?.message
      if (part) { addText(part.content); part.tool_calls?.forEach(addCall) } else if (data) { addText(data.response); data.tool_calls?.forEach(addCall) }
    },
    end: () => ({
      text,
      // «functions.saldo_cuenta» y restos de su formato interno: se queda el nombre
      calls: calls.filter((c) => c?.name).map((c, i) => ({ id: c.id || `call_${i}`, name: c.name.replace(/^functions\./, '').replace(/<\|.*$/s, ''), args: c.args || '{}' })),
    }),
  }
}

async function readEvents(stream, onData, signal) {
  const reader = stream.getReader()
  const decoder = new TextDecoder()
  let pending = ''
  const line = (l) => {
    if (!l.startsWith('data:')) return
    const data = l.slice(5).trim()
    if (!data || data === '[DONE]') return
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
  } finally { reader.cancel().catch(() => null) }
}

export async function runTurn({ env, messages, tools = [], stream = true, onText, signal }) {
  const out = await patient(env.AI.run(env.CHAT_MODEL || DEFAULT_MODEL, {
    messages: messages.map(outgoing),
    ...(tools.length ? { tools: tools.map((t) => ({ type: 'function', function: t })) } : {}),
    max_tokens: MAX_TOKENS, temperature: 0.2, reasoning_effort: 'low', stream,
  }))
  const turn = collector(onText)
  const events = out instanceof ReadableStream ? out : out instanceof Response ? out.body : null
  if (events) await readEvents(events, (d) => turn.add(d), signal)
  else turn.add(out)                                           // algún modelo contesta entero aunque se le pida por trozos
  return turn.end()
}

export const isQuotaError = (e) => /limit|quota|neuron|429/i.test(String(e?.message ?? e))
