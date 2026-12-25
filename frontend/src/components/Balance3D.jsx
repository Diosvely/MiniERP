import { useEffect, useMemo, useRef, useState } from 'react'
import { createPortal } from 'react-dom'
import { ChevronLeft, Expand, RotateCcw, X } from 'lucide-react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { ICON } from '../icons'
import { money, shortDate } from '../format'
import { CASH, MASSES, RESULT, amountsOf, applyOp, buildModel, canApply, fill, labelGroups, leafKey, operations, story } from '../balance3d'
import { createBalanceScene } from '../scene3d/balanceScene'
import ErrorBox from './ErrorBox'
import '../balance3d.css'

// v1.1.0 · EL BALANCE EN 3D (ADR 0112): el mismo Balance PYMES de la pantalla, a la misma fecha, explicado en siete pasos
// con las cifras de la empresa. Solo lee: erp.financial_statement, la función de siempre. El «¿Y si…?» trabaja con una
// copia en memoria y no guarda nada.
export default function Balance3D({ company, year, toDate, drafts, onClose }) {
  const { t, language } = useI18n()
  const box = useRef(null)
  const [rows, setRows] = useState(null)
  const [error, setError] = useState('')
  const [clean, setClean] = useState(false)

  useEffect(() => { const d = box.current; if (!d.open) d.showModal() }, [])
  useEffect(() => {
    let alive = true
    supabase.rpc('financial_statement', {
      p_company: company.id, p_year: Number(year), p_statement: 'balance', p_to_date: toDate || null, p_drafts: drafts, p_model: 'pymes',
    }).then(({ data, error }) => { if (alive) { if (error) setError(error.message); else setRows(data ?? []) } })
    return () => { alive = false }
  }, [company.id, year, toDate, drafts])

  const amounts = useMemo(() => (rows ? amountsOf(rows) : null), [rows])
  const empty = amounts && Object.keys(amounts).length === 0
  const place = `${company.name} · ${fill(t('b3d.at'), { d: shortDate(toDate || `${year}-12-31`) })}${drafts ? ` · ${t('b3d.simulated')}` : ''}`

  function leave() { if (document.fullscreenElement) document.exitFullscreen().catch(() => {}); onClose() }
  // Esc: primero devuelve los botones; después, cierra
  const cancel = (e) => { e.preventDefault(); if (clean) setClean(false); else leave() }

  return createPortal(
    <dialog ref={box} className={`b3d${clean ? ' limpia' : ''}`} aria-label={t('b3d.title')} onCancel={cancel} onClose={leave}>
      <button type="button" className="b3d-cerrar" onClick={leave}><X {...ICON} /> <span>{t('b3d.close')}</span></button>
      {error ? <div className="b3d-aviso"><ErrorBox error={error} company={company} /></div>
        : !amounts ? <p className="b3d-aviso">{t('b3d.loading')}</p>
          : empty ? <div className="b3d-aviso"><h2>{t('b3d.empty')}</h2><p>{t('b3d.emptyText')}</p></div>
            : <Stage key={language} amounts={amounts} rows={rows} place={place} clean={clean} setClean={setClean} />}
    </dialog>, document.body)
}

function Stage({ amounts, rows, place, clean, setClean }) {
  const { t, language } = useI18n()
  const canvas = useRef(null), labels = useRef(null), scene = useRef(null)
  const [noWebgl, setNoWebgl] = useState(false)
  const [n, setN] = useState(0)
  const [sim, setSim] = useState(null)          // { amounts, op } mientras se juega en el «¿Y si…?»
  const [picked, setPicked] = useState(null)    // partidas que explica la ficha
  const [narrow, setNarrow] = useState(() => innerWidth / innerHeight < 0.9)

  const base = useMemo(() => buildModel(amounts), [amounts])
  const steps = useMemo(() => story(base), [base])
  const ops = useMemo(() => operations(base), [base])
  const model = useMemo(() => (sim ? buildModel(sim.amounts) : base), [sim, base])
  const step = steps[n], last = n === steps.length - 1

  const eur = (v) => `${money(v, language)}\u00a0€`
  const signed = (v) => (v < 0 ? `−${eur(-v)}` : eur(v))
  const leaf = (code, short) => t(`b3d.leaf.${leafKey(code)}.${short ? 'm' : 'n'}`)
  const vars = {
    ...Object.fromEntries(Object.entries(step.money ?? {}).map(([k, v]) => [k, eur(v)])),
    ...Object.fromEntries(Object.entries(step.numbers ?? {}).map(([k, v]) => [k, v])),
    ...Object.fromEntries(Object.entries(step.names ?? {}).map(([k, v]) => [k, v ? leaf(v) : ''])),
  }
  const title = sim?.op ? t(`b3d.op.${sim.op.id}.n`) : fill(t(`b3d.head.${step.title}`), vars)
  const text = sim?.op ? fill(t(`b3d.op.${sim.op.id}.d`), { x: eur(sim.op.x), h: eur(sim.op.half ?? 0) }) : fill(t(`b3d.text.${step.text}`), vars)

  const tags = useMemo(() => {
    const short = (v) => `${v < 0 ? '−' : ''}${narrow
      ? Math.round(Math.abs(v)).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { useGrouping: 'always' }) : money(Math.abs(v), language)}\u00a0€`
    const name = (code) => t(`b3d.leaf.${leafKey(code)}.${narrow ? 'm' : 'n'}`)
    const holeTags = model.holes.map((h) => ({ id: `hole${h.side}${h.mass}`, hole: true, side: h.side, alert: true, pick: true, items: model.blocks.filter((b) => b.mass === h.mass && (h.side < 0 && h.mass === 'PN' ? b.amount !== 0 : b.amount < 0)), amount: short(h.side < 0 && h.mass === 'PN' ? h.amount : -h.amount),
      name: t(h.side < 0 && h.mass === 'PN' ? 'b3d.holeDebt' : model.amount(RESULT) < 0 ? 'b3d.holeLoss' : 'b3d.holeMinus') }))
      .filter((h, i) => model.holes[i].amount >= model.top * 0.02)
    const view = step.id
    if (view === 'sides') return [{ id: 'has', side: -1, name: t('b3d.has') }, { id: 'from', side: 1, name: t('b3d.from') }, ...holeTags]
    if (view === 'assets' || view === 'origin') {
      return [...MASSES.filter((m) => (view === 'assets') === (m.side < 0) && model.masses[m.key].total > 0)
        .map((m) => ({ id: m.key, mass: m.key, side: m.side, name: t(`b3d.mass.${m.key}`), amount: short(model.masses[m.key].total) })),
      ...(view === 'origin' ? holeTags : [])]
    }
    if (view === 'wc') {
      const d = step.wc
      return [...['AC', 'PC'].filter((k) => model.masses[k].total > 0)
        .map((k) => ({ id: k, mass: k, side: k === 'AC' ? -1 : 1, name: t(`b3d.mass.${k}`), amount: short(model.masses[k].total) })),
      ...(d ? [{ id: 'wc', wc: true, side: 0, alert: d < 0, name: t(d < 0 ? 'b3d.wcBad' : 'b3d.wcGood'), amount: short(Math.abs(d)) }] : [])]
    }
    // El hueco de una pérdida ya la nombra: su partida no se repite
    const groups = labelGroups(model).filter((g) => g.amount > 0 || g.negative || !model.holes.some((h) => h.mass === g.items[0].mass))
    const all = groups.map((g) => ({
      id: g.id, codes: g.items.map((b) => b.code), items: g.items, side: g.items[0].side, pick: true, alert: g.amount < 0, amount: short(g.amount),
      name: g.negative ? t(`b3d.masses.${g.items[0].mass}`) : g.items.length > 1 ? fill(t('b3d.small'), { n: g.items.length }) : name(g.items[0].code),
    }))
    if (view === 'result') {
      const own = (code) => ({ id: code, codes: [code], items: [model.blocks.find((b) => b.code === code)], side: code === CASH ? -1 : 1, pick: true, amount: short(model.amount(code)), name: name(code) })
      return [...[CASH, RESULT].filter((c) => model.amount(c) > 0).map(own), ...holeTags]
    }
    return [...all, ...holeTags]
  }, [model, step, narrow, language, t])

  useEffect(() => {
    try {
      scene.current = createBalanceScene({ canvas: canvas.current, labels: labels.current, signs: { firm: t('b3d.firm'), bank: t('b3d.bank') },
        onPick: (tag) => setPicked(tag.items) })
    } catch {
      setNoWebgl(true)   // eslint-disable-line react-hooks/set-state-in-effect -- solo al arrancar: el navegador no tiene WebGL
    }
    const resize = () => setNarrow(innerWidth / innerHeight < 0.9)
    addEventListener('resize', resize)
    return () => { removeEventListener('resize', resize); scene.current?.dispose(); scene.current = null }
  }, [])   // eslint-disable-line react-hooks/exhaustive-deps -- la maqueta se monta una vez; al cambiar de idioma se monta otra (key)

  useEffect(() => { scene.current?.show({ model, view: step.id, flow: sim?.op?.flow ?? [], tags }) }, [model, step, sim, tags])

  function go(i) { setN((i + steps.length) % steps.length); setSim(null); setPicked(null) }
  const play = (op) => { setPicked(null); setSim({ amounts: applyOp(sim?.amounts ?? amounts, op), op }) }
  function keys(e) {
    if (e.key === 'ArrowRight' || e.key === 'PageDown') { e.preventDefault(); go(n + 1) }
    if (e.key === 'ArrowLeft' || e.key === 'PageUp') { e.preventDefault(); if (n) go(n - 1) }
  }
  const press = useRef(null)
  function tidy() {
    setClean(true); setPicked(null)
    canvas.current.closest('dialog').requestFullscreen?.().catch(() => {})
  }

  return (
    <div className={`b3d-escena${step.id === 'sim' ? ' con-panel' : ''}`} onKeyDown={keys}>
      <canvas ref={canvas} tabIndex={0} role="img" aria-label={t('b3d.canvas')}
              onPointerDown={(e) => { press.current = [e.clientX, e.clientY] }}
              onPointerUp={(e) => { if (clean && press.current && Math.hypot(e.clientX - press.current[0], e.clientY - press.current[1]) < 6 && step.id !== 'sim') go(n + 1) }} />
      <div className="b3d-velo" />
      <p className="b3d-donde"><strong>{t('b3d.where')}</strong>{place}</p>
      <dl className="b3d-cifras">
        <div><dt>{t('b3d.assets')}</dt><dd>{signed(model.assets)}</dd></div>
        <div><dt>{t('b3d.funding')}</dt><dd>{signed(model.funding)}</dd></div>
        <div className={model.gap ? 'mal' : 'bien'}>{t(model.gap ? 'b3d.gap' : 'b3d.balanced')}</div>
      </dl>
      <div ref={labels} className="b3d-etiquetas" />
      <div className="b3d-rotulo" aria-live="polite">
        <b>{t(`b3d.kicker.${step.id}`)}</b>
        <h2>{title}</h2>
        <p>{text}</p>
        {noWebgl && <p className="b3d-sin">{t('b3d.noWebgl')}</p>}
      </div>
      {picked && <Piece items={picked} model={model} rows={rows} eur={signed} onClose={() => setPicked(null)} />}
      {step.id === 'sim' && !picked && (
        <section className="b3d-panel" aria-label={t('b3d.head.sim')}>
          {ops.map((op) => (
            <button key={op.id} type="button" disabled={!canApply(sim?.amounts ?? amounts, op)} onClick={() => play(op)}>{t(`b3d.op.${op.id}.n`)}</button>
          ))}
          <button type="button" className="volver" disabled={!sim} onClick={() => setSim(null)}><RotateCcw {...ICON} /> {t('b3d.reset')}</button>
        </section>
      )}
      <nav className="b3d-mandos" aria-label={t('b3d.title')}>
        <button type="button" disabled={!n} aria-label={t('b3d.prev')} onClick={() => go(n - 1)}><ChevronLeft {...ICON} /></button>
        <button type="button" className="sig" onClick={() => go(n + 1)}>{t(last ? 'b3d.restart' : 'b3d.next')}</button>
        <div className="b3d-pasos">
          {steps.map((s, i) => (
            <button key={s.id} type="button" className={i < n ? 'hecho' : ''} aria-current={i === n ? 'step' : undefined}
                    aria-label={fill(t('b3d.step'), { n: i + 1, t: t(`b3d.kicker.${s.id}`) })} title={t(`b3d.kicker.${s.id}`)} onClick={() => go(i)} />
          ))}
        </div>
        <button type="button" className="limpiar" title={t('b3d.cleanHint')} onClick={tidy}><Expand {...ICON} /> <span>{t('b3d.clean')}</span></button>
      </nav>
    </div>
  )
}

// La ficha de un bloque: su nombre llano, qué es, cuánto pesa y cómo se llama en el informe
function Piece({ items, model, rows, eur, onClose }) {
  const { t, language } = useI18n()
  const official = (code) => { const r = rows.find((x) => x.code === code); return r ? (language === 'en' ? r.label_en : r.label) : null }
  const one = items.length === 1 ? items[0] : null
  const total = one ? one.amount : items.reduce((a, b) => a + b.amount, 0)
  const now = (code) => model.amount(code)
  const negative = !one && total < 0   // una masa en negativo, con sus partidas
  return (
    <aside className="b3d-ficha" aria-live="polite">
      <button type="button" className="cerrar" aria-label={t('b3d.close')} onClick={onClose}><X {...ICON} /></button>
      <h3>{one ? t(`b3d.leaf.${leafKey(one.code)}.n`) : negative ? t(`b3d.masses.${items[0].mass}`) : fill(t('b3d.small'), { n: items.length })}</h3>
      <p className="importe">{eur(one ? now(one.code) : total)}
        {total > 0 && model.assets > 0 && <small>{fill(t('b3d.weight'), { p: Math.max(1, Math.round((total / model.assets) * 100)) })}</small>}</p>
      {one ? <>
        <p>{t(`b3d.leaf.${leafKey(one.code)}.d`)} {one.amount < 0 && t('b3d.less')}</p>
        {official(one.code) && <p className="oficial">{t('b3d.inReport')}: <strong>{official(one.code)}</strong></p>}
      </> : <>
        <p>{t(negative ? 'b3d.negativeText' : 'b3d.smallText')}</p>
        <ul>{items.map((b) => <li key={b.code}><span>{t(`b3d.leaf.${leafKey(b.code)}.n`)}</span><b>{eur(now(b.code))}</b></li>)}</ul>
      </>}
    </aside>
  )
}
