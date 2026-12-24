import { useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { monthLabel } from '../costs'
import { monthNames } from '../reportPeriod'
import { useNotice } from '../notice'
import { supabase } from '../supabase'
import { canWriteIn, useRpc } from '../retailKit'
import { metricName, monthGrid, qty, toNumber, workingDays } from '../daily'
import { Confirm } from './Retail'
import { Broken, Label } from './Today'
import Loading from './Loading'

// v0.99.0 · «CALENDARIO» (ADR 0110): qué días se trabaja y cuánto pesa cada uno. Con esos pesos se reparte el plan del mes por
// días (erp.daily_plan). Un día con peso 0 no cuenta: ni como hecho ni como día que queda. También los umbrales del semáforo.
export default function WorkCalendar({ company, readOnly }) {
  const { t } = useI18n()
  const { data, error, loaded } = useRpc('flash_status', { p_company: company.id }, [company.id])
  if (!loaded) return <Loading />
  if (error) return <Broken title={t('dd.cal.title')} error={error} company={company} />
  return <Year company={company} canWrite={canWriteIn(company, readOnly)} start={data.default_date} />
}

function Year({ company, canWrite, start }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [year, setYear] = useState(Number(start.slice(0, 4)))
  const [month, setMonth] = useState(Number(start.slice(5, 7)))
  const [round, setRound] = useState(0)
  const [day, setDay] = useState(null)
  const [confirming, setConfirming] = useState(null)
  const [busy, setBusy] = useState(false)
  const { data, error, loaded } = useRpc('calendar_year', { p_company: company.id, p_year: year }, [company.id, year, round])
  if (!loaded || (data && data.year !== year)) return <Loading />
  if (error) return <Broken title={t('dd.cal.title')} error={error} company={company} />
  const names = monthNames(language), weeks = monthGrid(data.days, year, month), choose = (m) => { setMonth(m); setDay(null) }
  async function send(fn, args, title) {
    setBusy(true)
    const { error: e } = await supabase.rpc(fn, args)
    setBusy(false); setConfirming(null)
    if (e) return notice.error(e, { company })
    notice.success({ title, lines: [t('dd.cal.recalculated')] })
    setDay(null); setRound((n) => n + 1)
  }
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('dd.cal.title')}</h2>
        <p className="ayuda">{t('dd.cal.help')}</p>
        <Label />
        <div className="fila comercio-periodo no-imprimir">
          <label>{t('dd.cal.year')}<select value={year} onChange={(e) => { setYear(Number(e.target.value)); setDay(null) }}>{[-1, 0, 1].map((n) => Number(start.slice(0, 4)) + n).map((y) => <option key={y}>{y}</option>)}</select></label>
          <div className="barra-meses" role="group" aria-label={t('rt.month')}>
            {names.map((n, i) => <button key={n} type="button" aria-pressed={month === i + 1} className={month === i + 1 ? 'activa' : ''} onClick={() => choose(i + 1)}>{n}</button>)}
          </div>
        </div>
        <p>{t('dd.cal.working').replace('{m}', monthLabel(year, month, language)).replace('{n}', workingDays(data.days, year, month))}</p>
        <table className="calendario-mes">
          <thead><tr>{t('dd.cal.week').split(',').map((d) => <th key={d} scope="col">{d}</th>)}</tr></thead>
          <tbody>{weeks.map((w, i) => (
            <tr key={i}>{w.map((d, j) => (
              <td key={d?.day ?? `hueco-${j}`}>{d && (
                <button type="button" disabled={!canWrite} className={`${Number(d.weight) === 0 ? 'cerrado' : ''}${day?.day === d.day ? ' activa' : ''}`} onClick={() => setDay({ day: d.day, weight: String(Number(d.weight)).replace('.', ','), note: d.note ?? '' })}
                  aria-label={`${shortDate(d.day)}: ${Number(d.weight) === 0 ? t('dd.cal.closed') : t('dd.cal.weighs').replace('{w}', qty(d.weight, language))}${d.note ? `. ${d.note}` : ''}`}>
                  <strong>{Number(d.day.slice(8))}</strong><span>{Number(d.weight) === 0 ? t('dd.cal.closed') : qty(d.weight, language)}</span>{d.note && <small>{d.note}</small>}
                </button>)}</td>))}</tr>))}</tbody>
        </table>
        <p className="ayuda">{t('dd.cal.legend')}</p>
        {day && <div className="calendario-dia">
          <h3>{shortDate(day.day)}</h3>
          <div className="parte-campos">
            <label>{t('dd.cal.weight')}<input inputMode="decimal" value={day.weight} aria-invalid={!(toNumber(day.weight) <= 10)} onChange={(e) => setDay({ ...day, weight: e.target.value })} /><small>{t('dd.cal.weightHelp')}</small></label>
            <label>{t('dd.cal.note')}<input value={day.note} maxLength={100} onChange={(e) => setDay({ ...day, note: e.target.value })} /></label>
          </div>
          {confirming === 'day'
            ? <Confirm busy={busy} label={t('dd.cal.saveDay')} text={t('dd.cal.saveDayConfirm').replace('{d}', shortDate(day.day)).replace('{w}', day.weight || '0')} onCancel={() => setConfirming(null)}
                onOk={() => send('save_calendar_day', { p: { company_id: company.id, date: day.day, weight: toNumber(day.weight), note: day.note } }, t('dd.cal.daySaved').replace('{d}', shortDate(day.day)))} />
            : <div className="fila"><button type="button" className="boton-corto" disabled={!(toNumber(day.weight) <= 10)} onClick={() => setConfirming('day')}>{t('dd.cal.saveDay')}</button><button type="button" className="secundario boton-corto" onClick={() => setDay(null)}>{t('cancel')}</button></div>}
        </div>}
        <p className="ayuda">{t(`dd.cal.template.${data.template}`)} {t('dd.cal.holidays')}</p>
        {canWrite && (confirming === 'template'
          ? <Confirm busy={busy} label={t('dd.cal.reset')} text={t('dd.cal.resetConfirm').replace('{y}', year)} onCancel={() => setConfirming(null)} onOk={() => send('calendar_default', { p_company: company.id, p_year: year }, t('dd.cal.resetDone').replace('{y}', year))} />
          : <div className="fila no-imprimir"><button type="button" className="secundario boton-corto" onClick={() => setConfirming('template')}>{t('dd.cal.reset')}</button></div>)}
      </section>
      <DailyPlan key={`plan-${year}-${month}-${round}`} company={company} year={year} month={month} />
      <Thresholds key={`umbrales-${round}-${JSON.stringify(data.settings)}`} settings={data.settings} canWrite={canWrite} busy={busy} onSave={(p) => send('save_flash_settings', { p: { company_id: company.id, ...p } }, t('dd.cal.thresholdsSaved'))} />
    </>
  )
}

// El plan del mes, día a día: las cantidades y, debajo, los importes
function DailyPlan({ company, year, month }) {
  const { t, language } = useI18n()
  const date = `${year}-${String(month).padStart(2, '0')}-01`
  const { data, error, loaded } = useRpc('daily_plan', { p_company: company.id, p_date: date }, [company.id, date])
  if (!loaded) return <Loading />
  const title = t('dd.plan.title').replace('{m}', monthLabel(year, month, language))
  if (error) return /^There is no plan for/.test(error) ? <section className="tarjeta ancho"><h2>{title}</h2><p>{t('dd.noPlan').replace('{m}', monthLabel(year, month, language))}</p></section> : <Broken title={title} error={error} company={company} />
  const name = (r) => (r.kind === 'metric' ? metricName(r, t, language) : [t(`dd.concept.${r.metric}`), (language === 'en' && r.label_en) || r.label].filter((x, i, a) => x && a.indexOf(x) === i).join(' · '))
  const v = (r, x) => (Number(x) === 0 ? '—' : r.unit === 'eur' ? money(x, language) : qty(x, language))
  return (
    <section className="tarjeta ancho">
      <h2>{title}</h2>
      <p className="ayuda">{t('dd.plan.help')}</p>
      <div className="tabla-ancha">
        <table className="tabla plan-dias">
          <thead><tr><th>{t('dd.plan.what')}</th><th className="num">{t('dd.plan.month')}</th>{data.days.map((d) => <th key={d.day} className={`num ${Number(d.weight) === 0 ? 'cerrado' : ''}`}>{Number(d.day.slice(8))}</th>)}</tr></thead>
          <tbody>{['metric', 'margin'].map((k) => [
            <tr key={k} className="subtotal"><th colSpan={data.days.length + 2}>{t(`dd.plan.${k}`)}</th></tr>,
            ...data.rows.filter((r) => r.kind === k).map((r) => (
              <tr key={`${k}/${r.metric}/${r.item}`}><th scope="row">{name(r)}</th><td className="num"><strong>{v(r, r.plan)}</strong></td>{r.days.map((x, i) => <td key={data.days[i].day} className="num">{v(r, x)}</td>)}</tr>))])}</tbody>
        </table>
      </div>
    </section>
  )
}

function Thresholds({ settings, canWrite, busy, onSave }) {
  const { t } = useI18n()
  const [f, setF] = useState(() => Object.fromEntries(Object.entries(settings).map(([k, v]) => [k, String(Number(v)).replace('.', ',')])))
  const [confirming, setConfirming] = useState(false)
  const n = Object.fromEntries(Object.entries(f).map(([k, v]) => [k, toNumber(v)]))
  const ok = n.amber_min > 0 && n.amber_min < n.green_min && n.green_min <= 100 && n.cost_green >= 100 && n.cost_green < n.cost_red && n.cost_red <= 1000
  return (
    <section className="tarjeta ancho">
      <h2>{t('dd.cal.thresholds')}</h2>
      <p className="ayuda">{t('dd.cal.thresholdsHelp')}</p>
      <div className="parte-campos">{['green_min', 'amber_min', 'cost_green', 'cost_red'].map((k) => (
        <label key={k}>{t(`dd.cal.th.${k}`)}<input inputMode="decimal" value={f[k]} disabled={!canWrite} onChange={(e) => setF({ ...f, [k]: e.target.value })} /></label>))}</div>
      {!ok && <p className="aviso">{t('dd.cal.thresholdsBad')}</p>}
      {canWrite && (confirming
        ? <Confirm busy={busy} label={t('dd.cal.saveThresholds')} text={t('dd.cal.thresholdsConfirm')} onCancel={() => setConfirming(false)} onOk={() => onSave(n)} />
        : <div className="fila"><button type="button" className="boton-corto" disabled={!ok} onClick={() => setConfirming(true)}>{t('dd.cal.saveThresholds')}</button></div>)}
    </section>
  )
}
