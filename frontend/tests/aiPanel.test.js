import fs from 'node:fs'
import { describe, expect, it } from 'vitest'
import { FIRST_TAB, MAX_MESSAGES, addMessage, panelTabs, sendsOnKey, updateMessage } from '../src/aiPanel'
import es from '../src/i18n/es.js'
import en from '../src/i18n/en.js'

describe('panel de IA (v0.41.2)', () => {
  it('pestañas: Pregunta la primera, siempre; el Tutor si se puede escribir; el Analista siempre, listo solo si la pantalla le pasa su ejercicio', () => {
    expect(panelTabs({ canWrite: true, topic: null })).toEqual([{ id: 'ask', ready: true }, { id: 'tutor', ready: true }, { id: 'analyst', ready: false }])
    expect(panelTabs({ canWrite: true, topic: { kind: 'analyst', year: 2026 } })[2]).toEqual({ id: 'analyst', ready: true })
    expect(panelTabs({ canWrite: false, topic: null }).map((x) => x.id)).toEqual(['ask', 'analyst'])
    // el Balance o Hoy también dicen qué ejercicio enseñan (v1.14.0), pero el Analista sigue siendo solo del EFE y los Ratios
    expect(panelTabs({ canWrite: true, topic: { kind: 'screen', year: 2026 } })[2].ready).toBe(false)
    expect(FIRST_TAB).toBe('ask')
  })
  it('la conversación guarda las últimas 20 preguntas y actualiza la respuesta de cada una', () => {
    let m = []
    for (let i = 1; i <= 25; i++) m = addMessage(m, { id: i, text: `p${i}` })
    expect(m).toHaveLength(MAX_MESSAGES)
    expect(m[0].id).toBe(6)
    m = updateMessage(m, 25, { result: { ok: true } })
    expect(m.at(-1)).toEqual({ id: 25, text: 'p25', result: { ok: true } })
    expect(m[0]).toEqual({ id: 6, text: 'p6' })
  })
  it('Enter envía; Mayús + Enter y la escritura con acentos compuestos no', () => {
    expect(sendsOnKey({ key: 'Enter', shiftKey: false })).toBe(true)
    expect(sendsOnKey({ key: 'Enter', shiftKey: true })).toBe(false)
    expect(sendsOnKey({ key: 'Enter', shiftKey: false, isComposing: true })).toBe(false)
    expect(sendsOnKey({ key: 'a', shiftKey: false })).toBe(false)
  })
  it('textos en los dos idiomas', () => {
    for (const k of ['aiPanelButton', 'aiPanelTitle', 'aiPanelClose', 'aiPanelAsk', 'aiPanelAskAnalyst', 'aiPanelYear', 'tutorLoadedPanel', 'aiYou']) {
      expect(es[k], k).toBeTruthy()
      expect(en[k], k).toBeTruthy()
    }
  })
  it('Lopi dice siempre que es una IA, y el movimiento respeta «reducir movimiento» (v1.18.0)', () => {
    expect([es.aiPanelButton, en.aiPanelButton]).toEqual(['Lopi', 'Lopi'])
    expect([es.ask.intro, es.aiPanelKind, es.aiPanelTitle].every((x) => /\bIA\b/.test(x))).toBe(true)
    expect([en.ask.intro, en.aiPanelKind, en.aiPanelTitle].every((x) => /\bAI\b/.test(x))).toBe(true)
    const css = fs.readFileSync(new URL('../src/lopi.css', import.meta.url), 'utf8')
    expect(css.slice(0, css.indexOf('prefers-reduced-motion: no-preference'))).not.toMatch(/animation/)
  })
})
