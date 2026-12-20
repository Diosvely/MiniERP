import { useEffect, useRef, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money } from '../format'
import { DECISIONS, barWidth, changedParams } from '../decisions'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.84.0 · COSTES X · DECISIONES A CORTO PLAZO (ADR 0095): cinco simuladores (pedido especial, precio mínimo, recurso
// escaso, cerrar una línea, hacer o comprar). Cada tarjeta enseña sus parámetros, la tabla de tres columnas (diferencial,
// oportunidad, «no cuenta» con su motivo), la barra de ganar o perder, la frase-gancho y la recomendación. Solo análisis:
// no crea asientos ni cambia el caso. Todo se calcula en SQL (erp.decide_*, 0123); la pantalla solo pregunta y dibuja.

// Los controles de cada simulador (el orden de la pantalla)
const ORDER_FIELDS = ['material', 'labour_hours', 'labour_rate', 'machine_hours', 'variable_overhead_rate', 'fixed_overhead_rate',
  'free_machine_hours', 'displaced_margin_per_hour', 'sunk']
const FIELDS = {
  special_order: ['price', ...ORDER_FIELDS],
  min_price: ORDER_FIELDS,
  scarce_resource: ['hours', 'hours_per_kg'],
  drop_line: ['boxes', 'margin', 'avoidable_fixed', 'freed_capacity_margin'],
  make_or_buy: ['boxes', 'buy_price', 'variable_cost', 'avoidable_fixed', 'freed_capacity_margin'],
}
const PRODUCT_FIELDS = ['margin', 'kg', 'demand']
const num = (v) => Number(String(v ?? '').replace(',', '.'))
const valid = (v) => String(v ?? '').trim() !== '' && Number.isFinite(num(v)) && num(v) >= 0

export default function Decisions({ company }) {
  const { t } = useI18n()
  return (
    <>
      <section className="tarjeta ancho">
        <div className="escandallo-cabecera">
          <div>
            <h2>{t('dec.title')}</h2>
            <p className="ayuda">{t('dec.intro')}</p>
          </div>
          <span className="insignia solo-analisis">{t('dec.analyticBadge')}</span>
        </div>
        <ul className="tres-costes">
          {['differential', 'opportunity', 'sunk'].map((k) => (
            <li key={k} className={`coste-${k}`}><strong>{t(`dec.three.${k}.name`)}</strong> {t(`dec.three.${k}.text`)}</li>))}
        </ul>
        <nav className="indice-decisiones" aria-label={t('dec.index')}>
          {DECISIONS.map((d, i) => <a key={d.kind} href={`#dec-${d.kind}`} onClick={(e) => { e.preventDefault(); document.getElementById(`dec-${d.kind}`)?.scrollIntoView({ behavior: 'smooth' }) }}>{i + 1}. {t(`dec.${d.kind}.short`)}</a>)}
        </nav>
      </section>
      {DECISIONS.map((d, i) => <DecisionCard key={d.kind} n={i + 1} decision={d} company={company} />)}
    </>
  )
}

// Una tarjeta: pide el cálculo al abrir (con los datos del caso) y cada vez que cambian los parámetros
function DecisionCard({ n, decision, company }) {
  const { t, language } = useI18n()
  const [params, setParams] = useState(null)        // lo que se ve en los controles (texto)
  const [data, setData] = useState(null)            // la última respuesta de SQL
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const timer = useRef(null)
  const seq = useRef(0)

  const ask = (p) => {
    const my = ++seq.current
    supabase.rpc(decision.rpc, { p_company: company.id, p: p ?? {} }).then(({ data: d, error: e }) => {
      if (my !== seq.current) return
      setBusy(false)
      if (e) return setError(e.code === 'PGRST202' || e.code === '42883' ? 'dbMissing' : e.message)
      setError('')
      setData(d)
      setParams((cur) => cur ?? toText(d.params))
    })
  }
  useEffect(() => { ask({}); return () => clearTimeout(timer.current) }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps

  const change = (next) => {
    setParams(next)
    clearTimeout(timer.current)
    const p = toParams(next)
    if (!p) return
    setBusy(true)
    timer.current = setTimeout(() => ask(p), 300)
  }
  const backToCase = () => { clearTimeout(timer.current); const p = toText(data.case_params); setParams(p); setBusy(true); ask(toParams(p)) }

  const head = (
    <header className="decision-cabecera">
      <h3><span className="decision-n">{n}</span> {t(`dec.${decision.kind}.title`)}</h3>
      <span className="decision-caso">{t(`dec.case.${decision.business}`)}</span>
    </header>
  )
  if (error === 'dbMissing') return <section className="tarjeta ancho decision" id={`dec-${decision.kind}`}>{head}<p>{t('dec.dbMissing')}</p></section>
  if (!data || !params) return <section className="tarjeta ancho decision" id={`dec-${decision.kind}`}>{head}{error ? <ErrorBox error={error} company={company} /> : <Loading />}</section>

  const changed = changedParams(toParams(params) ?? {}, data.case_params)
  const m = (v) => money(v, language)
  return (
    <section className="tarjeta ancho decision" id={`dec-${decision.kind}`} aria-busy={busy}>
      {head}
      <Hook data={data} />
      <div className="decision-cuerpo">
        <Controls kind={decision.kind} params={params} change={change} changed={changed} backToCase={backToCase} />
        <div className="decision-resultado">
          {error && <ErrorBox error={error} company={company} />}
          <p className="decision-recomienda" role="status"><strong>{recommendation(data, t, m)}</strong></p>
          <Bars data={data} />
          <ThreeColumns data={data} />
          {decision.kind === 'scarce_resource' && <ScarcePlans data={data} />}
        </div>
      </div>
      {decision.kind === 'min_price' && <p className="nota-fuente">ⓘ {t('dec.min_price.shortTerm')}</p>}
      {decision.kind === 'scarce_resource' && <p className="nota-fuente">ⓘ {t('dec.scarce_resource.limit')}</p>}
      {['drop_line', 'make_or_buy'].includes(decision.kind) && <p className="nota-fuente">ⓘ {t('dec.capacityNote')}</p>}
      {data.food_chain && <p className="aviso-texto aviso-alimentos">⚠ {t('dec.foodChain')}</p>}
    </section>
  )
}

// Los parámetros como texto (para los controles) y de vuelta como números (null si alguno no vale)
function toText(p) {
  const out = {}
  for (const [k, v] of Object.entries(p ?? {})) {
    if (k === 'case' || k === 'product') continue
    if (k === 'products') out.products = v.map((x) => Object.fromEntries(Object.entries(x).map(([a, b]) => [a, a === 'code' ? b : String(b)])))
    else out[k] = typeof v === 'boolean' ? v : String(v)
  }
  return out
}
function toParams(p) {
  const out = {}
  for (const [k, v] of Object.entries(p ?? {})) {
    if (k === 'products') {
      const list = v.map((x) => ({ code: x.code, ...Object.fromEntries(PRODUCT_FIELDS.map((f) => [f, num(x[f])])) }))
      if (v.some((x) => PRODUCT_FIELDS.some((f) => !valid(x[f])))) return null
      out.products = list
    } else if (typeof v === 'boolean') out[k] = v
    else { if (!valid(v)) return null; out[k] = num(v) }
  }
  return out
}

// La frase-gancho (§1) con las cifras de la simulación
function Hook({ data }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language)
  const k = data.kind
  let text = ''
  if (k === 'special_order') text = t('dec.special_order.hook').replace('{a}', m(data.full_cost_gain)).replace('{b}', m(data.result))
  if (k === 'min_price') text = t(`dec.min_price.hook.${data.recommendation}`).replace('{a}', m(data.min_price))
  if (k === 'scarce_resource') text = t('dec.scarce_resource.hook').replace('{a}', m(data.difference))
  if (k === 'drop_line') text = t(`dec.drop_line.hook.${data.recommendation === 'keep' ? 'keep' : 'other'}`).replace('{a}', m(Math.abs(data.result)))
  if (k === 'make_or_buy') text = t(`dec.make_or_buy.hook.${data.recommendation === 'make' ? 'make' : 'other'}`).replace('{a}', m(Math.abs(data.result)))
  return <p className="leccion">{text}</p>
}

// La recomendación en una frase
function recommendation(data, t, m) {
  const tpl = t(`dec.rec.${data.recommendation}`)
  const v = data.kind === 'min_price' ? data.min_price : Math.abs(Number(data.result) || 0)
  return tpl.replace('{a}', m(v)).replace('{o}', m(data.opportunity ?? 0))
}

// Los controles del simulador y el botón «volver al caso»
function Controls({ kind, params, change, changed, backToCase }) {
  const { t } = useI18n()
  const set = (k, v) => change({ ...params, [k]: v })
  const setProduct = (i, f, v) => change({ ...params, products: params.products.map((x, j) => (j === i ? { ...x, [f]: v } : x)) })
  return (
    <form className="decision-controles" onSubmit={(e) => e.preventDefault()}>
      <h4>{t('dec.params')}</h4>
      <div className="decision-campos">
        {FIELDS[kind].map((f) => (
          <label key={f} className={changed.includes(f) ? 'cambiado' : ''}>
            <span>{t(`dec.field.${f}`)}</span>
            <input type="number" inputMode="decimal" min="0" step="any" value={params[f] ?? ''} aria-invalid={!valid(params[f])}
              onChange={(e) => set(f, e.target.value)} />
          </label>))}
        {(kind === 'special_order' || kind === 'min_price') && (
          <label className={`casilla ${changed.includes('labour_avoidable') ? 'cambiado' : ''}`}>
            <input type="checkbox" checked={!!params.labour_avoidable} onChange={(e) => set('labour_avoidable', e.target.checked)} />
            <span>{t('dec.field.labour_avoidable')}</span>
          </label>)}
      </div>
      {kind === 'scarce_resource' && (
        <div className="tabla-ancha">
          <table className="tabla-costes decision-productos">
            <thead><tr><th aria-label={t('dec.col.product')} />{PRODUCT_FIELDS.map((f) => <th key={f} className="num">{t(`dec.field.p_${f}`)}</th>)}</tr></thead>
            <tbody>
              {params.products.map((x, i) => (
                <tr key={x.code} className={changed.includes('products') ? 'cambiado' : ''}>
                  <td title={t(`dec.product.${x.code}`)}><span className="codigo">{x.code}</span></td>
                  {PRODUCT_FIELDS.map((f) => (
                    <td key={f} className="num"><input type="number" inputMode="decimal" min="0" step="any" value={x[f]} aria-invalid={!valid(x[f])}
                      aria-label={`${t(`dec.field.p_${f}`)} ${x.code}`} onChange={(e) => setProduct(i, f, e.target.value)} /></td>))}
                </tr>))}
            </tbody>
          </table>
          <p className="ayuda">{params.products.map((x) => `${x.code} ${t(`dec.product.${x.code}`).toLowerCase()}`).join(' · ')}</p>
        </div>)}
      <div className="decision-volver">
        <button type="button" className="secundario" onClick={backToCase} disabled={!changed.length}>↺ {t('dec.backToCase')}</button>
        <span className="ayuda">{changed.length ? t('dec.changed').replace('{n}', changed.length) : t('dec.caseData')}</span>
      </div>
    </form>
  )
}

// El nombre de una línea, con sus cantidades
function lineLabel(l, t, language) {
  const q = (v) => new Intl.NumberFormat(language === 'en' ? 'en-GB' : 'es-ES', { maximumFractionDigits: 3 }).format(Number(v) || 0)
  return t(`dec.line.${l.key}`)
    .replace('{h}', q(l.hours)).replace('{r}', q(l.rate)).replace('{b}', q(l.boxes)).replace('{m}', q(l.margin))
    .replace('{p}', q(l.price)).replace('{c}', q(l.cost)).replace('{prod}', l.product ? t(`dec.product.${l.product}`) : '')
}

// La tabla de tres columnas (§2.1): diferencial, oportunidad y «no cuenta» con su motivo
function ThreeColumns({ data }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language)
  const sign = (v) => `${Number(v) > 0 ? '+' : Number(v) < 0 ? '−' : ''}${m(Math.abs(Number(v) || 0))}`
  const lines = data.lines ?? []
  const tt = data.totals ?? {}
  const cell = (l, col) => {
    if (l.column !== col) return <td className="num vacia" />
    if (col === 'excluded') return <td className="num no-cuenta">{Number(l.amount) ? `(${m(l.amount)})` : '—'}</td>
    return <td className={`num ${Number(l.amount) < 0 ? 'en-contra' : Number(l.amount) > 0 ? 'a-favor' : ''}`}>{sign(l.amount)}</td>
  }
  return (
    <div className="tabla-ancha">
      <table className="tabla-costes tabla-decision">
        <caption className="ayuda">{t(`dec.${data.kind}.question`)}</caption>
        <thead><tr>
          <th>{t('dec.col.concept')}</th><th className="num">{t('dec.col.differential')}</th>
          <th className="num">{t('dec.col.opportunity')}</th><th className="num">{t('dec.col.excluded')}</th>
        </tr></thead>
        <tbody>
          {lines.map((l, i) => (
            <tr key={`${l.key}-${l.product ?? i}`} className={l.column === 'excluded' ? 'linea-no-cuenta' : ''}>
              <td>{lineLabel(l, t, language)}{l.reason && <small className="motivo">{t(`dec.reason.${l.reason}`)}</small>}</td>
              {cell(l, 'differential')}{cell(l, 'opportunity')}{cell(l, 'excluded')}
            </tr>))}
        </tbody>
        <tfoot>
          <tr className="subtotal"><td>{t('dec.col.totals')}</td><td className="num">{sign(tt.differential)}</td><td className="num">{sign(tt.opportunity)}</td><td className="num no-cuenta">{Number(tt.excluded) ? `(${m(tt.excluded)})` : '—'}</td></tr>
          <tr className="total"><td colSpan={3}>{t(`dec.${data.kind}.total`)}</td>
            <td className={`num ${data.kind === 'min_price' ? '' : Number(tt.result) < 0 ? 'en-contra' : 'a-favor'}`}>{data.kind === 'min_price' ? m(data.min_price) : sign(tt.result)}</td></tr>
        </tfoot>
      </table>
    </div>
  )
}

// La barra de ganar o perder: cada línea que cuenta y el resultado, desde el cero (verde a la derecha si se gana, rojo
// a la izquierda si se pierde; el signo y la palabra van siempre escritos: el color nunca va solo)
function Bars({ data }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language)
  const rows = (data.lines ?? []).filter((l) => l.column !== 'excluded' && Number(l.amount) !== 0)
    .map((l) => ({ key: `${l.key}-${l.product ?? ''}`, label: lineLabel(l, t, language), value: Number(l.amount) }))
  const result = data.kind === 'min_price' ? -Number(data.min_price) : Number(data.totals?.result)
  rows.push({ key: 'result', label: t(`dec.${data.kind}.total`), value: result, total: true })
  if (data.kind === 'special_order') rows.push({ key: 'full', label: t('dec.special_order.fullCost'), value: Number(data.full_cost_gain), seemed: true })
  const scale = Math.max(...rows.map((r) => Math.abs(r.value)), 1)
  const word = (r) => (data.kind === 'min_price' && r.total ? t('dec.bar.min') : r.value > 0 ? t('dec.bar.gain') : r.value < 0 ? t('dec.bar.lose') : t('dec.bar.zero'))
  return (
    <figure className="barras-decision">
      <figcaption className="ayuda">{t('dec.bar.caption')}</figcaption>
      <ul>
        {rows.map((r) => (
          <li key={r.key} className={`${r.total ? 'total' : ''} ${r.seemed ? 'parecia' : ''}`}>
            <span className="decision-etiqueta">{r.label}</span>
            <span className="pista" aria-hidden="true">
              <span className="mitad izquierda">{r.value < 0 && <span className="barra pierde" style={{ width: `${barWidth(r.value, scale)}%` }} />}</span>
              <span className="mitad derecha">{r.value > 0 && <span className={`barra gana ${r.seemed ? 'parecia' : ''}`} style={{ width: `${barWidth(r.value, scale)}%` }} />}</span>
            </span>
            <span className={`valor ${r.value < 0 ? 'en-contra' : r.value > 0 ? 'a-favor' : ''}`}>{word(r)} {m(Math.abs(r.value))}</span>
          </li>))}
      </ul>
    </figure>
  )
}

// Recurso escaso: margen por hora y los dos planes, uno al lado del otro (AF-78)
function ScarcePlans({ data }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language)
  const q = (v, d = 2) => new Intl.NumberFormat(language === 'en' ? 'en-GB' : 'es-ES', { maximumFractionDigits: d }).format(Number(v) || 0)
  const ps = data.products ?? []
  const h = data.by_hour, b = data.by_box
  return (
    <div className="tabla-ancha">
      <table className="tabla-costes tabla-decision tabla-escaso">
        <caption className="ayuda">{t('dec.scarce_resource.plans')}</caption>
        <thead><tr>
          <th>{t('dec.col.product')}</th><th className="num">{t('dec.col.marginBox')}</th><th className="num">{t('dec.col.hoursBox')}</th>
          <th className="num resalta">{t('dec.col.marginHour')}</th><th className="num">{t('dec.col.demand')}</th>
          <th className="num resalta">{t('dec.col.byHour')}</th><th className="num">{t('dec.col.byBox')}</th>
        </tr></thead>
        <tbody>
          {ps.map((x) => (
            <tr key={x.code}>
              <td><span className="codigo">{x.code}</span> {t(`dec.product.${x.code}`)}</td>
              <td className="num">{q(x.margin, 3)}</td><td className="num">{q(x.hours_per_box, 4)}</td>
              <td className="num resalta"><strong>{x.margin_per_hour == null ? '—' : m(x.margin_per_hour)}</strong></td>
              <td className="num">{q(x.demand, 0)}</td>
              <td className={`num resalta ${h.boxes[x.code] !== b.boxes[x.code] ? 'cambia' : ''}`}>{q(h.boxes[x.code], 0)}</td>
              <td className={`num ${h.boxes[x.code] !== b.boxes[x.code] ? 'cambia' : ''}`}>{q(b.boxes[x.code], 0)}</td>
            </tr>))}
        </tbody>
        <tfoot>
          <tr className="subtotal"><td colSpan={5}>{t('dec.col.order')}</td><td className="num resalta">{h.order.join(' · ')}</td><td className="num">{b.order.join(' · ')}</td></tr>
          <tr><td colSpan={5}>{t('dec.col.hoursUsed').replace('{h}', q(data.params?.hours, 2))}</td><td className="num resalta">{q(h.hours)}</td><td className="num">{q(b.hours)}</td></tr>
          <tr className="total"><td colSpan={5}>{t('dec.col.marginTotal')}</td><td className="num resalta">{m(h.margin)}</td><td className="num">{m(b.margin)}</td></tr>
        </tfoot>
      </table>
    </div>
  )
}
