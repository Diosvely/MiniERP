import { describe, expect, it } from 'vitest'
import { applyTheme, effectiveTheme, savedTheme, setTheme } from '../src/theme.js'

// v0.66.1 · Botón de tema claro / oscuro
const store = (v) => { const m = new Map(v ? [['theme', v]] : []); return { getItem: (k) => m.get(k) ?? null, setItem: (k, x) => m.set(k, x) } }

describe('tema claro / oscuro', () => {
  it('sin elección guardada se sigue al sistema', () => {
    expect(effectiveTheme(null, true)).toBe('dark')
    expect(effectiveTheme(null, false)).toBe('light')
  })
  it('la elección guardada manda sobre el sistema', () => {
    expect(effectiveTheme('light', true)).toBe('light')
    expect(effectiveTheme('dark', false)).toBe('dark')
  })
  it('solo vale «light» o «dark»; lo demás, o un navegador sin almacenamiento, es «sin elección»', () => {
    expect(savedTheme(store('dark'))).toBe('dark')
    expect(savedTheme(store('azul'))).toBe(null)
    expect(savedTheme({ getItem: () => { throw new Error('bloqueado') } })).toBe(null)
  })
  it('marca <html data-theme> con la elección y la quita sin elección', () => {
    const root = { dataset: {} }
    applyTheme('dark', root)
    expect(root.dataset.theme).toBe('dark')
    applyTheme(null, root)
    expect(root.dataset.theme).toBeUndefined()
  })
  it('guardar la elección la deja guardada', () => {
    const s = store(null)
    setTheme('dark', s)
    expect(savedTheme(s)).toBe('dark')
  })
})
