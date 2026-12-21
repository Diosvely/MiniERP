// v0.92.0 · COMERCIO y v0.93.0 · HOTEL: lo que comparten sus pantallas (llamar a una función, el ejercicio y el mes,
// quién puede escribir y cómo se enseña un %). Vive aparte de los componentes para que la recarga en caliente funcione.
import { useEffect, useState } from 'react'
import { supabase } from './supabase'

export function useRpc(fn, args, deps) {
  const [state, setState] = useState({ data: null, error: '', loaded: false })
  useEffect(() => {
    let alive = true
    supabase.rpc(fn, args).then(({ data, error }) => {
      if (!alive) return
      setState({ data, loaded: true, error: error ? (error.code === 'PGRST202' || error.code === '42883' ? 'dbMissing' : error.message) : '' })
    })
    return () => { alive = false }
  }, deps)   // eslint-disable-line react-hooks/exhaustive-deps
  return state
}

// El ejercicio y el mes de la pantalla: por defecto, el primer ejercicio abierto y su enero
export function usePeriod(company) {
  const [years, setYears] = useState([])
  const [year, setYear] = useState(null)
  const [month, setMonth] = useState(1)
  useEffect(() => {
    let alive = true
    supabase.from('fiscal_years').select('year, status').eq('company_id', company.id).order('year').then(({ data }) => {
      if (!alive) return
      const ys = (data ?? []).map((y) => y.year)
      setYears(ys)
      setYear((data ?? []).find((y) => y.status === 'open')?.year ?? ys[ys.length - 1] ?? new Date().getFullYear())
    })
    return () => { alive = false }
  }, [company.id])
  return { years, year, setYear, month, setMonth }
}

export const canWriteIn = (company, readOnly) => !readOnly && ['admin', 'accountant'].includes(company.my_role)
export const pctText = (v, language) => (v == null ? '—' : `${Number(v).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} %`)
// Un número entero con su punto de millar siempre (7.000 y no 7000)
export const intText = (v, language) => Number(v ?? 0).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { useGrouping: 'always' })
