import { useEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'
import { ChevronLeft, Expand, X } from 'lucide-react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { ICON } from '../icons'
import { shortDate } from '../format'
import { fill } from '../balance3d'
import ErrorBox from './ErrorBox'
import '../scene3d.css'

// v1.2.0 · LO COMÚN DE LOS INFORMES EN 3D (ADR 0113): la ventana a pantalla completa que lee el informe, los pasos y la ficha.
// Solo lee: erp.financial_statement en el modelo PYMES, a la fecha y con la simulación de la pantalla.
//   children({ rows, place, clean, setClean }): la explicación, cuando hay datos · isEmpty(rows): no hay nada que enseñar
export function Dialog3D({ company, year, toDate, drafts, statement, title, dated = 'b3d.at', isEmpty, onClose, children }) {
  const { t } = useI18n()
  const box = useRef(null)
  const [rows, setRows] = useState(null)
  const [error, setError] = useState('')
  const [clean, setClean] = useState(false)

  useEffect(() => { const d = box.current; if (!d.open) d.showModal() }, [])
  useEffect(() => {
    let alive = true
    supabase.rpc('financial_statement', {
      p_company: company.id, p_year: Number(year), p_statement: statement, p_to_date: toDate || null, p_drafts: drafts, p_model: 'pymes',
    }).then(({ data, error }) => { if (alive) { if (error) setError(error.message); else setRows(data ?? []) } })
    return () => { alive = false }
  }, [company.id, year, toDate, drafts, statement])

  const place = `${company.name} · ${fill(t(dated), { y: year, d: shortDate(toDate || `${year}-12-31`) })}${drafts ? ` · ${t('b3d.simulated')}` : ''}`

  function leave() { if (document.fullscreenElement) document.exitFullscreen().catch(() => {}); onClose() }
  // Esc: primero devuelve los botones; después, cierra
  const cancel = (e) => { e.preventDefault(); if (clean) setClean(false); else leave() }

  return createPortal(
    <dialog ref={box} className={`b3d${clean ? ' limpia' : ''}`} aria-label={title} onCancel={cancel} onClose={leave}>
      <button type="button" className="b3d-cerrar" onClick={leave}><X {...ICON} /> <span>{t('b3d.close')}</span></button>
      {error ? <div className="b3d-aviso"><ErrorBox error={error} company={company} /></div>
        : !rows ? <p className="b3d-aviso">{t('b3d.loading')}</p>
          : isEmpty(rows) ? <div className="b3d-aviso"><h2>{t('b3d.empty')}</h2><p>{t('b3d.emptyText')}</p></div>
            : children({ rows, place, clean, setClean })}
    </dialog>, document.body)
}

// El lienzo, el rótulo y los botones de los pasos. children: lo propio de cada informe (cifras, ficha, panel)
export function Steps3D({ canvas, labels, kickers, n, go, where, place, alt, title, text, noWebgl, clean, setClean, onTidy, panel, children }) {
  const { t } = useI18n()
  const press = useRef(null), last = n === kickers.length - 1
  function keys(e) {
    if (e.target.matches?.('input')) return   // las flechas mueven el control, no el paso
    if (e.key === 'ArrowRight' || e.key === 'PageDown') { e.preventDefault(); go(n + 1) }
    if (e.key === 'ArrowLeft' || e.key === 'PageUp') { e.preventDefault(); if (n) go(n - 1) }
  }
  function tidy() {
    setClean(true); onTidy()
    canvas.current.closest('dialog').requestFullscreen?.().catch(() => {})
  }
  return (
    <div className={`b3d-escena${panel ? ' con-panel' : ''}`} onKeyDown={keys}>
      <canvas ref={canvas} tabIndex={0} role="img" aria-label={alt}
              onPointerDown={(e) => { press.current = [e.clientX, e.clientY] }}
              onPointerUp={(e) => { if (clean && press.current && Math.hypot(e.clientX - press.current[0], e.clientY - press.current[1]) < 6 && !panel) go(n + 1) }} />
      <div className="b3d-velo" />
      <p className="b3d-donde"><strong>{where}</strong>{place}</p>
      <div ref={labels} className="b3d-etiquetas" />
      <div className="b3d-rotulo" aria-live="polite">
        <b>{kickers[n]}</b>
        <h2>{title}</h2>
        <p>{text}</p>
        {noWebgl && <p className="b3d-sin">{t('b3d.noWebgl')}</p>}
      </div>
      {children}
      <nav className="b3d-mandos" aria-label={t('b3d.steps')}>
        <button type="button" disabled={!n} aria-label={t('b3d.prev')} onClick={() => go(n - 1)}><ChevronLeft {...ICON} /></button>
        <button type="button" className="sig" onClick={() => go(n + 1)}>{t(last ? 'b3d.restart' : 'b3d.next')}</button>
        <div className="b3d-pasos">
          {kickers.map((k, i) => (
            <button key={k} type="button" className={i < n ? 'hecho' : ''} aria-current={i === n ? 'step' : undefined}
                    aria-label={fill(t('b3d.step'), { n: i + 1, t: k })} title={k} onClick={() => go(i)} />
          ))}
        </div>
        <button type="button" className="limpiar" title={t('b3d.cleanHint')} onClick={tidy}><Expand {...ICON} /> <span>{t('b3d.clean')}</span></button>
      </nav>
    </div>
  )
}

export function Card3D({ title, onClose, children }) {
  const { t } = useI18n()
  return (
    <aside className="b3d-ficha" aria-live="polite">
      <button type="button" className="cerrar" aria-label={t('b3d.close')} onClick={onClose}><X {...ICON} /></button>
      <h3>{title}</h3>
      {children}
    </aside>
  )
}
