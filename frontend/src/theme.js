// v0.66.1 · Tema claro u oscuro elegido con el botón de la cabecera.
// Sin elección guardada, la web sigue al sistema (como hasta ahora). Con elección, se guarda en este navegador
// y se marca en <html data-theme="…">: el CSS da prioridad a esa marca sobre la del sistema.
const KEY = 'theme'

export function savedTheme(storage = globalThis.localStorage) {
  try {
    const v = storage?.getItem(KEY)
    return v === 'light' || v === 'dark' ? v : null
  } catch { return null }   // navegador sin almacenamiento: se sigue al sistema
}

export const systemDark = () => Boolean(globalThis.matchMedia?.('(prefers-color-scheme: dark)').matches)

// El tema que se ve: el elegido o, si no hay, el del sistema
export const effectiveTheme = (saved = savedTheme(), dark = systemDark()) => saved ?? (dark ? 'dark' : 'light')

export function applyTheme(saved = savedTheme(), root = globalThis.document?.documentElement) {
  if (!root) return
  if (saved) root.dataset.theme = saved
  else delete root.dataset.theme
}

export function setTheme(next, storage = globalThis.localStorage) {
  try { storage?.setItem(KEY, next) } catch { /* sin almacenamiento: vale para esta visita */ }
  applyTheme(next)
  globalThis.dispatchEvent?.(new Event('tema'))
}
