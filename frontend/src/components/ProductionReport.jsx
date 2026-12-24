import { useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { monthLabel } from '../costs'
import { useNotice } from '../notice'
import { companyPath } from '../router'
import { supabase } from '../supabase'
import { canWriteIn, useRpc } from '../retailKit'
import { qty, reportForm, reportPayload, reportTotals, toNumber } from '../daily'
import { Confirm } from './Retail'
import { Broken, Label, Setup } from './Today'
import Link from './Link'
import Loading from './Loading'

// v0.99.0 · «PARTE DIARIO» de la fábrica (ADR 0110): cajas, horas y kilos de cada producto, y los demás costes del día. No crea
// asientos: es la fuente rápida de «Hoy»; la contabilidad sigue saliendo del parte mensual de costes, las nóminas y el almacén.
// Al pie se comprueba que las dos cosas dicen lo mismo. Los otros negocios ya recogen sus datos en sus pantallas.
const SOURCES = { retail: ['retail_cash', 'retail_count'], online: ['retail_cash', 'online_returns'], hotel: ['hotel_stays', 'retail_cash', 'retail_count'], services: ['timesheets', 'payments'], construction: ['contracts'] }
const nameOf = (x, language) => (language === 'en' && x.name_en ? x.name_en : x.name)

export default function ProductionReport({ company, readOnly }) {
  const { t } = useI18n()
  const [round, setRound] = useState(0)
  const { data, error, loaded } = useRpc('flash_status', { p_company: company.id }, [company.id, round])
  if (!loaded) return <Loading />
  if (error) return <Broken title={t('dd.report.title')} error={error} company={company} />
  if (data.engine !== 'factory') return (
    <section className="tarjeta ancho">
      <h2>{t('dd.report.title')}</h2>
      <p>{t(`dd.report.other.${data.engine}`)}</p>
      <ul className="parte-fuentes">{SOURCES[data.engine].map((s) => <li key={s}><Link to={companyPath(company.id, s)}>{t(`nav.${s}.label`)}</Link></li>)}</ul>
    </section>)
  if (data.can_setup) return <Setup company={company} loading={data.loading} onDone={() => setRound((n) => n + 1)} />
  return <Reports company={company} canWrite={canWriteIn(company, readOnly)} start={data.default_date} />
}

function Reports({ company, canWrite, start }) {
  const { t, language } = useI18n()
  const [date, setDate] = useState(start)
  const [round, setRound] = useState(0)
  const [y, m] = date.split('-').map(Number)
  const args = { p_company: company.id, p_year: y, p_month: m }
  const { data, error, loaded } = useRpc('production_reports_month', args, [company.id, y, m, round])
  const check = useRpc('production_reports_check', args, [company.id, y, m, round])
  if (!loaded || (data && (data.year !== y || data.month !== m))) return <Loading />
  if (error) return <Broken title={t('dd.report.title')} error={error} company={company} />
  // al guardar, el formulario se rehace cuando llegan los datos nuevos, no antes
  const saved = JSON.stringify([data.reports, data.costs])
  const totals = reportTotals(data), done = new Set(data.reports.map((r) => r.date))
  return (
    <>
      <section className="tarjeta ancho parte-diario">
        <h2>{t('dd.report.title')}</h2>
        <p className="ayuda">{t('dd.report.help')}</p>
        <Label />
        <div className="fila dia-elegido no-imprimir"><label>{t('dd.report.day')}<input type="date" value={date} onChange={(e) => e.target.value && setDate(e.target.value)} /></label></div>
        <p>{t('dd.report.monthLine').replace('{m}', monthLabel(y, m, language)).replace('{n}', totals.days).replace('{h}', qty(totals.hours, language))}</p>
        <div className="parte-dias" role="group" aria-label={t('dd.report.days')}>
          {data.days.map((d) => {
            const has = done.has(d.day), off = Number(d.weight) === 0
            return (
              <button key={d.day} type="button" aria-pressed={d.day === date} className={`${has ? 'hecho' : off ? 'cerrado' : ''}${d.day === date ? ' activa' : ''}`} onClick={() => setDate(d.day)}
                title={`${shortDate(d.day)}: ${t(has ? 'dd.report.has' : off ? 'dd.report.off' : 'dd.report.empty')}${d.note ? ` (${d.note})` : ''}`}>
                {Number(d.day.slice(8))}<span aria-hidden="true">{has ? '✓' : off ? '–' : '·'}</span></button>)
          })}
        </div>
      </section>
      {data.plan.some((x) => x.kind === 'product')
        ? <Day key={`${date}/${round}/${saved}`} company={company} month={data} date={date} canWrite={canWrite} onDone={() => setRound((n) => n + 1)} />
        : <section className="tarjeta ancho"><p>{t('dd.noPlan').replace('{m}', monthLabel(y, m, language))}</p><p>{t('dd.noPlanFactory')} <Link to={companyPath(company.id, 'cost_budget')}>{t('dd.goBudget')}</Link></p></section>}
      {check.data?.has_reports && <Check data={check.data} />}
    </>
  )
}

function Day({ company, month, date, canWrite, onDone }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [form, setForm] = useState(() => reportForm(month, date))
  const [committed, setCommitted] = useState({ concept: '', amount: '', date: '' })
  const [confirming, setConfirming] = useState(null)
  const [busy, setBusy] = useState(false)
  const day = month.days.find((d) => d.day === date), off = Number(day?.weight) === 0
  const payload = reportPayload(company.id, form, committed)
  const setProduct = (i, part) => setForm((f) => ({ ...f, products: f.products.map((p, j) => (j === i ? { ...p, ...part } : p)) }))
  const setMaterial = (i, k, part) => setProduct(i, { materials: form.products[i].materials.map((x, j) => (j === k ? { ...x, ...part } : x)) })
  const later = month.costs.filter((c) => c.date > date)
  const field = (label, value, set, unit) => (
    <label key={label}>{label}
      <input inputMode="decimal" className={Number.isNaN(toNumber(value)) ? 'invalido' : ''} aria-invalid={Number.isNaN(toNumber(value))} value={value} disabled={!canWrite} onChange={(e) => set(e.target.value)} />{unit && <small>{unit}</small>}
    </label>)
  async function send(fn, args, key) {
    setBusy(true)
    const { data, error } = await supabase.rpc(fn, args)
    setBusy(false); setConfirming(null)
    if (error) return notice.error(error, { company })
    notice.success({ title: t(`dd.report.${key}`).replace('{d}', shortDate(date)), lines: [...(data.warnings ?? []).map((w) => t(`dd.report.warning.${w}`)), t('dd.noEntries')] })
    onDone()
  }
  const boxes = form.products.reduce((a, p) => a + (toNumber(p.boxes) || 0), 0), hours = form.products.reduce((a, p) => a + (toNumber(p.hours) || 0), 0)
  return (
    <section className="tarjeta ancho parte-dia">
      <h2>{t(form.saved ? 'dd.report.saved' : 'dd.report.new').replace('{d}', shortDate(date))}</h2>
      {off && <p className="aviso-suave">{t('dd.report.offHelp')}{day.note ? ` ${day.note}.` : ''}</p>}
      {form.products.map((p, i) => (
        <fieldset key={p.id}>
          <legend>{nameOf(p, language)}</legend>
          <div className="parte-campos">
            {field(t('dd.report.boxes'), p.boxes, (v) => setProduct(i, { boxes: v }))}
            {field(t('dd.report.hours'), p.hours, (v) => setProduct(i, { hours: v }))}
            {field(t('dd.report.hourCost'), p.hour_cost, (v) => setProduct(i, { hour_cost: v }))}
            {field(t('dd.report.salePrice'), p.sale_price, (v) => setProduct(i, { sale_price: v }))}
            {p.materials.map((x, k) => [
              field(t('dd.report.kg').replace('{l}', x.concept), x.kg, (v) => setMaterial(i, k, { kg: v })),
              field(t('dd.report.kgPrice').replace('{l}', x.concept), x.price, (v) => setMaterial(i, k, { price: v })),
            ])}
          </div>
        </fieldset>))}
      <fieldset>
        <legend>{t('dd.report.costs')}</legend>
        <div className="parte-campos">
          {form.costs.map((c, i) => field(c.concept, c.amount, (v) => setForm((f) => ({ ...f, costs: f.costs.map((x, j) => (j === i ? { ...x, amount: v } : x)) }))))}
        </div>
        <p className="ayuda">{t('dd.report.committedHelp')}{later.length > 0 && ` ${t('dd.report.committedNow')} ${later.map((c) => `${c.concept}, ${money(c.amount, language)} € (${shortDate(c.date)})`).join(' · ')}.`}</p>
        {canWrite && <div className="parte-campos">
          <label>{t('dd.report.committed')}
            <select value={committed.concept} onChange={(e) => setCommitted((c) => ({ ...c, concept: e.target.value }))}><option value="">{t('dd.report.nothing')}</option>{form.costs.map((c) => <option key={c.concept}>{c.concept}</option>)}</select></label>
          {committed.concept && field(t('dd.report.amount'), committed.amount, (v) => setCommitted((c) => ({ ...c, amount: v })))}
          {committed.concept && <label>{t('dd.report.when')}<input type="date" min={date} value={committed.date} onChange={(e) => setCommitted((c) => ({ ...c, date: e.target.value }))} /></label>}
        </div>}
      </fieldset>
      {canWrite && confirming === null && (
        <div className="fila">
          <button type="button" className="boton-corto" disabled={!payload || busy || boxes + hours === 0 || (committed.concept !== '' && !(committed.date > date))} onClick={() => setConfirming('save')}>{t('dd.report.save')}</button>
          {form.saved && <button type="button" className="secundario boton-corto" onClick={() => setConfirming('delete')}>{t('dd.report.delete')}</button>}
        </div>)}
      {confirming === 'save' && <Confirm busy={busy} label={t('dd.report.save')} onCancel={() => setConfirming(null)} onOk={() => send('save_production_report', { p: payload }, 'savedOk')}
        text={t(form.saved ? 'dd.report.replaceConfirm' : 'dd.report.saveConfirm').replace('{d}', shortDate(date)).replace('{b}', qty(boxes, language)).replace('{h}', qty(hours, language))} />}
      {confirming === 'delete' && <Confirm busy={busy} label={t('dd.report.delete')} text={t('dd.report.deleteConfirm').replace('{d}', shortDate(date))} onCancel={() => setConfirming(null)}
        onOk={() => send('delete_production_report', { p_company: company.id, p_date: date }, 'deletedOk')} />}
    </section>
  )
}

// ¿Dicen lo mismo los partes del mes y el resto del ERP?
function Check({ data }) {
  const { t, language } = useI18n()
  return (
    <section className="tarjeta ancho">
      <h2>{t('dd.check.title')}</h2>
      <p className="ayuda">{t('dd.check.help')}</p>
      <div className="tabla-ancha">
        <table className="tabla">
          <thead><tr><th>{t('dd.check.what')}</th><th className="num">{t('dd.check.report')}</th><th className="num">{t('dd.check.erp')}</th><th className="num">{t('dd.check.difference')}</th><th>{t('dd.check.status')}</th></tr></thead>
          <tbody>{data.rows.map((r) => (
            <tr key={`${r.kind}/${r.label}`}><td>{t(`dd.check.${r.kind}`).replace('{l}', (language === 'en' && r.label_en) || r.label || '')}</td><td className="num">{qty(r.report, language)}</td><td className="num">{qty(r.erp, language)}</td><td className="num">{qty(r.difference, language)}</td>
              <td className={`parte-estado ${r.status}`}>{t(`dd.check.is.${r.status}`)}</td></tr>))}</tbody>
        </table>
      </div>
    </section>
  )
}
