import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { fetchAll } from '../paging'
import { useI18n } from '../i18n'
import { useNotice } from '../notice'
import { accountName, money, shortDate } from '../format'
import { workYear } from '../workDate'
import { companyPath } from '../router'
import { amountOf, inWindow } from '../restatements'
import Link from './Link'
import Empty from './Empty'
import ErrorBox from './ErrorBox'

const empty = () => ({ event_date: '', description: '', kind: '', mode: 'customer', partner_id: '', debit: '', credit: '', effect: '', notes: '' })

// v0.98.0 · HECHOS POSTERIORES AL CIERRE (ADR 0109). Una sola pregunta decide: «¿Esto ya existía el 31-12?». Sí → ajusta las
// cuentas de ese año. No → solo se cuenta en la memoria. Hasta que se formulan las cuentas.
export default function SubsequentEvents({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const m = (v) => money(v, language)
  const [years, setYears] = useState([])
  const [year, setYear] = useState(null)
  const [d, setD] = useState(null)
  const [accounts, setAccounts] = useState([])
  const [f, setF] = useState(empty)
  const [ask, setAsk] = useState(null)          // 'post' | 'formulate' | id del hecho que se deshace
  const [formulated, setFormulated] = useState('')
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)

  useEffect(() => {
    supabase.from('fiscal_years').select('year, status').eq('company_id', company.id).order('year').then(({ data, error: e }) => {
      if (e) return setError(e.message)
      setYears(data.map((y) => y.year))
      // el que se está cerrando: el primero abierto con otro año (o el de trabajo) por delante; si no hay, el último cerrado
      const work = Number(workYear(company))
      const target = data.filter((y) => y.year <= work && y.year < Math.max(work, ...data.map((x) => x.year))).at(-1) ?? data[0]
      if (target) setYear(target.year)
    })
    fetchAll(() => supabase.from('gl_accounts').select('id, account_no, name, name_en').eq('company_id', company.id).eq('account_type', 'posting').order('account_no'))
      .then(({ data }) => setAccounts((data ?? []).filter((a) => !a.account_no.startsWith('57'))))
  }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps

  const read = () => supabase.rpc('subsequent_events_overview', { p_company: company.id, p_year: year })
  function show({ data, error: e }) {
    if (e) return setError(e.code === 'PGRST202' ? t('sev.dbMissing') : e.message)
    setError(''); setD(data); setFormulated(data.limit)
  }
  const load = () => read().then(show)
  useEffect(() => { if (year) load() }, [company.id, year])   // eslint-disable-line react-hooks/exhaustive-deps

  const set = (k) => (e) => { setF({ ...f, [k]: e.target.value }); setAsk(null) }
  const customer = (d?.customers ?? []).find((c) => c.partner_id === f.partner_id)
  const byCustomer = f.kind === 'adjusts' && f.mode === 'customer'
  const effect = byCustomer ? Number(customer?.balance ?? 0) : amountOf(f.effect)
  const dateOk = d && inWindow(f.event_date, d.ending_date, d.limit)
  const ready = dateOk && f.description.trim() && f.kind
    && (f.kind === 'disclosure' ? f.effect !== '' : byCustomer ? Boolean(customer) : effect > 0 && f.debit && f.credit)

  async function run(fn, args, ok) {
    setBusy(true)
    const { data, error: e } = await supabase.rpc(fn, args)
    setBusy(false); setAsk(null)
    if (e) return notice.error(e, { company })
    notice.success(ok(data))
    load()
  }
  const post = () => run('register_subsequent_event', { p: { company_id: company.id, year, event_date: f.event_date, description: f.description, kind: f.kind, notes: f.notes,
    ...(byCustomer ? { partner_id: f.partner_id } : { estimated_effect: effect }),
    ...(f.kind === 'adjusts' && !byCustomer ? { debit_account_no: f.debit, credit_account_no: f.credit } : {}) } },
  (r) => { setF(empty()); return { title: t(`sev.done.${r.kind}`), lines: [t(`sev.doneLine.${r.kind}`).replace('{m}', m(r.effect)).replace('{y}', year).replace('{n}', r.entries.join(', '))] } })

  const confirm = (text, label, onYes) => (
    <div className="anular" role="alertdialog" aria-label={text}>
      <p>{text}</p>
      <div className="fila">
        <button type="button" className="secundario" onClick={() => setAsk(null)}>{t('cancel')}</button>
        <button type="button" disabled={busy} onClick={onYes}>{label}</button>
      </div>
    </div>
  )

  return (
    <>
      <section className="tarjeta hechos-posteriores">
        <h2>{t('sev.title')}</h2>
        <p className="ayuda">{t('sev.intro')}</p>
        <label className="campo-fecha">{t('year')}
          <select value={year ?? ''} onChange={(e) => { setYear(Number(e.target.value)); setAsk(null) }}>{years.map((y) => <option key={y} value={y}>{y}</option>)}</select>
        </label>
        <ErrorBox error={error} company={company} />
        {d && (
          <p className="ayuda" role="status">{d.formulated_on ? t('sev.formulated').replace('{y}', d.year).replace('{d}', shortDate(d.formulated_on))
            : d.status !== 'open' ? t('sev.closed').replace('{y}', d.year) : t('sev.open').replace('{d}', shortDate(d.limit)).replace('{y}', d.year)}</p>)}
        {d && (d.events.length === 0 ? <Empty icon="🗓️" text={t('sev.empty')} help={t('sev.emptyHelp')} /> : (
          <ul className="lista-activos correcciones">
            {d.events.map((e) => (
              <li key={e.id}>
                <strong>{shortDate(e.date)} · {e.description}</strong>
                <span><span className={`insignia ${e.kind === 'adjusts' ? 'abierto' : ''}`}>{t(`sev.kind.${e.kind}`)}</span>
                  {e.status === 'cancelled' && <> <span className="insignia cerrado">{t('adj.status.cancelled')}</span></>}</span>
                <span>{e.kind === 'adjusts' ? t(e.partner ? 'sev.customerLine' : 'sev.adjustsLine').replace('{m}', m(e.effect)).replace('{y}', d.year) : t('sev.disclosureLine').replace('{m}', m(e.effect))}
                  {e.partner && <> · {e.partner}</>}</span>
                {e.notes && <span className="ayuda">{e.notes}</span>}
                {e.entries.length > 0 && <span>{t(e.entries.length > 1 ? 'sev.entries' : 'fa.entry')} {e.entries.map((n, i) => (
                  <span key={n}>{i > 0 && ', '}<Link to={companyPath(company.id, `asiento/${d.year}/${n}`)} className="num-asiento">{n}</Link></span>))}</span>}
                {!readOnly && d.open && e.status === 'active' && ask !== e.id && (
                  <span className="acciones"><button type="button" className="secundario" onClick={() => setAsk(e.id)}>↶ {t('adj.undo')}</button></span>)}
                {ask === e.id && confirm(t('sev.undoConfirm'), t('adj.undo'), () => run('undo_subsequent_event', { p_event: e.id }, () => ({ title: t('sev.undone'), lines: [] })))}
              </li>
            ))}
          </ul>
        ))}
        <p className="ayuda">{t('sev.memory')} <Link to={companyPath(company.id, 'memory')} className="enlace">{t('nav.memory.label')} →</Link></p>
      </section>

      {!readOnly && d?.open && (
        <section className="tarjeta hechos-posteriores">
          <h2>{t('sev.new')}</h2>
          <div className="rejilla-tres">
            <label>{t('sev.date')}<input type="date" value={f.event_date} onChange={set('event_date')} aria-describedby="hecho-fecha" /></label>
          </div>
          {f.event_date && !dateOk && <p className="aviso" id="hecho-fecha">⚠ {t('sev.badDate').replace('{a}', shortDate(d.ending_date)).replace('{b}', shortDate(d.limit))}</p>}
          <label>{t('sev.what')}<input value={f.description} maxLength={200} onChange={set('description')} /></label>
          <h3>{t('sev.question').replace('{d}', shortDate(d.ending_date))}</h3>
          <div className="opciones-modo" role="radiogroup" aria-label={t('sev.question').replace('{d}', shortDate(d.ending_date))}>
            {['adjusts', 'disclosure'].map((k) => (
              <label key={k} className={f.kind === k ? 'opcion-modo activa' : 'opcion-modo'}>
                <input type="radio" name="existia" checked={f.kind === k} onChange={() => { setF({ ...f, kind: k }); setAsk(null) }} />
                <span><strong>{t(`sev.answer.${k}`)}</strong><small>{t(`sev.answerHelp.${k}`).replace('{y}', d.year)}</small></span>
              </label>
            ))}
          </div>
          {f.kind === 'adjusts' && (<>
            <div className="opciones-modo" role="radiogroup" aria-label={t('sev.mode')}>
              {['customer', 'accounts'].map((k) => (
                <label key={k} className={f.mode === k ? 'opcion-modo activa' : 'opcion-modo'}>
                  <input type="radio" name="que-ajusta" checked={f.mode === k} onChange={() => { setF({ ...f, mode: k }); setAsk(null) }} />
                  <span><strong>{t(`sev.modeIs.${k}`)}</strong><small>{t(`sev.modeHelp.${k}`)}</small></span>
                </label>
              ))}
            </div>
            {f.mode === 'customer' ? (
              <label>{t('sev.customer')}
                <select value={f.partner_id} onChange={set('partner_id')}><option value="">—</option>
                  {d.customers.map((c) => <option key={c.partner_id} value={c.partner_id}>{c.name} · {m(c.balance)}</option>)}</select>
              </label>
            ) : (
              <div className="rejilla-tres">
                {['debit', 'credit'].map((k) => (
                  <label key={k}>{t(`sev.${k}Account`)}
                    <select value={f[k]} onChange={set(k)}><option value="">—</option>{accounts.map((a) => <option key={a.id} value={a.account_no}>{a.account_no} · {accountName(a, language)}</option>)}</select>
                  </label>))}
                <label>{t('adj.amount')}<input inputMode="decimal" value={f.effect} onChange={set('effect')} /></label>
              </div>
            )}
          </>)}
          {f.kind === 'disclosure' && (
            <div className="rejilla-tres"><label>{t('sev.effect')}<input inputMode="decimal" value={f.effect} onChange={set('effect')} /></label></div>)}
          <label>{t('sev.notes')}<input value={f.notes} maxLength={300} onChange={set('notes')} /></label>
          {ask !== 'post' && <button type="button" disabled={!ready} onClick={() => setAsk('post')}>{t('sev.post')}</button>}
          {ask === 'post' && confirm(t(`sev.confirm.${byCustomer ? 'customer' : f.kind}`).replace('{m}', m(effect)).replaceAll('{y}', d.year), t('sev.post'), post)}
        </section>
      )}

      {!readOnly && d?.open && (
        <section className="tarjeta hechos-posteriores">
          <h2>{t('sev.formulateTitle').replace('{y}', d.year)}</h2>
          <p className="ayuda">{t('sev.formulateHelp').replace('{d}', shortDate(d.limit))}</p>
          <label className="campo-fecha">{t('sev.formulateDate')}<input type="date" value={formulated} max={d.limit} onChange={(e) => { setFormulated(e.target.value); setAsk(null) }} /></label>
          {ask !== 'formulate' && <button type="button" disabled={!formulated} onClick={() => setAsk('formulate')}>{t('sev.formulate')}</button>}
          {ask === 'formulate' && confirm(t('sev.formulateConfirm').replace('{y}', d.year).replace('{d}', shortDate(formulated)), t('sev.formulate'),
            () => run('formulate_accounts', { p_company: company.id, p_year: year, p_date: formulated }, () => ({ title: t('sev.formulatedTitle').replace('{y}', year), lines: [] })))}
        </section>
      )}
    </>
  )
}
