import { useEffect, useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { monthLabel } from '../costs'
import { useNotice } from '../notice'
import { supabase } from '../supabase'
import { canWriteIn, useRpc } from '../retailKit'
import { addDay, toNumber } from '../daily'
import { amountOf, monthEnd } from '../ric'
import { Confirm, Figure } from './Retail'
import { Broken, Label } from './Today'
import Loading from './Loading'

// v1.9.0 · «RESERVA DE REPOSICIÓN» (ADR 0120): un tanto por ciento de los ingresos de cada mes para renovar el mobiliario. Es gestión, no
// contabilidad: no crea asientos. Lo calcula SQL (erp.ffe_reserve, 0145). Apartar el dinero en otro banco es opcional
const fill = (text, values) => Object.entries(values).reduce((s, [k, v]) => s.replaceAll(`{${k}}`, v), text)

export default function FfeReserve({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [month, setMonth] = useState(null)
  const [round, setRound] = useState(0)
  const [step, setStep] = useState(null)      // 'rule' | 'transfer'
  const [busy, setBusy] = useState(false)
  const { data, error, loaded } = useRpc('ffe_reserve', { p_company: company.id, p_month: month }, [company.id, month, round])
  if (error === 'dbMissing') return <section className="tarjeta ancho"><h2>{t('ffe.title')}</h2><p>{t('ric.dbMissing')}</p></section>
  if (error) return <Broken title={t('ffe.title')} error={error} company={company} />
  if (!loaded) return <Loading />
  const canWrite = canWriteIn(company, readOnly), eur = (v) => `${money(v, language)} €`
  const name = (m) => { const [y, n] = m.split('-').map(Number); return monthLabel(y, n, language) }
  const pct = (v) => String(Number(v)).replace('.', language === 'en' ? '.' : ',')
  async function send(fn, args, title, lines) {
    setBusy(true)
    const { data: done, error: failed } = await supabase.rpc(fn, args)
    setBusy(false)
    if (failed) return notice.error(failed, { company })
    notice.success({ title, lines: lines(done) })
    setStep(null); setRound((x) => x + 1)
  }
  const rule = data.rule, go = (s) => { setStep(null); setMonth(`${addDay(data.month, s < 0 ? -1 : 31).slice(0, 7)}-01`) }
  return (
    <>
      <section className="tarjeta ancho">
        <div className="escandallo-cabecera">
          <div><h2>{t('ffe.title')}</h2><p className="ayuda">{t('ffe.help')}</p></div>
          {rule && <div className="fila dia-elegido no-imprimir">
            <button type="button" className="secundario" aria-label={t('wf.previous')} disabled={data.month <= rule.start_month} onClick={() => go(-1)}>‹</button>
            <label>{t('ffe.month')}<input type="month" value={data.month.slice(0, 7)} min={rule.start_month.slice(0, 7)} onChange={(e) => { if (e.target.value) { setStep(null); setMonth(`${e.target.value}-01`) } }} /></label>
            <button type="button" className="secundario" aria-label={t('wf.next')} onClick={() => go(1)}>›</button>
          </div>}
        </div>
        <Label />
        {!rule && <p>{t('ffe.none')}</p>}
        {rule && data.this_month && <>
          <p className="leccion">{fill(t('ffe.say'), { m: name(data.month), r: eur(data.this_month.revenue), p: pct(rule.pct), a: eur(data.this_month.reserve) })}</p>
          <div className="comercio-cifras">
            <Figure label={t('ffe.reserve')} value={eur(data.reserve)} help={fill(t('ffe.reserveHelp'), { f: name(rule.start_month), m: name(data.month) })} />
            <Figure label={t('ffe.spent')} value={eur(data.spent)} help={t('ffe.spentHelp')} />
            <Figure label={t('ffe.balance')} value={eur(data.balance)} tone={Number(data.balance) < 0 ? 'mal' : ''} help={t(Number(data.balance) < 0 ? 'ffe.balanceOver' : 'ffe.balanceHelp')} />
          </div>
          <Bars rows={[['reserve', data.reserve], ['spent', data.spent], ['depreciation', data.depreciation]]} />
          <p>{fill(t('ffe.versus'), { d: eur(data.depreciation), r: eur(data.reserve) })}</p>
          <table className="tabla salida-tabla ffe-tabla">
            <thead><tr><th>{t('ffe.month')}</th><th className="num">{t('ffe.col.revenue')}</th><th className="num">{fill(t('ffe.col.reserve'), { p: pct(rule.pct) })}</th><th className="num">{t('ffe.col.spent')}</th></tr></thead>
            <tbody>{data.months.map((m) => <tr key={m.month}><th scope="row">{name(m.month)}</th><td className="num">{money(m.revenue, language)}</td><td className="num">{money(m.reserve, language)}</td><td className="num">{money(m.spent, language)}</td></tr>)}
              <tr className="total"><th scope="row">{t('ffe.total')}</th><td className="num">{money(data.revenue, language)}</td><td className="num">{money(data.reserve, language)}</td><td className="num">{money(data.spent, language)}</td></tr></tbody>
          </table>
        </>}
        <p className="nota-fuente">{t('ffe.note')}</p>
        {canWrite && (step === 'rule'
          ? <Rule rule={rule} month={data.month} busy={busy} onCancel={() => setStep(null)} onSave={(p) => send('save_ffe_rule', { p: { company_id: company.id, ...p } }, t('ffe.saved'), () => [t('dd.noEntries')])} />
          : <div className="fila no-imprimir"><button type="button" className="secundario boton-corto" onClick={() => setStep('rule')}>{t(rule ? 'ffe.change' : 'ffe.start')}</button></div>)}
      </section>
      {rule && <section className="tarjeta ancho">
        <h2>{t('ffe.bank.title')}</h2>
        <p>{t('ffe.bank.help')}</p>
        <table className="tabla salida-tabla ric-comparar"><tbody>
          <tr><th scope="row">{t('ffe.bank.now')}{data.bank_account_no && <> <span className="codigo">{data.bank_account_no}</span></>}</th><td className="num">{money(data.bank, language)}</td></tr>
          <tr><th scope="row">{t('ffe.bank.left')}</th><td className="num">{money(data.to_transfer, language)}</td></tr>
        </tbody></table>
        {canWrite && Number(data.to_transfer) > 0 && (step === 'transfer'
          ? <Transfer company={company} data={data} busy={busy} onCancel={() => setStep(null)}
              onSave={(p) => send('ffe_transfer', { p: { company_id: company.id, ...p } }, fill(t('ffe.bank.done'), { a: eur(p.amount) }), (x) => [fill(t('ffe.bank.doneLine'), { e: x.entry_no, c: x.account_no })])} />
          : <div className="fila no-imprimir"><button type="button" className="secundario boton-corto" onClick={() => setStep('transfer')}>{t('ffe.bank.go')}</button></div>)}
      </section>}
    </>
  )
}

// Lo reservado, lo gastado de verdad y la amortización, a la misma escala
function Bars({ rows }) {
  const { t, language } = useI18n()
  const top = Math.max(1, ...rows.map(([, v]) => Number(v)))
  return (
    <ul className="ffe-barras">{rows.map(([k, v]) => (
      <li key={k}><span className="ffe-nombre">{t(`ffe.bar.${k}`)}</span><span className="ffe-pista" aria-hidden="true"><span className={`ffe-${k}`} style={{ width: `${100 * Math.max(0, Number(v)) / top}%` }} /></span><span className="num ffe-valor">{money(v, language)} €</span></li>))}</ul>
  )
}

function Rule({ rule, month, busy, onCancel, onSave }) {
  const { t } = useI18n()
  const [pct, setPct] = useState(rule ? String(Number(rule.pct)).replace('.', ',') : '4')
  const [start, setStart] = useState((rule?.start_month ?? month ?? '').slice(0, 7))
  const [confirming, setConfirming] = useState(false)
  const n = toNumber(pct), ok = n > 0 && n <= 100 && start !== ''
  return (
    <div className="ric-formulario">
      <div className="parte-campos ric-campos">
        <label>{t('ffe.form.pct')}<input inputMode="decimal" value={pct} aria-invalid={!(n > 0 && n <= 100)} onChange={(e) => { setConfirming(false); setPct(e.target.value) }} /></label>
        <label>{t('ffe.form.start')}<input type="month" value={start} onChange={(e) => { setConfirming(false); setStart(e.target.value) }} /></label>
      </div>
      <p className="ayuda">{t('ffe.form.help')}</p>
      {confirming ? <Confirm busy={busy} label={t('wf.save')} text={fill(t('ffe.form.confirm'), { p: pct })} onCancel={() => setConfirming(false)} onOk={() => onSave({ pct: n, start_month: `${start}-01` })} />
        : <div className="fila"><button type="button" className="boton-corto" disabled={!ok} onClick={() => setConfirming(true)}>{t('wf.save')}</button><button type="button" className="secundario boton-corto" onClick={onCancel}>{t('cancel')}</button></div>}
    </div>
  )
}

function Transfer({ company, data, busy, onCancel, onSave }) {
  const { t, language } = useI18n()
  const [banks, setBanks] = useState([])
  const [f, setF] = useState({ date: monthEnd(data.month), amount: money(data.to_transfer, language === 'en' ? 'es' : language), from: '' })
  const [confirming, setConfirming] = useState(false)
  useEffect(() => {
    let alive = true
    supabase.from('gl_accounts').select('account_no, name, blocked, cash_accounts(active)').eq('company_id', company.id).eq('account_type', 'posting').like('account_no', '572%').order('account_no').then(({ data: rows }) => {
      if (!alive) return
      const list = (rows ?? []).filter((a) => !a.blocked && a.account_no !== data.bank_account_no && [a.cash_accounts].flat()[0]?.active !== false)
      setBanks(list); setF((x) => ({ ...x, from: list[0]?.account_no ?? '' }))
    })
    return () => { alive = false }
  }, [company.id, data.bank_account_no])
  const change = (next) => { setConfirming(false); setF({ ...f, ...next }) }
  const n = amountOf(f.amount), ok = n > 0 && f.date && f.from
  return (
    <div className="ric-formulario">
      <div className="parte-campos ric-campos">
        <label>{t('ffe.bank.date')}<input type="date" value={f.date} onChange={(e) => change({ date: e.target.value })} /></label>
        <label>{t('ffe.bank.amount')}<input inputMode="decimal" value={f.amount} onChange={(e) => change({ amount: e.target.value })} /></label>
        <label>{t('ffe.bank.from')}<select value={f.from} onChange={(e) => change({ from: e.target.value })}>{banks.map((b) => <option key={b.account_no} value={b.account_no}>{b.account_no} · {b.name}</option>)}</select></label>
      </div>
      {confirming ? <Confirm busy={busy} label={t('ffe.bank.go')} text={fill(t('ffe.bank.confirm'), { a: `${money(n, language)} €`, d: shortDate(f.date) })} onCancel={() => setConfirming(false)} onOk={() => onSave({ date: f.date, amount: n, from_account_no: f.from })} />
        : <div className="fila"><button type="button" className="boton-corto" disabled={!ok} onClick={() => setConfirming(true)}>{t('ffe.bank.go')}</button><button type="button" className="secundario boton-corto" onClick={onCancel}>{t('cancel')}</button></div>}
    </div>
  )
}
