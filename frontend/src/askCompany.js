// PREGÚNTALE A TU EMPRESA (v1.14.0, ADR 0126): la lógica del chat, sin React, para probarla (tests/askCompany.test.js).
// La conversación vive en esta pestaña del navegador y no se guarda en ningún sitio.
import { isScreen } from '../functions/_shared/chatScreens.js'
import { DEFAULT_MODEL, findModel } from '../functions/_shared/chatModels.js'
import { workYear } from './workDate'

export const MAX_CONTENT = 2000   // lo mismo que admite /api/chat por mensaje
const MAX_SENT = 20               // y por conversación

// La pantalla abierta, si es de la lista: la que manda un botón «Pregúntale», o la de la dirección con el año o el día que enseña
export function currentScreen({ parts, topic, about }) {
  if (about) return about
  const section = parts[2] ?? ''
  const options = [topic?.date && `${section}/${topic.date}`, topic?.year && `${section}/${topic.year}`, parts.slice(2).join('/'), section]
  const route = options.find(isScreen)
  return route ? { route, ...(topic?.date ? { date: topic.date } : {}), ...(topic?.year ? { year: topic.year } : {}) } : null
}

// Lo que se está mirando, para preguntar por ello en el chat (v1.14.0): la dirección de la maqueta, el día y el ejercicio
export const aboutOf = (section, { year, toDate }) => ({ route: `${section}/${toDate || year}/3d`, year: Number(year), ...(toDate ? { date: toDate } : {}) })

// De qué ejercicio se habla: el de la pantalla o el de la fecha de trabajo
export const yearOf = (screen, company) => Number(screen?.year ?? workYear(company))

// Las preguntas de ejemplo: las de la pantalla, o las de siempre
export function samplesOf(screen, samples) {
  const section = screen?.route?.split('/')[0]
  return (Object.hasOwn(samples, section ?? '') && samples[section]) || samples.start
}

// Lo que se manda: las últimas preguntas con su respuesta y, al final, la nueva
export function historyFor(turns, question) {
  const past = turns.filter((x) => x.answer).flatMap((x) => [{ role: 'user', content: x.text }, { role: 'assistant', content: x.answer.slice(0, MAX_CONTENT) }])
  const keep = Math.floor((MAX_SENT - 1) / 2) * 2
  return [...past.slice(-keep), { role: 'user', content: question.slice(0, MAX_CONTENT) }]
}

// Lee la respuesta por trozos: «event: …», «data: …» y una línea en blanco
export async function readStream(body, onEvent) {
  const reader = body.getReader()
  const decoder = new TextDecoder()
  let pending = ''
  for (;;) {
    const { done, value } = await reader.read()
    if (done) return
    pending += decoder.decode(value, { stream: true })
    const blocks = pending.split('\n\n')
    pending = blocks.pop()
    for (const b of blocks) {
      const name = /^event: (.*)$/m.exec(b)?.[1]
      const data = /^data: (.*)$/m.exec(b)?.[1]
      if (name && data) onEvent(name, JSON.parse(data))
    }
  }
}

// Lo que cambia en el turno con cada evento
export function applyEvent(turn, name, data) {
  if (name === 'tool') return { ...turn, tools: [...turn.tools, data.label] }
  if (name === 'delta') return { ...turn, answer: turn.answer + data.text }
  if (name === 'sources') return { ...turn, sources: data.filter((s) => isScreen(s.screen)) }
  if (name === 'suggestions') return { ...turn, suggestions: data.slice(0, 3) }
  if (name === 'done') return { ...turn, state: 'done' }
  if (name === 'error') return { ...turn, state: 'error', error: data.code }
  return turn
}
export const newTurn = (id, text, model) => ({ id, text, model, tools: [], answer: '', sources: [], suggestions: [], state: 'busy', error: null })

// El modelo elegido (v1.19.0): se recuerda en este navegador. Si se quitó de la lista, vuelve el de siempre
export function savedModel(storage = globalThis.localStorage) {
  try { return (findModel(storage.getItem('erp-lopi-modelo')) ?? DEFAULT_MODEL).key } catch { return DEFAULT_MODEL.key }
}
export function saveModel(key, storage = globalThis.localStorage) { try { storage.setItem('erp-lopi-modelo', key) } catch { /* sin almacenamiento */ } }
