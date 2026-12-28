import { useEffect, useMemo, useRef, useState } from 'react'
import { RotateCcw } from 'lucide-react'
import { useI18n } from '../i18n'
import { ICON } from '../icons'
import { fill } from '../balance3d'
import { END, amountsOf, buildModel, knobs, per100, simulate, stopOf, story, subtotal } from '../pyg3d'
import { createIncomeScene } from '../scene3d/incomeScene'
import { aboutOf } from '../askCompany'
import { loadStatement, officialName, placeOf, useAmounts } from '../report3d'
import { Card3D, Dialog3D, Steps3D } from './Scene3D'

// v1.2.0 · LA CUENTA DE RESULTADOS EN 3D (ADR 0113): la misma PyG PYMES de la pantalla, al mismo periodo, como una escalera que
// va de las ventas al resultado. Solo lee; el «¿Y si…?» trabaja con una copia en memoria y no guarda nada.
export default function Income3D({ onClose, ...asked }) {
  const { t, language } = useI18n()
  return (
    <Dialog3D company={asked.company} about={aboutOf('pyg', asked)} join={asked} load={loadStatement('pyg', asked)} title={t('p3d.title')} onClose={onClose}
              isEmpty={(rows) => Object.keys(amountsOf(rows)).length === 0}>
      {(p) => <Stage key={language} {...p} place={placeOf(t, 'p3d.at', asked)} months={asked.toDate ? Number(asked.toDate.slice(5, 7)) : 12} />}
    </Dialog3D>
  )
}

const FOLLOW = ['sales', 'goods', 'running', 'wear', 'bank']   // los pasos en los que la cámara va con la torre
const sign = (v) => (v > 0 ? 'gain' : v < 0 ? 'loss' : 'zero')

function Stage({ rows, months, place, clean, setClean, more }) {
  const { t, language } = useI18n()
  const canvas = useRef(null), labels = useRef(null), scene = useRef(null)
  const [noWebgl, setNoWebgl] = useState(false)
  const [n, setN] = useState(0)
  const [sim, setSim] = useState({})            // los mandos del «¿Y si…?»
  const [picked, setPicked] = useState(null)    // la parada que explica la ficha
  const { narrow, eur, whole, signed, short } = useAmounts()

  const amounts = useMemo(() => amountsOf(rows), [rows])
  const base = useMemo(() => buildModel(amounts), [amounts])
  const steps = useMemo(() => story(base), [base])
  const controls = useMemo(() => knobs(base), [base])
  const step = steps[n], playing = step.id === 'sim', moved = playing && Object.values(sim).some(Boolean)
  const model = useMemo(() => {
    if (!moved) return base
    const next = simulate(amounts, sim), keep = base.stops.map((s) => s.key)
    return buildModel(next, next.P7 && !keep.includes('P7') ? [...keep, 'P7'] : keep)
  }, [moved, base, amounts, sim])

  const one = (v) => Math.abs(v).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 1, maximumFractionDigits: 1 })
  const vars = {
    ...Object.fromEntries(Object.entries(step.money ?? {}).map(([k, v]) => [k, eur(v)])),
    ...Object.fromEntries(Object.entries(step.numbers ?? {}).map(([k, v]) => [k, one(v)])),
    s: step.stop ? t(`p3d.stop.${step.stop}.n`) : '',
  }
  let title = fill(t(`p3d.head.${step.title}`), vars), text = step.text.map((k) => fill(t(`p3d.text.${k}`), vars)).join(' ')
  if (moved) {
    const a = base.result, b = model.result, d = Math.round((b - a) * 100) / 100
    title = t(`p3d.simHead.${!d ? 'same' : !b ? 'zero' : b < 0 ? (a >= 0 ? 'loss' : d > 0 ? 'lossLess' : 'lossMore') : a < 0 ? 'turn' : d > 0 ? 'more' : 'less'}`)
    text = `${fill(t(`p3d.text.${!d ? 'simSame' : !b ? 'simZero' : b < 0 ? 'simLoss' : d > 0 ? 'simGain' : 'simLess'}`), { x: d ? eur(Math.abs(b)) : signed(b), d: eur(Math.abs(d)) })} ${t('p3d.simNote')}`
  }
  [title, text] = [title, text].map((s) => s.replaceAll(' €', '\u00a0€'))
  const level = step.to === END ? model.result : stopOf(model, step.to).to
  const finished = step.to === END || step.to === model.stops.at(-1).key && step.id === 'bank'

  const tags = useMemo(() => {
    const cent = step.id === 'hundred', at = (v) => (cent ? `${v < 0 ? '−' : ''}${one(per100(model, v))}\u00a0€` : short(v))
    const big = model.stops.slice(1).sort((a, b) => Math.abs(b.amount) - Math.abs(a.amount))[0]?.key
    const follow = FOLLOW.includes(step.id)
    const list = model.stops
      .filter((s) => !step.focus || step.focus.includes(s.key))
      .filter((s) => follow || step.focus || !narrow || ['P1', big].includes(s.key))   // en el móvil, de lejos, solo lo que más pesa
      .map((s) => ({ id: s.key, pick: true, plus: s.amount > 0, name: t(`p3d.stop.${s.key}.${narrow ? 'm' : 'n'}`), amount: `${s.key !== 'P1' && s.amount > 0 ? '+' : ''}${at(s.amount)}` }))
    if (!follow && !step.focus) {
      list.push({ id: END, pick: true, alert: model.result < 0, name: t(`p3d.stop.PD.${model.result < 0 ? 'loss' : 'n'}`), amount: at(model.result) })
    }
    if (model.low < 0) list.push({ id: 'zero', zero: true, name: t('p3d.zeroLine') })
    return list
  }, [model, step, narrow, language, t])   // eslint-disable-line react-hooks/exhaustive-deps -- «short» y «one» solo dependen del idioma y del ancho

  useEffect(() => {
    try {
      const letter = (i) => new Date(2026, i, 1).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'long' })[0].toUpperCase()
      scene.current = createIncomeScene({ canvas: canvas.current, labels: labels.current, onPick: (tag) => setPicked(tag.id),
        signs: { bank: t('p3d.bank'), tax: t('p3d.tax'), months: [...Array(12)].map((_, i) => letter(i)) } })
    } catch {
      setNoWebgl(true)   // eslint-disable-line react-hooks/set-state-in-effect -- solo al arrancar: el navegador no tiene WebGL
    }
    return () => { scene.current?.dispose(); scene.current = null }
  }, [])   // eslint-disable-line react-hooks/exhaustive-deps -- la maqueta se monta una vez; al cambiar de idioma se monta otra (key)

  useEffect(() => {
    scene.current?.show({ model, to: step.to, view: FOLLOW.includes(step.id) ? 'follow' : step.id === 'sim' ? 'sim' : 'all', focus: step.focus ?? null, months, tags })
  }, [model, step, months, tags])

  function go(i) { setN((i + steps.length) % steps.length); setSim({}); setPicked(null) }

  return (
    <Steps3D canvas={canvas} labels={labels} kickers={steps.map((s) => t(`p3d.kicker.${s.kicker ?? s.id}`))} n={n} go={go} where={t('p3d.where')} place={place}
             alt={t('p3d.canvas')} title={title} text={text} noWebgl={noWebgl} clean={clean} setClean={setClean} more={more} onTidy={() => setPicked(null)} panel={playing}>
      <dl className="b3d-cifras">
        <div><dt>{t('p3d.sales')}</dt><dd>{signed(model.sales)}</dd></div>
        {step.id !== 'sales' && <div><dt>{t(`p3d.sub.${subtotal(model, step.to)}`)}</dt><dd>{signed(level)}</dd></div>}
        {finished && <div className={model.result < 0 ? 'mal' : 'bien'}>{t(`p3d.pill.${sign(model.result)}`)}</div>}
      </dl>
      {picked && <StopCard id={picked} model={model} rows={rows} signed={signed} one={one} onClose={() => setPicked(null)} />}
      {playing && !picked && (
        <section className="b3d-panel mandos" aria-label={t('p3d.head.sim')}>
          {controls.map((k) => {
            const v = sim[k.id] ?? 0
            return (
              <label key={k.id}><span>{t(`p3d.knob.${k.id}`)}<output>{k.money ? whole(v) : `${v > 0 ? '+' : v < 0 ? '−' : ''}${Math.abs(v)}\u00a0%`}</output></span>
                <input type="range" min={k.min} max={k.max} step={k.step} value={v} onChange={(e) => setSim({ ...sim, [k.id]: Number(e.target.value) })} /></label>
            )
          })}
          <button type="button" className="volver" disabled={!moved} onClick={() => setSim({})}><RotateCcw {...ICON} /> {t('p3d.reset')}</button>
        </section>
      )}
    </Steps3D>
  )
}

// La ficha de una parada: qué es, cuánto pesa sobre las ventas y qué partidas del informe lleva dentro
function StopCard({ id, model, rows, signed, one, onClose }) {
  const { t, language } = useI18n()
  const stop = id === END ? { amount: model.result, items: [{ code: 'PD', amount: model.result }] } : stopOf(model, id)
  if (!stop) return null
  const share = per100(model, stop.amount), name = (code) => officialName(rows, code.replace('_0', ''), language)
  return (
    <Card3D onClose={onClose} title={t(`p3d.stop.${id}.${id === END && stop.amount < 0 ? 'loss' : 'n'}`)}>
      <p className="importe">{signed(stop.amount)}{share !== null && id !== 'P1' && <small>{one(share)} € {t('p3d.per100')}</small>}</p>
      <p>{t(`p3d.stop.${id}.d`)}</p>
      {stop.items.length === 1 && <p className="oficial">{t('p3d.inReport')}: <strong>{name(stop.items[0].code)}</strong></p>}
      {stop.items.length > 1 && <ul>{stop.items.map((x) => <li key={x.code}><span>{name(x.code)}</span><b>{signed(x.amount)}</b></li>)}</ul>}
    </Card3D>
  )
}
