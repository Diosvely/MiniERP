import { useEffect, useState } from 'react'
import { useI18n } from './i18n'
import { money } from './format'

// v1.2.0 · Lo que comparten las explicaciones de los informes en 3D (ADR 0113)
// Importes con su signo, y los cortos de las etiquetas (en el móvil, sin céntimos)
export function useAmounts() {
  const { language } = useI18n()
  const [narrow, setNarrow] = useState(() => innerWidth / innerHeight < 0.9)
  useEffect(() => {
    const resize = () => setNarrow(innerWidth / innerHeight < 0.9)
    addEventListener('resize', resize)
    return () => removeEventListener('resize', resize)
  }, [])
  const eur = (v) => `${money(v, language)}\u00a0€`
  const whole = (v) => `${Math.round(v).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { useGrouping: 'always' })}\u00a0€`
  return { narrow, eur, whole, signed: (v) => (v < 0 ? `−${eur(-v)}` : eur(v)), short: (v) => `${v < 0 ? '−' : ''}${(narrow ? whole : eur)(Math.abs(v))}` }
}

// El nombre de una partida en el informe, en el idioma elegido
export const officialName = (rows, code, language) => { const r = rows.find((x) => x.code === code); return r ? (language === 'en' ? r.label_en : r.label) : null }
