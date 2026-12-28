import { useEffect, useMemo, useRef, useState } from 'react'
import { RotateCcw } from 'lucide-react'
import { useI18n } from '../i18n'
import { ICON } from '../icons'
import { fill } from '../balance3d'
import { ratioParts, ratioReading, ratioText, ratioZone } from '../ratioCards'
import { GROUPS, applyOp, boards, canApply, changes, count, figuresOf, isEmpty, lanes, operations, recompute, story, toneOf } from '../ratios3d'
import { createRatiosScene } from '../scene3d/ratiosScene'
import { aboutOf } from '../askCompany'
import { placeOf, useAmounts } from '../report3d'
import { Card3D, Dialog3D, Steps3D } from './Scene3D'

// v1.5.0 · LOS RATIOS EN 3D (ADR 0116): un muro con una ficha por ratio y una maqueta para cada una de las cinco preguntas. Solo lee; el
// «¿Y si…?» trabaja con una copia en memoria y no guarda nada.
const TAGS = { liquidity: ['CASH', 'QR', 'CR', 'WC'], solvency: ['SOLV', 'AUT', 'DQ', 'DEBT', 'FINC'], margin: ['EBITDA', 'OPM', 'NPM'], yield: ['ROA', 'ROE', 'ATO'] }

//   data: las filas de la pantalla, que ya tiene los ratios con su pregunta y sus componentes
export default function Ratios3D({ onClose, data, ...asked }) {
  const { t, language } = useI18n()
  return (
    <Dialog3D company={asked.company} about={aboutOf('ratios', asked)} load={() => Promise.resolve(data)} title={t('r3d.title')} onClose={onClose} isEmpty={(rows) => isEmpty(figuresOf(rows))}>
      {({ rows, ...p }) => <Stage key={language} {...p} rows={rows} year={Number(asked.year)} place={placeOf(t, 'c3d.at', asked)} />}
    </Dialog3D>
  )
}

function Stage({ rows, year, place, clean, setClean }) {
  const { t, language } = useI18n()
  const canvas = useRef(null), labels = useRef(null), scene = useRef(null)
  const [noWebgl, setNoWebgl] = useState(false)
  const [n, setN] = useState(0)
  const [sim, setSim] = useState(null)          // { f, before, op } mientras se juega en el «¿Y si…?»
  const [picked, setPicked] = useState(null)    // el ratio que explica la ficha
  const { narrow, eur, whole } = useAmounts()

  const f = useMemo(() => figuresOf(rows), [rows])
  const steps = useMemo(() => story(rows), [rows])
  const ops = useMemo(() => operations(f), [f])
  const track = useMemo(() => lanes(rows), [rows])
  const step = steps[n], op = sim?.op ?? step.op ?? null
  const before = sim?.before ?? rows
  const now = useMemo(() => (sim ? recompute(rows, sim.f) : step.op ? recompute(rows, applyOp(f, step.op)) : rows), [sim, step, rows, f])
  const moved = useMemo(() => (op ? changes(before, now) : {}), [op, before, now])
  const byCode = useMemo(() => Object.fromEntries(now.map((r) => [r.code, r])), [now])

  const value = (r) => (r.unit === 'eur' && r.value != null ? `${r.value < 0 ? '−' : ''}${whole(Math.abs(r.value))}` : ratioText(r.value, r.unit, language, t('days')).replace('-', '−'))
  const text100 = (v) => ratioText(Math.round(v * 100), 'days', language, '').trim()
  const abs = (v) => eur(Math.abs(v ?? 0)), v0 = Object.fromEntries(rows.map((r) => [r.code, r.value == null ? null : Number(r.value)]))
  const vars = { m: rows.length, ac: abs(f.ac), pc: abs(f.pc), wc: abs(v0.WC), sales: abs(f.sales), cfo: abs(f.cfo), profit: abs(f.profit), cr: ratioText(v0.CR, 'ratio', language), debt: text100(v0.DEBT ?? 0),
    dpo: ratioText(v0.DPO, 'days', language, t('days')), gate: track.gate ?? '' }
  const nbsp = (s) => s.replaceAll(' €', '\u00a0€').replaceAll(' %', '\u00a0%')
  const codes = Object.keys(moved), touched = new Set(now.filter((r) => codes.includes(r.code)).map((r) => r.grp)).size
  const title = op ? fill(t(codes.length ? 'r3d.head.op' : 'r3d.head.op0'), { n: codes.length, m: rows.length }) : t(`r3d.head.${step.id === 'all' && !step.count.out ? 'allOk' : step.id}`)
  const text = nbsp(op ? `${fill(t(`r3d.op.${op.id}.d`), { x: whole(op.x) })} ${touched ? fill(t(touched === 1 ? 'r3d.text.move1' : 'r3d.text.moves'), { g: touched }) : ''}`
    : step.text.map((k) => fill(t(`r3d.text.${k === 'activity' && track.gate == null ? 'activityFree' : k}`), vars)).join(' '))

  const tags = useMemo(() => {
    const own = (code, more = {}) => { const r = byCode[code]; return { id: code, at: code, pick: true, tone: toneOf(r.status), name: t(`r3d.code.${code}`), amount: r.value == null ? t('r3d.noValue') : value(r), hint: narrow ? '' : t(`r3d.hint.${code}`), ...more } }
    const plain = (at, tone, name, v, more) => ({ id: at, at, tone, name, amount: v, tall: narrow && step.id === 'idea', ...more })
    if (step.id === 'idea') {
      return [plain('ac', 'gold', t('r3d.chip.ac'), whole(f.ac)), plain('pc', 'pc', t('r3d.chip.pc'), whole(f.pc)),
        ...(f.pc > 0 ? [own('CR', { at: 'times', hint: '', amount: fill(t(v0.CR >= 1 ? 'r3d.times' : 'r3d.covers'), { n: v0.CR >= 1 ? value(byCode.CR) : text100(v0.CR) }) })] : [])]
    }
    if (step.id === 'liquidity') return TAGS.liquidity.map((c) => own(c, { tall: narrow, ...(c === 'WC' && f.ac < f.pc && !narrow ? { hint: t('r3d.hint.WCneg') } : {}) }))
    if (step.id === 'activity') return [...track.list.map((l) => own(l.code, { hint: '' })), ...(track.gate ? [plain('gate', 'ok', t('r3d.chip.gate'), `${track.gate} ${t('days')}`)] : [])]
    if (step.id === 'cash') {
      const profit = plain('profit', 'lime', t(f.profit < 0 ? 'r3d.chip.loss' : 'r3d.chip.profit'), whole(Math.abs(f.profit)), { alert: f.profit < 0 })
      return [...(narrow ? [] : [profit]), own('CFO', { alert: f.cfo < 0 }), own('CFQ'), ...(narrow ? [] : [plain('pc', 'pc', t('r3d.chip.pc'), whole(f.pc))]), own('CFD')]
    }
    return (TAGS[step.id] ?? []).map((c) => own(c, { tall: narrow }))
  }, [step, byCode, f, track, narrow, language, t])   // eslint-disable-line react-hooks/exhaustive-deps -- los importes solo dependen del idioma y del ancho

  useEffect(() => {
    try {
      const names = (key, list) => Object.fromEntries(list.map((k) => [k, t(`r3d.${key}.${k}`)]))
      scene.current = createRatiosScene({ canvas: canvas.current, labels: labels.current, onPick: (tag) => setPicked(byCode[tag.at] ? tag.at : tag.id),
        wall: GROUPS.map((g) => ({ title: t(`r3d.group.${g}`), ask: t(`r3d.ask.${g}`), codes: rows.filter((r) => r.grp === g).map((r) => r.code) })), boards: boards(f), lanes: lanes(rows),
        signs: { code: names('code', rows.map((r) => r.code)), lane: names('lane', ['DIO', 'DSO', 'DPO']), block: names('block', ['cash', 'recv', 'inv', 'pc', 'pnc', 'pn', 'act', 'gap']),
          col: names('col', ['have', 'due', 'act', 'whose', 'sales', 'ebitda', 'ebit', 'net', 'all', 'owners', 'profit', 'cfo', 'pc']) } })
    } catch {
      setNoWebgl(true)   // eslint-disable-line react-hooks/set-state-in-effect -- solo al arrancar: el navegador no tiene WebGL
    }
    return () => { scene.current?.dispose(); scene.current = null }
  }, [])   // eslint-disable-line react-hooks/exhaustive-deps -- la maqueta se monta una vez; al cambiar de idioma se monta otra (key)

  useEffect(() => {
    const tiles = (list, delta = {}) => Object.fromEntries(list.map((r) => [r.code, { text: value(r), tone: toneOf(r.status), delta: delta[r.code] ?? 0, moved: r.code in delta }]))
    scene.current?.show({ view: step.id, board: step.board, tiles: tiles(op ? before : rows), after: op ? tiles(now, moved) : null, tags })
  }, [step, op, before, now, moved, tags])   // eslint-disable-line react-hooks/exhaustive-deps -- los textos de las fichas salen de lo mismo

  function go(i) { setN((i + steps.length) % steps.length); setSim(null); setPicked(null) }
  const play = (o) => { setPicked(null); setSim({ f: applyOp(sim?.f ?? f, o), before: now, op: o }) }
  const total = count(now), board = step.board === 'wall'

  return (
    <Steps3D canvas={canvas} labels={labels} kickers={steps.map((s) => t(`r3d.kicker.${s.id}`))} n={n} go={go} where={t('r3d.where')} place={place}
             alt={t('r3d.canvas')} title={title} text={text} noWebgl={noWebgl} clean={clean} setClean={setClean} onTidy={() => setPicked(null)} panel={step.id === 'sim'}>
      {board && step.id !== 'hook' && (
        <dl className="b3d-cifras b3d-zonas">
          {['ok', 'out', 'none'].map((k) => <div key={k} className={k}><dd>{total[k]}</dd> <dt>{t(`r3d.legend.${k}`)}</dt></div>)}
        </dl>
      )}
      {picked && byCode[picked] && <Ratio r={byCode[picked]} byCode={byCode} value={value} year={year} onClose={() => setPicked(null)} />}
      {step.id === 'sim' && !picked && (
        <section className="b3d-panel" aria-label={t('r3d.head.sim')}>
          {ops.map((o) => (
            <button key={o.id} type="button" disabled={!canApply(sim?.f ?? f, o)} onClick={() => play(o)}>{t(`r3d.op.${o.id}.n`)}</button>
          ))}
          <button type="button" className="volver" disabled={!sim} onClick={() => setSim(null)}><RotateCcw {...ICON} /> {t('r3d.reset')}</button>
        </section>
      )}
    </Steps3D>
  )
}

// La ficha de un ratio: su pregunta, la cuenta con las cifras de la empresa, su zona y el año anterior
function Ratio({ r, byCode, value, year, onClose }) {
  const { t, language } = useI18n()
  const { signed } = useAmounts()
  const en = language === 'en', parts = ratioParts(r, byCode, language), read = ratioReading(r, language), zone = ratioZone(r, language, t('days')), tone = toneOf(r.status)
  return (
    <Card3D onClose={onClose} title={en ? r.label_en : r.label}>
      <p>{(en ? r.question_en : r.question) ?? ''}</p>
      <p className="importe">{r.value == null ? t('r3d.noValue') : value(r)} {r.value_prev != null && <small>{fill(t('r3d.prev'), { y: year - 1, v: value({ ...r, value: Number(r.value_prev) }) })}</small>}</p>
      {parts ? (
        <ul>
          {parts.map((p, i) => <li key={p.label}><span>{i ? `${r.op === '−' ? '−' : '÷'} ` : ''}{p.label}{i && r.op === '×365' ? ' × 365' : ''}</span><b>{signed(p.amount)}</b></li>)}
        </ul>
      ) : <p>{en ? r.help_en : r.help}</p>}
      <p><span className={`zona ${tone}`}>{t(`r3d.tone.${tone}`)}</span>{zone ? ` ${zone}` : ''}</p>
      {read && <p>{read}</p>}
    </Card3D>
  )
}
