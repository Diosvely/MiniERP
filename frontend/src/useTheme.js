import { useEffect, useState } from 'react'
import { effectiveTheme } from './theme'

// v0.66.1 · El tema que se ve ahora; cambia al pulsar el botón o si cambia el del sistema (sin elección guardada)
export function useTheme() {
  const [theme, setState] = useState(effectiveTheme())
  useEffect(() => {
    const update = () => setState(effectiveTheme())
    const mq = globalThis.matchMedia?.('(prefers-color-scheme: dark)')
    mq?.addEventListener?.('change', update)
    globalThis.addEventListener?.('tema', update)
    return () => { mq?.removeEventListener?.('change', update); globalThis.removeEventListener?.('tema', update) }
  }, [])
  return theme
}
