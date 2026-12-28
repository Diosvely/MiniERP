import { useEffect, useMemo, useRef, useState } from 'react'
import { ArrowRight, RotateCcw } from 'lucide-react'
import { useI18n } from '../i18n'
import { ICON } from '../icons'
import { companyPath, navigate } from '../router'
import { fill } from '../balance3d'
import { applyOp, buildTable, canApply, figuresOf, isEmpty, moved, operations, story, verdict } from '../together'
import { createTogetherScene } from '../scene3d/togetherScene'
import { aboutOf } from '../askCompany'
import { placeOf, useAmounts } from '../report3d'
import { Card3D, Dialog3D, Steps3D } from './Scene3D'

// v1.4.0 · LOS TRES INFORMES EN 3D (ADR 0115): una mesa con el depósito del dinero, las dos torres del Balance y la columna de los
// resultados. Solo lee; el «¿Y si…?» trabaja con una copia en memoria y no guarda nada.
const REPORT = { tank: 'cashflow', gain: 'pyg', loss: 'pyg', income: 'pyg', costs: 'pyg', result: 'pyg' }
const FOCUS = { result: ['res', 'prior', 'gain', 'loss'], money: ['tank', 'cash'], rest: ['fixed', 'recv', 'stock', 'other', 'prior', 'own', 'loan', 'pay'] }

//   data: los tres informes, que la pantalla ya ha pedido
export default function Together3D({ onClose, data, ...asked }) {
  const { t, language } = useI18n()
  return (
    <Dialog3D company={asked.company} about={aboutOf('together', asked)} load={() => Promise.resolve(data)} title={t('t3d.title')} onClose={onClose} isEmpty={(rows) => isEmpty(figuresOf(rows))}>
      {({ rows, ...p }) => <Stage key={language} {...p} data={rows} company={asked.company} place={placeOf(t, 'c3d.at', asked)} />}
    </Dialog3D>
  )
}

function Stage({ data, company, place, clean, setClean }) {
  const { t, language } = useI18n()
  const canvas = useRef(null), labels = useRef(null), scene = useRef(null)
  const [noWebgl, setNoWebgl] = useState(false)
  const [n, setN] = useState(0)
  const [sim, setSim] = useState(null)          // { g, op } mientras se juega en el «¿Y si…?»
  const [picked, setPicked] = useState(null)    // el bloque que explica la ficha
  const { narrow, eur, whole, signed, short } = useAmounts()

  const g = useMemo(() => figuresOf(data), [data])
  const base = useMemo(() => buildTable(g), [g])
  const steps = useMemo(() => story(base), [base])
  const ops = useMemo(() => operations(g), [g])
  const step = steps[n], op = sim?.op ?? step.op ?? null
  const now = useMemo(() => (sim ? buildTable(sim.g) : step.op ? buildTable(applyOp(g, step.op)) : base), [sim, step, g, base])

  const vars = { ...Object.fromEntries(Object.entries(step.money ?? {}).map(([k, v]) => [k, eur(v)])),
    ...Object.fromEntries(Object.entries(step.signedMoney ?? {}).map(([k, v]) => [k, signed(v)])) }
  const nbsp = (s) => s.replaceAll(' €', '\u00a0€')
  const title = t(`t3d.head.${op ? verdict(op) : step.title}`)
  const text = nbsp(op ? `${fill(t(`t3d.op.${op.id}.d`), { x: whole(op.x) })}${now.gap ? '' : ` ${fill(t('t3d.text.even'), { t: signed(now.assets) })}`}`
    : step.text.map((k) => fill(t(`t3d.text.${k}`), vars)).join(' '))

  const tags = useMemo(() => {
    const part = (key, v) => t(`t3d.part.${key}.${v < 0 ? 'neg' : 'n'}`), plus = (v) => `${v > 0 ? '+' : v < 0 ? '−' : ''}${short(Math.abs(v))}`
    const own = (key, more = {}) => { const v = key === 'tank' ? now.g.tank : now.g[key]; return { id: key, at: key, tone: key, pick: true, alert: v < 0, name: part(key, v), amount: short(v), ...more } }
    const result = (more) => ({ id: 'result', at: 'result', tone: 'res', pick: true, alert: now.g.res < 0, name: t(`t3d.${now.g.res < 0 ? 'loss' : now.g.res ? 'gain' : 'zero'}`), amount: short(Math.abs(now.g.res)), ...more })
    const tank = (more) => ({ id: 'tank', at: 'tank', tone: 'cash', pick: true, alert: now.g.tank < 0, name: t('t3d.tank'), amount: short(now.g.tank), ...more })
    const balance = (more) => ({ id: 'balance', at: 'balance', name: t('t3d.balance'), amount: short(now.assets), ...more })
    if (step.id === 'ask') {
      const q = (k) => t(`t3d.ask.${k}${narrow ? 'Short' : ''}`)
      return [tank({ name: q('cash'), amount: '', alert: false }), balance({ name: q('balance'), amount: '' }), result({ name: q('result'), amount: '', alert: false })]
    }
    if (step.id === 'result') return [result(), ...(g.res ? [own('res', { name: t('t3d.inEquity') })] : []), ...(g.prior ? [own('prior')] : [])]
    if (step.id === 'money') return [tank(), ...(g.cash ? [own('cash', { name: t('t3d.inBalance') })] : [])]
    // Del resultado al dinero: lo que han puesto otros suma; en lo que se ha convertido el dinero, resta
    if (step.id === 'rest') return FOCUS.rest.filter((k) => g[k]).map((k) => { const v = ['fixed', 'recv', 'stock', 'other'].includes(k) ? -g[k] : g[k]; return own(k, { out: true, alert: false, name: t(`t3d.part.${k}.${narrow ? 'm' : 'n'}`), amount: plus(v) }) })
    if (!op) return [tank(), balance(), result()]
    const m = moved(op), still = t('t3d.still')
    return [tank({ name: `${t('t3d.cash')}`, amount: m.cash ? plus(m.cash) : still, alert: m.cash < 0, quiet: !m.cash }),
      balance({ name: t('t3d.report'), amount: m.assets ? plus(m.assets) : t(narrow ? 't3d.insideShort' : 't3d.inside'), alert: m.assets < 0 }),
      result({ name: t('t3d.result'), amount: m.res ? plus(m.res) : still, alert: m.res < 0, quiet: !m.res })]
  }, [g, now, step, op, narrow, language, t])   // eslint-disable-line react-hooks/exhaustive-deps -- «short» solo depende del idioma y del ancho

  useEffect(() => {
    try {
      const part = Object.fromEntries(['cash', 'fixed', 'recv', 'stock', 'other', 'res', 'prior', 'own', 'loan', 'pay', 'gain', 'loss', 'income', 'costs'].map((k) => [k,
        t(`t3d.sign.${k === 'res' ? (g.res < 0 ? 'loss' : 'gain') : k}`)]))
      scene.current = createTogetherScene({ canvas: canvas.current, labels: labels.current, onPick: (tag) => setPicked(tag.at),
        signs: { cashflow: t('t3d.sign.cashflow'), balance: t('t3d.sign.balance'), pyg: t('t3d.sign.pyg'), part } })
    } catch {
      setNoWebgl(true)   // eslint-disable-line react-hooks/set-state-in-effect -- solo al arrancar: el navegador no tiene WebGL
    }
    return () => { scene.current?.dispose(); scene.current = null }
  }, [])   // eslint-disable-line react-hooks/exhaustive-deps -- la maqueta se monta una vez; al cambiar de idioma se monta otra (key)

  useEffect(() => {
    const glow = op ? [...Object.keys(op.move), ...(op.move.cash ? ['tank'] : []), ...(op.move.res > 0 ? ['gain', 'income'] : op.move.res < 0 ? ['loss', 'costs'] : [])] : []
    scene.current?.show({ view: step.id, base, after: op ? now : null, glow, tags, focus: FOCUS[step.id] ?? null,
      bridges: step.id === 'ask' || step.id === 'rest' ? [] : step.id === 'result' ? ['result'] : step.id === 'money' ? ['money'] : ['money', 'result'] })
  }, [step, base, now, op, tags])

  function go(i) { setN((i + steps.length) % steps.length); setSim(null); setPicked(null) }
  const play = (o) => { setPicked(null); setSim({ g: applyOp(sim?.g ?? g, o), op: o }) }
  const agrees = step.id === 'money' ? !base.cashGap : true

  return (
    <Steps3D canvas={canvas} labels={labels} kickers={steps.map((s) => t(`t3d.kicker.${s.id}`))} n={n} go={go} where={t('t3d.where')} place={place}
             alt={t('t3d.canvas')} title={title} text={text} noWebgl={noWebgl} clean={clean} setClean={setClean} onTidy={() => setPicked(null)} panel={step.id === 'sim'}>
      <dl className="b3d-cifras">
        {op && <>
          <div><dt>{t('t3d.cash')}</dt><dd>{signed(now.g.tank)}</dd></div>
          <div><dt>{t('t3d.result')}</dt><dd>{signed(now.g.res)}</dd></div>
        </>}
        {step.settled && <div className={agrees ? 'bien' : 'mal'}>{t(agrees ? 't3d.same' : 't3d.differ')}</div>}
      </dl>
      {picked && <Block at={picked} table={now} signed={signed} company={company} onClose={() => setPicked(null)} />}
      {step.id === 'sim' && !picked && (
        <section className="b3d-panel" aria-label={t('t3d.head.sim')}>
          {ops.map((o) => (
            <button key={o.id} type="button" disabled={!canApply(sim?.g ?? g, o)} onClick={() => play(o)}>{t(`t3d.op.${o.id}.n`)}</button>
          ))}
          <button type="button" className="volver" disabled={!sim} onClick={() => setSim(null)}><RotateCcw {...ICON} /> {t('t3d.reset')}</button>
        </section>
      )}
    </Steps3D>
  )
}

// La ficha de un bloque: qué es, cuánto es y el informe donde está
function Block({ at, table, signed, company, onClose }) {
  const { t } = useI18n()
  const { g } = table, key = at === 'result' ? (g.res < 0 ? 'loss' : 'gain') : at
  const amount = { tank: g.tank, gain: g.res, loss: g.res, income: g.income, costs: -g.costs }[key] ?? g[key]
  const report = REPORT[key] ?? 'balance', cut = table.result.find((x) => x.key === key)?.cut
  return (
    <Card3D onClose={onClose} title={t(`t3d.part.${key}.${amount < 0 && key !== 'costs' ? 'neg' : 'n'}`)}>
      <p className="importe">{signed(amount)}</p>
      <p>{t(`t3d.part.${key}.d`)} {cut && t('t3d.cut')}</p>
      <button type="button" className="abrir" onClick={() => navigate(companyPath(company.id, report))}>{t('t3d.open')}: {t(`nav.${report}.label`)} <ArrowRight {...ICON} /></button>
    </Card3D>
  )
}
