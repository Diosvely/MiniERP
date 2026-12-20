import { useEffect, useState } from 'react'
import { supabase } from './supabase'

// v0.85.0 · Los presupuestos de la empresa (para la tesorería y el circulante previsto): el más reciente primero
export function useBudgets(company, reload = 0) {
  const [budgets, setBudgets] = useState(null)
  const [error, setError] = useState('')
  useEffect(() => {
    let alive = true
    supabase.from('budgets').select('id, year, status, cash_opening_date, cash_opening').eq('company_id', company.id)
      .order('year', { ascending: false }).then(({ data, error: e }) => {
        if (!alive) return
        if (e) return setError(e.code === '42703' || e.code === 'PGRST204' || e.code === '42P01' || e.code === 'PGRST205' ? 'dbMissing11' : e.message)
        setError(''); setBudgets(data ?? [])
      })
    return () => { alive = false }
  }, [company.id, reload])
  return { budgets, error }
}
