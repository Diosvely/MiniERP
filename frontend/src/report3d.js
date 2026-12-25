import { useEffect, useState } from 'react'
import { useI18n } from './i18n'
import { supabase } from './supabase'
import { money, shortDate } from './format'
import { fill } from './balance3d'

// v1.2.0 · Lo que comparten las explicaciones de los informes en 3D (ADR 0113)
// Una función del ERP; si falla, la promesa se rechaza con su error
export const ask = (name, args) => supabase.rpc(name, args).then(({ data, error }) => { if (error) throw error; return data ?? [] })
// El Balance o la PyG en el modelo PYMES, a la fecha y con la simulación de la pantalla
export const loadStatement = (statement, { company, year, toDate, drafts }) => () => ask('financial_statement', {
  p_company: company.id, p_year: Number(year), p_statement: statement, p_to_date: toDate || null, p_drafts: drafts, p_model: 'pymes',
})
// «Empresa · año 2026, hasta 31/12/2026», con el texto de cada informe
export const placeOf = (t, dated, { company, year, toDate, drafts }) =>
  `${company.name} · ${fill(t(dated), { y: year, d: shortDate(toDate || `${year}-12-31`) })}${drafts ? ` · ${t('b3d.simulated')}` : ''}`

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
