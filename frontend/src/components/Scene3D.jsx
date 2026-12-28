import { useEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'
import { ArrowRight, ChevronLeft, Expand, MessageCircleQuestion, X } from 'lucide-react'
import { useI18n } from '../i18n'
import { ICON } from '../icons'
import { useAi } from '../aiContext'
import { fill } from '../balance3d'
import { companyPath, navigate } from '../router'
import ErrorBox from './ErrorBox'
import '../scene3d.css'

// v1.2.0 · LO COMÚN DE LOS INFORMES EN 3D (ADR 0113): la ventana a pantalla completa que lee el informe, los pasos y la ficha.
//   load(): pide los datos al abrir (una promesa) · isEmpty(rows): no hay nada que enseñar
//   join: { year, drafts }: el último paso ofrece «Ver los tres juntos» (v1.4.0, ADR 0115)
//   about: { route, date, year }: «Pregúntale a tu empresa» cierra la maqueta y abre el chat con lo que se está mirando (v1.14.0, ADR 0126)
//   children({ rows, clean, setClean, more }): la explicación, cuando hay datos; more = ese botón, para Steps3D
export function Dialog3D({ company, load, title, isEmpty, onClose, join, about, children }) {
  const { t } = useI18n()
  const { allowed, ask } = useAi()
  const box = useRef(null)
  const [rows, setRows] = useState(null)
  const [error, setError] = useState('')
  const [clean, setClean] = useState(false)

  useEffect(() => { const d = box.current; if (!d.open) d.showModal() }, [])
  useEffect(() => {
    let alive = true
    load().then((data) => { if (alive) setRows(data) }, (e) => { if (alive) setError(e.message) })
    return () => { alive = false }
  }, [])   // eslint-disable-line react-hooks/exhaustive-deps -- se pide al abrir: con la ventana abierta no se puede cambiar de empresa ni de fecha

  function leave() { if (document.fullscreenElement) document.exitFullscreen().catch(() => {}); onClose() }
  // Esc: primero devuelve los botones; después, cierra
  const cancel = (e) => { e.preventDefault(); if (clean) setClean(false); else leave() }

  const more = join && (
    <button type="button" className="juntos" onClick={() => { leave(); navigate(companyPath(company.id, `together/${join.year}/3d${join.drafts ? '/sim' : ''}`)) }}>{t('t3d.join')} <ArrowRight {...ICON} /></button>
  )

  return createPortal(
    <dialog ref={box} className={`b3d${clean ? ' limpia' : ''}`} aria-label={title} onCancel={cancel} onClose={leave}>
      <button type="button" className="b3d-cerrar" onClick={leave}><X {...ICON} /> <span>{t('b3d.close')}</span></button>
      {allowed && about && rows && !isEmpty(rows) && (
        <button type="button" className="b3d-preguntar" title={t('ask.tab')} onClick={() => { leave(); ask('ask', about) }}><MessageCircleQuestion {...ICON} /> <span>{t('ask.title')}</span></button>
      )}
      {error ? <div className="b3d-aviso"><ErrorBox error={error} company={company} /></div>
        : !rows ? <p className="b3d-aviso">{t('b3d.loading')}</p>
          : isEmpty(rows) ? <div className="b3d-aviso"><h2>{t('b3d.empty')}</h2><p>{t('b3d.emptyText')}</p></div>
            : children({ rows, clean, setClean, more })}
    </dialog>, document.body)
}

// El lienzo, el rótulo y los botones de los pasos. children: lo propio de cada informe (cifras, ficha, panel)
export function Steps3D({ canvas, labels, kickers, n, go, where, place, alt, title, text, noWebgl, clean, setClean, onTidy, panel, more, children }) {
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
        {last && more}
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
