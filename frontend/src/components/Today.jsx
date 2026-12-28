import { useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { monthLabel } from '../costs'
import { useNotice } from '../notice'
import { companyPath } from '../router'
import { supabase } from '../supabase'
import { routePeriod } from '../reportPeriod'
import { useAiTopic } from '../aiContext'
import { canWriteIn, pctText, useRpc } from '../retailKit'
import { addDay, metricName, qty } from '../daily'
import { Confirm, Failure, Figure } from './Retail'
import Capacity from './Capacity'
import Cascade from './Cascade'
import Link from './Link'
import Loading from './Loading'

// v0.99.0 · «HOY» (ADR 0110): el flash del día con los datos hasta ayer. Arriba, el margen previsto; debajo, cada cosa que se
// mide, primero lo rojo y lo ámbar, con el ritmo que llevas y el que hace falta. Al pulsar una se abre su cascada. Todo lo
// calcula SQL (erp.daily_flash, erp.flash_cascade y erp.flash_margin_forecast, 0138). Es gestión: no crea asientos.
const ICON = { red: '▲', amber: '◆', green: '●', none: '○' }

export default function Today({ company, readOnly, date: asked }) {   // v1.14.0: today/<día>
  const { t } = useI18n()
  const [round, setRound] = useState(0)
  const [date, setDate] = useState(() => routePeriod([asked]).date || null)
  const { data, error, loaded } = useRpc('flash_status', { p_company: company.id }, [company.id, round])
  if (!loaded) return <Loading />
  if (error) return <Broken title={t('dd.title')} error={error} company={company} />
  if (data.can_setup) return <Setup company={company} loading={data.loading} onDone={() => setRound((n) => n + 1)} />
  return <Flash key={date ?? data.default_date} company={company} readOnly={readOnly} date={date ?? data.default_date} engine={data.engine} onDate={setDate} />
}

// Un caso cargado antes de esta versión: le falta su plan. Se prepara con un botón y su confirmación
export function Setup({ company, loading, onDone }) {
  const { t } = useI18n()
  const notice = useNotice()
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  async function run() {
    setBusy(true)
    const { error } = await supabase.rpc('flash_case_setup', { p_company: company.id })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('dd.setupDone'), lines: [t('dd.noEntries')] })
    onDone()
  }
  return (
    <section className="tarjeta ancho">
      <h2>{t('dd.title')}</h2>
      <p>{t(loading ? 'dd.setupLoading' : 'dd.setupHelp')}</p>
      {!loading && (confirming
        ? <Confirm busy={busy} label={t('dd.setup')} text={t('dd.setupConfirm')} onCancel={() => setConfirming(false)} onOk={run} />
        : <div className="fila"><button type="button" className="boton-corto" onClick={() => setConfirming(true)}>{t('dd.setup')}</button></div>)}
    </section>
  )
}

export function Broken({ title, error, company }) {
  const { t } = useI18n()
  if (error === 'dbMissing') return <section className="tarjeta ancho"><h2>{title}</h2><p>{t('dd.dbMissing')}</p></section>
  return <Failure title={title} error={error} company={company} />
}

export function Label() {
  const { t } = useI18n()
  return <p className="etiqueta-gestion">{t('dd.label')}</p>
}

function Flash({ company, readOnly, date, engine, onDate }) {
  const { t, language } = useI18n()
  const [open, setOpen] = useState(null)
  useAiTopic({ kind: 'screen', year: Number(date.slice(0, 4)), date })
  const flash = useRpc('daily_flash', { p_company: company.id, p_date: date }, [company.id, date])
  const margin = useRpc('flash_margin_forecast', { p_company: company.id, p_date: date }, [company.id, date])
  const cascade = useRpc('flash_cascade', { p_company: company.id, p_date: date }, [company.id, date])
  const f = flash.data, days = f?.days
  const picker = (
    <div className="fila dia-elegido no-imprimir">
      <button type="button" className="secundario" aria-label={t('dd.previous')} onClick={() => onDate(addDay(date, -1))}>‹</button>
      <label>{t('dd.date')}<input type="date" value={date} onChange={(e) => e.target.value && onDate(e.target.value)} /></label>
      <button type="button" className="secundario" aria-label={t('dd.next')} onClick={() => onDate(addDay(date, 1))}>›</button>
    </div>)
  if (!flash.loaded || !margin.loaded) return <><section className="tarjeta ancho"><h2>{t('dd.title')}</h2>{picker}</section><Loading /></>
  if (/^There is no plan for/.test(flash.error)) return (
    <section className="tarjeta ancho">
      <h2>{t('dd.title')}</h2>{picker}
      <p>{t('dd.noPlan').replace('{m}', monthLabel(...addDay(date, -1).split('-').map(Number).slice(0, 2), language))}</p>
      <p>{t(engine === 'factory' ? 'dd.noPlanFactory' : 'dd.noPlanEngine')} <Link to={companyPath(company.id, 'cost_budget')}>{t('dd.goBudget')}</Link></p>
    </section>)
  if (flash.error || margin.error) return <Broken title={t('dd.title')} error={flash.error || margin.error} company={company} />
  const [y, m] = f.month.split('-').map(Number)
  const weighted = Number(days.elapsed) !== days.done || Number(days.remaining) !== days.left
  const gap = Number(margin.data.gap)
  const row = open && f.metrics.find((x) => x.metric === open.metric && x.item === open.item)
  const causes = row && cascade.data?.metrics.find((x) => x.metric === row.metric && x.item === row.item)
  return (
    <>
      <section className="tarjeta ancho hoy">
        <div className="escandallo-cabecera">
          <div>
            <h2>{t('dd.titleDate').replace('{d}', shortDate(f.date))}</h2>
            <p className="ayuda">{t('dd.dataTo').replace('{d}', shortDate(f.data_date))} {t('dd.days').replace('{a}', days.done).replace('{b}', days.left).replace('{m}', monthLabel(y, m, language))}
              {weighted && ` ${t('dd.weighted').replace('{a}', qty(days.elapsed, language)).replace('{b}', qty(days.remaining, language))}`}</p>
          </div>
          {picker}
        </div>
        <Label />
        <div className="comercio-cifras">
          <Figure label={t('dd.marginForecast')} value={`${money(margin.data.forecast, language)} €`} help={t('dd.marginForecastHelp')} />
          <Figure label={t('dd.marginPlan')} value={`${money(margin.data.plan, language)} €`} />
          <Figure label={t('dd.marginGap')} value={`${gap > 0 ? '+' : gap < 0 ? '−' : ''}${money(Math.abs(gap), language)} €`} tone={gap < 0 ? 'mal' : ''} help={t(gap < 0 ? 'dd.gapLess' : gap > 0 ? 'dd.gapMore' : 'dd.gapNone')} />
        </div>
        <ul className="semaforo-resumen">{['red', 'amber', 'green', 'none'].filter((k) => f.lights[k] > 0).map((k) => (
          <li key={k} className={`semaforo ${k}`}><span aria-hidden="true">{ICON[k]}</span> {f.lights[k]} {t(`dd.light.${k}`)}</li>))}</ul>
      </section>
      {['factory', 'services', 'hotel'].includes(engine) && <Capacity key={date} company={company} readOnly={readOnly} date={date} />}
      <section className="tarjeta ancho">
        <h2>{t('dd.metricsTitle')}</h2>
        <p className="ayuda">{t('dd.metricsHelp')}</p>
        <div className="hoy-tarjetas">
          {f.metrics.map((x) => {
            const isOpen = open?.metric === x.metric && open?.item === x.item
            return (
              <Metric key={`${x.metric}/${x.item}`} x={x} today={f.date} open={isOpen} onOpen={() => setOpen(isOpen ? null : { metric: x.metric, item: x.item })}
                recipes={engine === 'hotel' && x.metric === 'food_cost' ? companyPath(company.id, `recipes/${f.month.slice(0, 7)}`) : null}>
                {isOpen && causes && <Cascade metric={causes} title={metricName(x, t, language)} id="cascada-hoy" />}
              </Metric>)
          })}
        </div>
      </section>
      <Margin data={margin.data} />
      {['hotel', 'retail'].includes(engine) && <p className="no-imprimir"><Link to={companyPath(company.id, `daily_close/${f.data_date}`)}>{t('cd.goClose').replace('{d}', shortDate(f.data_date))}</Link>{engine === 'hotel' && <> · <Link to={companyPath(company.id, 'bookings')}>{t('bk.go')}</Link></>}</p>}
      {engine === 'factory' && canWriteIn(company, readOnly) && <p className="no-imprimir"><Link to={companyPath(company.id, 'production_report')}>{t('dd.goReport')}</Link></p>}
    </>
  )
}

const withUnit = (v, unit, t, language) => (unit === 'pct' ? pctText(v, language) : `${unit.startsWith('eur') ? money(v, language) : qty(v, language)} ${t(`dd.unit.${unit}`)}`)

// Una cosa que se mide: su semáforo, cuánto llevas del plan hasta ayer, el ritmo y las dos previsiones
function Metric({ x, today, open, onOpen, recipes, children }) {
  const { t, language } = useI18n()
  const v = (n) => (n == null ? '—' : withUnit(n, x.unit, t, language))
  const p = x.pace, ratio = x.ratio == null ? null : Number(x.ratio), cost = x.direction === 'down'
  const say = x.actual == null ? 'dd.say.none' : x.mode === 'month' ? 'dd.say.month' : x.mode === 'level' ? (Number(x.plan) === 0 ? 'dd.say.zero' : 'dd.say.level')
    : cost ? 'dd.say.cost' : p.needed == null ? 'dd.say.closed' : Number(p.needed) > Number(p.pace) ? 'dd.say.behind' : 'dd.say.ahead'
  const text = t(say).replace('{done}', v(x.actual)).replace('{plan}', v(x.plan)).replace('{toDate}', v(p?.to_date)).replace('{pace}', v(p?.pace)).replace('{needed}', v(p?.needed))
  const facts = x.mode === 'flow' && x.actual != null
    ? [['toDate', p.to_date], ['done', x.actual], ['pace', p.pace], ...(cost ? [] : [['needed', p.needed]]), ['atPace', p.at_pace], ['atPlan', p.at_plan], ['plan', x.plan]]
    : [['plan', x.plan], [x.mode === 'month' ? 'committed' : 'real', x.actual]]
  const name = metricName(x, t, language)
  return (
    <article className={`hoy-tarjeta ${x.light}${open ? ' abierta' : ''}`}>
      <header>
        <h3>{name}</h3>
        <span className={`semaforo ${x.light}`}><span aria-hidden="true">{ICON[x.light]}</span> {t(`dd.lightOne.${x.light}`)}</span>
      </header>
      <p className="hoy-cifra">{ratio != null && Number(x.plan) !== 0 ? <><strong>{pctText(ratio, language)}</strong> <span>{t(x.mode === 'flow' ? 'dd.ofToDate' : 'dd.ofPlan')}</span></> : <strong>{v(x.actual)}</strong>}</p>
      {ratio != null && Number(x.plan) !== 0 && <Meter ratio={ratio} label={name} light={x.light} />}
      <p>{text}</p>
      {x.eur_ratio != null && <p className="ayuda">{t('dd.inEuros').replace('{r}', pctText(x.eur_ratio, language))}</p>}
      <dl className="hoy-datos">{facts.map(([k, n]) => <div key={k}><dt>{t(`dd.fact.${k}`)}</dt><dd>{v(n)}</dd></div>)}</dl>
      {x.late && <p className="aviso-suave">{t('dd.late').replace('{d}', shortDate(x.data_date)).replace('{h}', shortDate(today))}</p>}
      {x.old && !x.late && <p className="aviso-suave">{t('dd.old').replace('{d}', shortDate(x.data_date))}</p>}
      {x.metric === 'ship_unit' || !x.has_causes ? null : <button type="button" className="secundario boton-corto no-imprimir" aria-expanded={open} onClick={onOpen}>{t(open ? 'dd.hideWhy' : 'dd.why')}</button>}
      {recipes && <p className="no-imprimir"><Link to={recipes}>{t('dd.goRecipes')}</Link></p>}
      {children}
    </article>
  )
}

// El medidor: real frente al plan. La marca es el 100 %; por encima del 150 % la barra se queda llena
function Meter({ ratio, label, light }) {
  const { language } = useI18n()
  return (
    <div className={`hoy-medidor ${light}`} role="img" aria-label={`${label}: ${pctText(ratio, language)}`} title={pctText(ratio, language)}>
      <span className="lleno" style={{ width: `${Math.min(ratio, 150) / 1.5}%` }} /><span className="tope" />
    </div>
  )
}

// EL MARGEN PREVISTO, concepto a concepto
function Margin({ data }) {
  const { t, language } = useI18n()
  const m = (v) => (v == null ? '—' : money(v, language))
  const signed = (v) => `${Number(v) > 0 ? '+' : Number(v) < 0 ? '−' : ''}${money(Math.abs(v), language)}`
  const cls = (c, gap) => (Number(gap) === 0 ? '' : (Number(gap) > 0) === (c.direction === 'up') ? 'favourable' : 'unfavourable')
  const itemName = (i) => (language === 'en' && i.label_en) || i.label
  return (
    <section className="tarjeta ancho">
      <h2>{t('dd.marginTitle')}</h2>
      <p className="ayuda">{t('dd.marginHelp')}</p>
      <div className="tabla-ancha">
        <table className="tabla hoy-margen desglose">
          <thead><tr><th>{t('dd.col.concept')}</th><th className="num">{t('dd.col.plan')}</th><th className="num no-movil">{t('dd.col.actual')}</th><th className="num">{t('dd.col.forecast')}</th><th className="num">{t('dd.col.gap')}</th></tr></thead>
          <tbody>
            {data.concepts.map((c) => [
              <tr key={c.metric} className="subtotal"><th scope="row">{t(`dd.concept.${c.metric}`)}{c.basis === 'plan' && <small> · {t('dd.fromPlan')}</small>}</th>
                <td className="num">{m(c.plan)}</td><td className="num no-movil">{m(c.actual)}</td><td className="num">{m(c.forecast)}</td><td className={`num ${cls(c, c.gap)}`}>{signed(c.gap)}</td></tr>,
              ...(c.items.length > 1 ? c.items.map((i) => (
                <tr key={`${c.metric}/${i.item}`}><td className="dentro">{itemName(i)}</td><td className="num">{m(i.plan)}</td><td className="num no-movil">{m(i.actual)}</td><td className="num">{m(i.forecast)}</td><td className={`num ${cls(c, i.gap)}`}>{signed(i.gap)}</td></tr>)) : []),
            ])}
          </tbody>
          <tfoot><tr className="total"><th scope="row">{t('dd.marginRow')}</th><td className="num">{m(data.plan)}</td><td className="no-movil" /><td className="num">{m(data.forecast)}</td><td className={`num ${Number(data.gap) < 0 ? 'unfavourable' : ''}`}>{signed(data.gap)}</td></tr></tfoot>
        </table>
      </div>
      <p className="ayuda">{t('dd.marginNote')}</p>
    </section>
  )
}
