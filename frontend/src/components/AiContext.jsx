import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { AiCtx } from '../aiContext'

// v0.41.2 · Proveedor del panel de IA de una empresa (lo que comparte: src/aiContext.js)
export function AiProvider({ company, children }) {
  const [allowed, setAllowed] = useState(false)
  const [topic, changeTopic] = useState(null)
  const [about, setAbout] = useState(null)   // v1.14.0 · la maqueta desde la que se pregunta: vale hasta que se cambia de pantalla
  const [open, setOpen] = useState(false)
  const [asked, setAsked] = useState(null)
  useEffect(() => {
    let alive = true
    supabase.rpc('ai_status', { p_company: company.id }).then(({ data }) => { if (alive) setAllowed(data?.allowed === true) })
    return () => { alive = false }
  }, [company.id])
  const setTopic = useCallback((x) => { changeTopic(x); setAbout(null) }, [])
  const ask = (tab, from = null) => { setAsked(tab); setAbout(from); setOpen(true) }
  return <AiCtx.Provider value={{ allowed, topic, setTopic, open, setOpen, asked, ask, setAsked, about }}>{children}</AiCtx.Provider>
}
