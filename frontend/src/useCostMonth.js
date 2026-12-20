import { useCallback, useEffect, useState } from 'react'
import { supabase } from './supabase'
import { defaultMonth } from './costs'

// v0.72.0 · Lo que leen las tres pantallas de Costes: los centros, los productos, los meses de la empresa y el cálculo
// del mes elegido (erp.cost_month_calc). Sin la migración 0111, «dbMissing».
// v0.75.0: con margin, también erp.cost_margin (el margen de contribución y el punto muerto del mes)
// v0.76.0: con budget, también erp.budget_vs_actual (el presupuesto frente a real del mes)
// v0.85.0: con flexible, erp.budget_flexible en lugar del frente a real (el presupuesto flexible del mes)
export function useCostMonth(company, { withInputs = false, margin = false, budget = false, flexible = false } = {}) {
  const [data, setData] = useState(null)   // { centers, products, months, month, calc, inputs, flows }
  const [monthId, setMonthId] = useState(null)
  const [error, setError] = useState('')
  const [reload, setReload] = useState(0)

  useEffect(() => {
    let alive = true
    Promise.all([
      supabase.from('cost_centers').select('*').eq('company_id', company.id).order('sort'),
      supabase.from('cost_products').select('*').eq('company_id', company.id).order('sort'),
      supabase.from('cost_months').select('*').eq('company_id', company.id).order('year', { ascending: false }).order('month', { ascending: false }),
    ]).then(async ([c, p, m]) => {
      if (!alive) return
      const e = c.error ?? p.error ?? m.error
      if (e) return setError(e.code === '42P01' || e.code === 'PGRST205' ? 'dbMissing' : e.message)
      const months = m.data ?? []
      const month = months.find((x) => x.id === monthId) ?? defaultMonth(months)   // v0.73.0: el primero en borrador
      let calc = null, inputs = [], flows = [], marginData = null, budgetData = null
      if (month) {
        const [k, i, f, g, bv] = await Promise.all([
          supabase.rpc('cost_month_calc', { p_month: month.id }),
          withInputs ? supabase.from('cost_inputs').select('*').eq('month_id', month.id).order('sort') : Promise.resolve({ data: [] }),
          withInputs ? supabase.from('cost_flows').select('*').eq('month_id', month.id) : Promise.resolve({ data: [] }),
          margin ? supabase.rpc('cost_margin', { p_month: month.id }) : Promise.resolve({ data: null }),
          flexible ? supabase.rpc('budget_flexible', { p_month: month.id })
            : budget ? supabase.rpc('budget_vs_actual', { p_month: month.id }) : Promise.resolve({ data: null }),
        ])
        if (!alive) return
        const e2 = k.error ?? i.error ?? f.error
        if (e2) return setError(e2.message)
        if (g.error) return setError(g.error.code === 'PGRST202' || g.error.code === '42883' ? 'dbMissing4' : g.error.message)
        if (bv.error) return setError(bv.error.code === 'PGRST202' || bv.error.code === '42883' ? (flexible ? 'dbMissing11' : 'dbMissing5') : bv.error.message)
        calc = k.data; inputs = i.data ?? []; flows = f.data ?? []; marginData = g.data; budgetData = bv.data
      }
      setError('')
      setData({ centers: c.data ?? [], products: p.data ?? [], months, month, calc, inputs, flows, margin: marginData, budget: budgetData })
    })
    return () => { alive = false }
  }, [company.id, monthId, reload, withInputs, margin, budget, flexible])

  const refresh = useCallback(() => setReload((n) => n + 1), [])
  return { data, error, monthId, setMonthId, refresh }
}
