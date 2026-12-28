import { useEffect, useMemo, useRef, useState } from 'react'
import { RotateCcw } from 'lucide-react'
import { useI18n } from '../i18n'
import { ICON } from '../icons'
import { CASH, MASSES, RESULT, amountsOf, applyOp, buildModel, canApply, fill, labelGroups, leafKey, operations, story } from '../balance3d'
import { createBalanceScene } from '../scene3d/balanceScene'
import { aboutOf } from '../askCompany'
import { loadStatement, officialName, placeOf, useAmounts } from '../report3d'
import { Card3D, Dialog3D, Steps3D } from './Scene3D'

// v1.1.0 · EL BALANCE EN 3D (ADR 0112): el mismo Balance PYMES de la pantalla, a la misma fecha, explicado en siete pasos
// con las cifras de la empresa. Solo lee: erp.financial_statement, la función de siempre. El «¿Y si…?» trabaja con una
// copia en memoria y no guarda nada.
export default function Balance3D({ onClose, ...asked }) {
  const { t, language } = useI18n()
  return (
    <Dialog3D company={asked.company} about={aboutOf('balance', asked)} join={asked} load={loadStatement('balance', asked)} title={t('b3d.title')} onClose={onClose}
              isEmpty={(rows) => Object.keys(amountsOf(rows)).length === 0}>
      {(p) => <Stage key={language} {...p} place={placeOf(t, 'b3d.at', asked)} />}
    </Dialog3D>
  )
}

function Stage({ rows, place, clean, setClean, more }) {
  const { t, language } = useI18n()
  const canvas = useRef(null), labels = useRef(null), scene = useRef(null)
  const [noWebgl, setNoWebgl] = useState(false)
  const [n, setN] = useState(0)
  const [sim, setSim] = useState(null)          // { amounts, op } mientras se juega en el «¿Y si…?»
  const [picked, setPicked] = useState(null)    // partidas que explica la ficha
  const { narrow, eur, signed, short } = useAmounts()

  const amounts = useMemo(() => amountsOf(rows), [rows])
  const base = useMemo(() => buildModel(amounts), [amounts])
  const steps = useMemo(() => story(base), [base])
  const ops = useMemo(() => operations(base), [base])
  const model = useMemo(() => (sim ? buildModel(sim.amounts) : base), [sim, base])
  const step = steps[n]

  const leaf = (code, short) => t(`b3d.leaf.${leafKey(code)}.${short ? 'm' : 'n'}`)
  const vars = {
    ...Object.fromEntries(Object.entries(step.money ?? {}).map(([k, v]) => [k, eur(v)])),
    ...Object.fromEntries(Object.entries(step.numbers ?? {}).map(([k, v]) => [k, v])),
    ...Object.fromEntries(Object.entries(step.names ?? {}).map(([k, v]) => [k, v ? leaf(v) : ''])),
  }
  const title = sim?.op ? t(`b3d.op.${sim.op.id}.n`) : fill(t(`b3d.head.${step.title}`), vars)
  const text = sim?.op ? fill(t(`b3d.op.${sim.op.id}.d`), { x: eur(sim.op.x), h: eur(sim.op.half ?? 0) }) : fill(t(`b3d.text.${step.text}`), vars)

  const tags = useMemo(() => {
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
  }, [model, step, narrow, language, t])   // eslint-disable-line react-hooks/exhaustive-deps -- «short» solo depende del idioma y del ancho

  useEffect(() => {
    try {
      scene.current = createBalanceScene({ canvas: canvas.current, labels: labels.current, signs: { firm: t('b3d.firm'), bank: t('b3d.bank') },
        onPick: (tag) => setPicked(tag.items) })
    } catch {
      setNoWebgl(true)   // eslint-disable-line react-hooks/set-state-in-effect -- solo al arrancar: el navegador no tiene WebGL
    }
    return () => { scene.current?.dispose(); scene.current = null }
  }, [])   // eslint-disable-line react-hooks/exhaustive-deps -- la maqueta se monta una vez; al cambiar de idioma se monta otra (key)

  useEffect(() => { scene.current?.show({ model, view: step.id, flow: sim?.op?.flow ?? [], tags }) }, [model, step, sim, tags])

  function go(i) { setN((i + steps.length) % steps.length); setSim(null); setPicked(null) }
  const play = (op) => { setPicked(null); setSim({ amounts: applyOp(sim?.amounts ?? amounts, op), op }) }

  return (
    <Steps3D canvas={canvas} labels={labels} kickers={steps.map((s) => t(`b3d.kicker.${s.id}`))} n={n} go={go} where={t('b3d.where')} place={place}
             alt={t('b3d.canvas')} title={title} text={text} noWebgl={noWebgl} clean={clean} setClean={setClean} more={more} onTidy={() => setPicked(null)} panel={step.id === 'sim'}>
      <dl className="b3d-cifras">
        <div><dt>{t('b3d.assets')}</dt><dd>{signed(model.assets)}</dd></div>
        <div><dt>{t('b3d.funding')}</dt><dd>{signed(model.funding)}</dd></div>
        <div className={model.gap ? 'mal' : 'bien'}>{t(model.gap ? 'b3d.gap' : 'b3d.balanced')}</div>
      </dl>
      {picked && <Piece items={picked} model={model} rows={rows} eur={signed} onClose={() => setPicked(null)} />}
      {step.id === 'sim' && !picked && (
        <section className="b3d-panel" aria-label={t('b3d.head.sim')}>
          {ops.map((op) => (
            <button key={op.id} type="button" disabled={!canApply(sim?.amounts ?? amounts, op)} onClick={() => play(op)}>{t(`b3d.op.${op.id}.n`)}</button>
          ))}
          <button type="button" className="volver" disabled={!sim} onClick={() => setSim(null)}><RotateCcw {...ICON} /> {t('b3d.reset')}</button>
        </section>
      )}
    </Steps3D>
  )
}

// La ficha de un bloque: su nombre llano, qué es, cuánto pesa y cómo se llama en el informe
function Piece({ items, model, rows, eur, onClose }) {
  const { t, language } = useI18n()
  const official = (code) => officialName(rows, code, language)
  const one = items.length === 1 ? items[0] : null
  const total = one ? one.amount : items.reduce((a, b) => a + b.amount, 0)
  const now = (code) => model.amount(code)
  const negative = !one && total < 0   // una masa en negativo, con sus partidas
  return (
    <Card3D onClose={onClose} title={one ? t(`b3d.leaf.${leafKey(one.code)}.n`) : negative ? t(`b3d.masses.${items[0].mass}`) : fill(t('b3d.small'), { n: items.length })}>
      <p className="importe">{eur(one ? now(one.code) : total)}
        {total > 0 && model.assets > 0 && <small>{fill(t('b3d.weight'), { p: Math.max(1, Math.round((total / model.assets) * 100)) })}</small>}</p>
      {one ? <>
        <p>{t(`b3d.leaf.${leafKey(one.code)}.d`)} {one.amount < 0 && t('b3d.less')}</p>
        {official(one.code) && <p className="oficial">{t('b3d.inReport')}: <strong>{official(one.code)}</strong></p>}
      </> : <>
        <p>{t(negative ? 'b3d.negativeText' : 'b3d.smallText')}</p>
        <ul>{items.map((b) => <li key={b.code}><span>{t(`b3d.leaf.${leafKey(b.code)}.n`)}</span><b>{eur(now(b.code))}</b></li>)}</ul>
      </>}
    </Card3D>
  )
}
