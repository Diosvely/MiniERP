// PANEL DE IA (v0.41.2): un botón abajo a la derecha abre un panel lateral con las IA de la app, como el chat de una
// web. Va aparte, sin React, para probarlo (tests/aiPanel.test.js).

// Pestañas del panel: Pregunta (v1.14.0, siempre y la primera), el Tutor de asientos (en cualquier pantalla, si se puede
// escribir) y el Analista (solo cuando la pantalla abierta le pasa su ejercicio: el EFE y los Ratios)
export function panelTabs({ canWrite, topic }) {
  const tabs = ['ask']
  if (canWrite) tabs.push('tutor')
  tabs.push('analyst')
  return tabs.map((id) => ({ id, ready: id !== 'analyst' || topic?.kind === 'analyst' }))
}

// La que abre el botón «IA». Una pantalla puede pedir otra (botón «Interpretar con el Analista»)
export const FIRST_TAB = 'ask'

// Conversación del Tutor: se guardan las últimas 20 preguntas (solo en esta pestaña del navegador, nunca en la base
// de datos: lo que escribes puede llevar nombres de terceros)
export const MAX_MESSAGES = 20
export const addMessage = (msgs, msg) => [...msgs, msg].slice(-MAX_MESSAGES)
export const updateMessage = (msgs, id, patch) => msgs.map((m) => (m.id === id ? { ...m, ...patch } : m))

// Enter envía la pregunta; Mayús + Enter hace un salto de línea
export const sendsOnKey = (e) => e.key === 'Enter' && !e.shiftKey && !e.isComposing
