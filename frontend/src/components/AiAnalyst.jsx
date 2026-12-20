import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import AiFeedback from './AiFeedback'
import ErrorBox from './ErrorBox'

// Analista IA (Cloudflare Workers AI, modelo open source): interpreta los estados, el EFE y los ratios ya calculados.
// Lo ven quien administra la empresa y el titular de los datos (erp.ai_status, con cuota diaria; v0.58.0). La IA no cambia nada.
// v0.41.2: vive en el panel de IA (inPanel); la pantalla (EFE, Ratios) le pasa el ejercicio
export default function AiAnalyst({ company, year, inPanel = false }) {
  const { t, language } = useI18n()
  const [allowed, setAllowed] = useState(false)
  const [result, setResult] = useState(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  const [status, setStatus] = useState(null)   // { allowed, used, limit } · limit null = sin límite (el owner)
  // ¿Puede usar la IA en ESTA empresa? El owner, o el titular de los datos (Miembro) con su cuota diaria
  const loadStatus = () => supabase.rpc('ai_status', { p_company: company.id })
    .then(({ data }) => { setStatus(data); setAllowed(data?.allowed === true) })
  useEffect(() => { loadStatus() }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps -- loadStatus solo depende de la empresa
  const remaining = status?.limit == null ? null : Math.max(0, status.limit - status.used)

  // Otro año u otra empresa: el análisis anterior ya no vale (v0.88.0: se borra al pintar, estado derivado sin efecto)
  const asked = `${company.id}/${year}`
  const [askedBefore, setAskedBefore] = useState(asked)
  if (asked !== askedBefore) { setAskedBefore(asked); setResult(null); setError('') }

  async function analyse() {
    setBusy(true); setError(''); setResult(null)
    try {
      const { data: { session } } = await supabase.auth.getSession()
      const res = await fetch('/api/ai', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${session?.access_token ?? ''}` },
        body: JSON.stringify({ company_id: company.id, year: Number(year), language }),
      })
      // En "npm run dev" no hay Pages Functions: la ruta no existe
      if (res.status === 404 || !(res.headers.get('content-type') ?? '').includes('json')) {
        throw new Error(t('aiNotAvailableLocally'))
      }
      const body = await res.json()
      if (!res.ok) throw new Error(t(`aiError.${body.error}`) + (body.detail ? ` (${body.detail})` : ''))
      setResult(body)
    } catch (e) {
      setError(e.message)
    } finally {
      setBusy(false)
      loadStatus()
    }
  }

  if (!allowed) return null
  const a = result?.analysis

  return (
    <section className={inPanel ? 'chat-ia analista-ia en-panel' : 'tarjeta analista-ia'}>
      {inPanel ? <h3>{t('aiPanelYear').replace('{y}', year)}</h3> : <h2>🤖 {t('aiTitle')} · {year}</h2>}
      <p className="ayuda">{t('aiIntro')}</p>
      <button type="button" disabled={busy || remaining === 0} onClick={analyse}>
        {busy ? `${t('aiThinking')}…` : result ? t('aiAgain') : t('aiAnalyse')}
      </button>
      {busy && <p className="ayuda">{t('aiWait')}</p>}
      {remaining !== null && <p className="ayuda">{t('aiRemaining').replace('{n}', remaining).replace('{l}', status.limit)}</p>}
      <ErrorBox error={error} company={company} />

      {a && (
        <div className="analisis">
          <p className="resumen-ia">{a.summary}</p>
          {[
            ['strengths', '✓', 'aiStrengths'],
            ['alerts', '⚠', 'aiAlerts'],
            ['auditor_questions', '?', 'aiQuestions'],
          ].map(([key, icon, label]) => a[key].length > 0 && (
            <div key={key} className={`bloque-ia ${key}`}>
              <h3>{t(label)}</h3>
              <ul>{a[key].map((x, i) => <li key={i}><span className="icono">{icon}</span> {x}</li>)}</ul>
            </div>
          ))}
          {a.learning && (
            <div className="bloque-ia learning">
              <h3>💡 {t('aiLearning')}</h3>
              <p>{a.learning}</p>
            </div>
          )}
        </div>
      )}
      {result && !a && result.raw && <pre className="ia-texto">{result.raw}</pre>}
      {result && <p className="ayuda">{t('aiDisclaimer').replace('{m}', result.model.replace(/^@cf\//, ''))}</p>}
      {result && (
        <AiFeedback key={`${company.id}-${year}-${result.model}-${a?.summary?.length ?? 0}`} company={company} kind="analyst"
                    prompt={String(year)} answer={a ?? { raw: result.raw }} model={result.model} />
      )}
    </section>
  )
}
