import { useEffect, useMemo, useRef, useState } from 'react'
import { RotateCcw } from 'lucide-react'
import { useI18n } from '../i18n'
import { ICON } from '../icons'
import { fill } from '../balance3d'
import { DEND, IEND, PIPES, buildCash, levelOf, operations, play, range, story } from '../cash3d'
import { stopOf } from '../pyg3d'
import { createCashScene } from '../scene3d/cashScene'
import { aboutOf } from '../askCompany'
import { ask, officialName, placeOf, useAmounts } from '../report3d'
import { Card3D, Dialog3D, Steps3D } from './Scene3D'

// v1.3.0 · EL FLUJO DE EFECTIVO EN 3D (ADR 0114): un depósito con tres tuberías y, para la del negocio, los dos métodos. Las tuberías
// llevan las cifras del método elegido en la pantalla. Solo lee; el «¿Y si…?» trabaja con una copia en memoria y no guarda nada.
export default function CashFlow3D({ onClose, method, ...asked }) {
  const { t, language } = useI18n()
  const args = { p_company: asked.company.id, p_year: Number(asked.year), p_drafts: asked.drafts }
  const load = () => Promise.all([ask('cash_flow_check', args), ...['direct', 'indirect'].map((m) => ask('cash_flow_statement', { ...args, p_method: m }))])
    .then(([check, direct, indirect]) => ({ check, direct, indirect }))
  return (
    <Dialog3D company={asked.company} about={aboutOf('cashflow', asked)} join={asked} load={load} title={t('c3d.title')} onClose={onClose} isEmpty={(data) => buildCash(data).empty}>
      {({ rows: data, ...p }) => <Stage key={language} {...p} data={data} method={method} place={placeOf(t, 'c3d.at', asked)} />}
    </Dialog3D>
  )
}

function Stage({ data, method, place, clean, setClean, more }) {
  const { t, language } = useI18n()
  const canvas = useRef(null), labels = useRef(null), scene = useRef(null)
  const [noWebgl, setNoWebgl] = useState(false)
  const [n, setN] = useState(0)
  const [sim, setSim] = useState(null)          // { flows, profit, op } mientras se juega en el «¿Y si…?»
  const [picked, setPicked] = useState(null)    // la tubería o la parada que explica la ficha
  const { narrow, eur, signed, short } = useAmounts()

  const cash = useMemo(() => buildCash(data, method), [data, method])
  const steps = useMemo(() => story(cash), [cash])
  const ops = useMemo(() => operations(cash), [cash])
  const step = steps[n], tank = step.view === 'tank' || step.view === 'sim', profit = cash.indirect.amount('IA1')
  const flows = sim?.flows ?? step.flows, level = tank ? levelOf(cash.opening, flows) : 0

  const vars = {
    ...Object.fromEntries(Object.entries(step.money ?? {}).map(([k, v]) => [k, eur(v)])),
    ...Object.fromEntries(Object.entries(step.signedMoney ?? {}).map(([k, v]) => [k, signed(v)])),
    s: step.stop ? t(`c3d.stop.${step.stop}.n`) : '', e: step.entry ?? '',
  }
  const nbsp = (s) => s.replaceAll(' €', '\u00a0€')
  const title = nbsp(sim ? t(`c3d.op.${sim.op.id}.n`) : fill(t(`c3d.head.${step.title}`), vars))
  const text = nbsp(sim ? fill(t(`c3d.op.${sim.op.id}.d`), { x: eur(sim.op.x) }) : step.text.map((k) => fill(t(`c3d.text.${k}`), vars)).join(' '))

  const tags = useMemo(() => {
    if (tank) {
      const list = step.id === 'hook' ? [{ id: 'level', name: t('c3d.money'), amount: short(level) }]
        : PIPES.filter((p) => step.id === 'idea' || step.id === 'closed' || step.id === 'sim' || step.pipe === p.key || flows[p.key])
          .map(({ key }) => ({ id: key, pick: true, name: t(`c3d.pipe.${key}.n`), amount: step.id === 'idea' ? '' : flows[key] ? `${flows[key] > 0 ? '+' : ''}${short(flows[key])}` : t('c3d.closedPipe') }))
      if (range(cash, level).low < 0) list.push({ id: 'zero', zero: true, name: t('c3d.zeroLine') })
      return list
    }
    const both = step.view === 'both'
    return (both ? ['direct', 'indirect'] : [step.view]).flatMap((path) => {
      const m = cash[path], end = path === 'direct' ? DEND : IEND, first = m.stops[0].key, wide = both || step.to === end
      const big = m.stops.slice(1).sort((a, b) => Math.abs(b.amount) - Math.abs(a.amount))[0]?.key
      const list = m.stops.filter((s) => !wide || (both ? !narrow && s.key === first : !narrow || [first, big].includes(s.key)))
        .map((s) => ({ id: s.key, path, pick: true, plus: s.amount > 0, name: t(`c3d.stop.${s.key}.${narrow ? 'm' : 'n'}`), amount: `${s.key !== first && s.amount > 0 ? '+' : ''}${short(s.amount)}` }))
      if (wide) list.push({ id: end, path, pick: true, alert: m.result < 0, name: both ? t(`c3d.${path}`) : t(`c3d.stop.${end}.${m.result < 0 ? 'short' : narrow ? 'm' : 'n'}`), amount: short(m.result < 0 && !both ? -m.result : m.result) })
      if (m.low < 0 && !both) list.push({ id: 'zero', path, zero: true, name: t('c3d.zeroLine') })
      return list
    })
  }, [cash, step, flows, level, tank, narrow, language, t])   // eslint-disable-line react-hooks/exhaustive-deps -- «short» solo depende del idioma y del ancho

  useEffect(() => {
    try {
      scene.current = createCashScene({ canvas: canvas.current, labels: labels.current, onPick: (tag) => setPicked(tag),
        signs: { firm: t('c3d.firm'), funds: t('c3d.funds'), bank: t('c3d.bank'), tax: t('c3d.tax'), direct: t('c3d.signDirect'), indirect: t('c3d.signIndirect') } })
    } catch {
      setNoWebgl(true)   // eslint-disable-line react-hooks/set-state-in-effect -- solo al arrancar: el navegador no tiene WebGL
    }
    return () => { scene.current?.dispose(); scene.current = null }
  }, [])   // eslint-disable-line react-hooks/exhaustive-deps -- la maqueta se monta una vez; al cambiar de idioma se monta otra (key)

  useEffect(() => {
    const pipe = sim?.op.pipe ?? step.pipe ?? null
    scene.current?.show({ view: step.view, to: step.to, level, range: range(cash, level), pipe, amount: sim ? sim.op.cash : pipe ? cash.flows[pipe] : 0,
      direct: cash.direct, indirect: cash.indirect, tags })
  }, [cash, step, sim, level, tags])

  function go(i) { setN((i + steps.length) % steps.length); setSim(null); setPicked(null) }
  const jump = (view) => go(steps.findIndex((s) => s.view === view))
  const at = !tank && step.view !== 'both' ? cash[step.view] : null

  return (
    <Steps3D canvas={canvas} labels={labels} kickers={steps.map((s) => t(`c3d.kicker.${s.id}`))} n={n} go={go} where={t('c3d.where')} place={place}
             alt={t(tank ? 'c3d.canvasTank' : 'c3d.canvasStairs')} title={title} text={text} noWebgl={noWebgl} clean={clean} setClean={setClean} more={more}
             onTidy={() => setPicked(null)} panel={step.view === 'sim'}>
      <dl className="b3d-cifras">
        {(tank || step.view === 'indirect') && <div><dt>{t(narrow ? 'c3d.profitShort' : 'c3d.profit')}</dt><dd>{signed(sim?.profit ?? profit)}</dd></div>}
        {tank && <div><dt>{t('c3d.money')}</dt><dd>{signed(level)}</dd></div>}
        {at && step.to !== at.stops[0].key && <div><dt>{t(step.to === DEND || step.to === IEND ? 'c3d.business' : 'p3d.sub.left')}</dt><dd>{signed(stopOf(at, step.to)?.to ?? at.result)}</dd></div>}
        {step.settled && <div className={cash.balanced ? 'bien' : 'mal'}>{t(cash.balanced ? 'c3d.balanced' : 'c3d.gap')}</div>}
      </dl>
      {!tank && (
        <div className="b3d-metodo" role="group" aria-label={t('c3d.toggle')}>
          {['direct', 'indirect', 'both'].map((v) => (
            <button key={v} type="button" aria-pressed={step.view === v} onClick={() => jump(v)}>{t(v === 'both' ? 'c3d.kicker.both' : `c3d.${v}`)}</button>
          ))}
        </div>
      )}
      {picked && <CashCard tag={picked} cash={cash} flows={flows} data={data} signed={signed} onClose={() => setPicked(null)} />}
      {step.view === 'sim' && !picked && (
        <section className="b3d-panel" aria-label={t('c3d.head.sim')}>
          {ops.map((op) => (
            <button key={op.id} type="button" onClick={() => setSim(play(sim ?? { flows: cash.flows, profit }, op))}>{t(`c3d.op.${op.id}.n`)}</button>
          ))}
          <button type="button" className="volver" disabled={!sim} onClick={() => setSim(null)}><RotateCcw {...ICON} /> {t('c3d.reset')}</button>
        </section>
      )}
    </Steps3D>
  )
}

// La ficha: una tubería, con las partidas del informe que pasan por ella, o una parada de las escaleras
function CashCard({ tag, cash, flows, data, signed, onClose }) {
  const { t, language } = useI18n()
  const pipe = PIPES.find((p) => p.key === tag.id)
  if (pipe) {
    const rows = data[cash.method], root = `${cash.method === 'direct' ? 'D' : 'I'}${pipe.activity}`
    const lines = rows.filter((r) => r.parent === root && Number(r.amount) !== 0)
    return (
      <Card3D onClose={onClose} title={t(`c3d.pipe.${pipe.key}.n`)}>
        <p className="importe">{signed(flows[pipe.key])}</p>
        <p>{t(`c3d.pipe.${pipe.key}.d`)}</p>
        {lines.length ? <ul>{lines.map((r) => <li key={r.code}><span>{language === 'en' ? r.label_en : r.label}</span><b>{signed(Number(r.amount))}</b></li>)}</ul>
          : <p>{t('c3d.noLines')}</p>}
      </Card3D>
    )
  }
  const model = cash[tag.path], end = tag.id === DEND || tag.id === IEND, rows = data[tag.path], total = tag.path === 'direct' ? 'DA' : 'IA'
  const stop = end ? { amount: model.result, items: [{ code: total, amount: model.result }] } : stopOf(model, tag.id)
  if (!stop) return null
  const name = (code) => officialName(rows, code.replace('_0', ''), language)
  return (
    <Card3D onClose={onClose} title={t(`c3d.stop.${tag.id}.${end && stop.amount < 0 ? 'short' : 'n'}`)}>
      <p className="importe">{signed(end && stop.amount < 0 ? -stop.amount : stop.amount)}</p>
      <p>{t(`c3d.stop.${tag.id}.d`)}</p>
      {stop.items.length === 1 && <p className="oficial">{t('c3d.inReport')}: <strong>{name(stop.items[0].code)}</strong></p>}
      {stop.items.length > 1 && <ul>{stop.items.map((x) => <li key={x.code}><span>{name(x.code)}</span><b>{signed(x.amount)}</b></li>)}</ul>}
    </Card3D>
  )
}
