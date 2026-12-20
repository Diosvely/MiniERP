import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { workDate } from '../workDate'
import { useNotice } from '../notice'
import { accountState, available, cashWarning, ibanBlocks, kindsFor } from '../treasury'
import DateField from './DateField'
import TreasuryForecast from './TreasuryForecast'
import TreasuryReconciliation from './TreasuryReconciliation'
import TreasuryBills from './TreasuryBills'
import ErrorBox from './ErrorBox'
import Empty from './Empty'

// v0.62.0 · TESORERÍA I (ADR 0069): la ficha de cada caja, cuenta corriente o póliza de crédito (con su saldo y lo
// disponible) y los traspasos entre ellas. Los anticipos van en Facturas («Es un anticipo» y «Descontar anticipo»);
// el historial de cobros y pagos anulados, en Cobros y pagos.
// v0.63.0: la pestaña va en la dirección (#/empresa/<id>/treasury/forecast) y se elige en la cinta de Tesorería
// (Cuentas y traspasos · Previsión a 13 semanas · Conciliación bancaria), sin una segunda fila de pestañas
export default function Treasury({ company, readOnly, tab }) {
  if (tab === 'forecast') return <TreasuryForecast company={company} readOnly={readOnly} />
  if (tab === 'reconcile') return <TreasuryReconciliation company={company} readOnly={readOnly} />
  // v0.64.0 · la cartera de efectos y sus remesas (ADR 0073)
  if (tab === 'bills' || tab === 'remittances') return <TreasuryBills company={company} readOnly={readOnly} view={tab} />
  return <TreasuryAccounts company={company} readOnly={readOnly} />
}

function TreasuryAccounts({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const m = (v) => `${money(v, language)} €`
  const today = workDate(company)
  const [accounts, setAccounts] = useState([])
  const [glCandidates, setGlCandidates] = useState([])
  const [transfers, setTransfers] = useState([])
  const [error, setError] = useState('')
  const [editing, setEditing] = useState(null)       // la ficha en edición
  const [tr, setTr] = useState({ date: today, from: '', to: '', amount: '', description: '' })
  const [warn, setWarn] = useState(null)
  const [busy, setBusy] = useState(false)

  // v0.88.0 · leer (sin tocar el estado) y enseñar, por separado: el efecto solo pone en marcha la lectura
  const read = () => Promise.all([
    supabase.from('cash_accounts').select('id, kind, bank_name, iban, limit_amount, active, gl_account_id, gl_accounts(account_no, name)')
      .eq('company_id', company.id),
    supabase.from('gl_accounts').select('id, account_no, name').eq('company_id', company.id).eq('account_type', 'posting')
      .like('account_no', '5201%'),
    supabase.from('cash_transfers').select('id, transfer_date, amount, description, cancel_entry_id, from_account_id, to_account_id')
      .eq('company_id', company.id).order('transfer_date', { ascending: false }).limit(100),
    // v0.62.2: la última conciliación cerrada de cada banco
    supabase.from('bank_statements').select('gl_account_id, period_to').eq('company_id', company.id).eq('status', 'closed'),
  ])
  async function show([a, g, x, rc]) {
    const failed = a.error || g.error || x.error
    if (failed) return setError(failed.message)
    const rows = (a.data ?? []).map((r) => ({ ...r, account_no: r.gl_accounts?.account_no, name: r.gl_accounts?.name }))
      .sort((p, q) => p.account_no.localeCompare(q.account_no))
    // el saldo de cada una a la fecha de trabajo (el del ejercicio, con la apertura)
    const balances = await Promise.all(rows.map((r) => supabase.rpc('cash_balance', { p_account: r.gl_account_id, p_date: today })))
    rows.forEach((r, i) => {
      r.balance = Number(balances[i].data ?? 0)
      r.reconciled = (rc.data ?? []).filter((s) => s.gl_account_id === r.gl_account_id).map((s) => s.period_to).sort().at(-1) ?? null
    })
    setAccounts(rows)
    setGlCandidates((g.data ?? []).filter((c) => !rows.some((r) => r.account_no === c.account_no)))
    setTransfers(x.data ?? [])
  }
  const load = () => read().then(show)
  useEffect(() => { load() }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps

  // El aviso antes de traspasar: la caja no puede quedar en negativo; una cuenta corriente, por debajo de su límite
  useEffect(() => {
    const amount = Number(String(tr.amount).replace(',', '.'))
    if (!tr.from || !(amount > 0) || !tr.date) return
    supabase.rpc('cash_check', { p_company: company.id, p_account_no: tr.from, p_date: tr.date, p_amount: amount })
      .then(({ data }) => setWarn({ for: `${tr.from}|${tr.date}|${amount}`, ...cashWarning(data) }))
  }, [tr.from, tr.amount, tr.date, company.id])
  const warnNow = warn?.key && warn.for === `${tr.from}|${tr.date}|${Number(String(tr.amount).replace(',', '.'))}` ? warn : null

  const byId = Object.fromEntries(accounts.map((a) => [a.gl_account_id, a]))
  const label = (id) => (byId[id] ? `${byId[id].account_no} · ${byId[id].bank_name || byId[id].name}` : '—')

  async function save() {
    setBusy(true)
    const { error: e } = await supabase.rpc('save_cash_account', { p: {
      company_id: company.id, account_no: editing.account_no, kind: editing.kind, bank_name: editing.bank_name || null,
      iban: editing.iban || null, limit_amount: Number(String(editing.limit_amount || 0).replace(',', '.')), active: editing.active } })
    setBusy(false)
    if (e) return notice.error(e, { company })
    notice.success({ title: t('tre.saved').replace('{a}', editing.account_no) })
    setEditing(null)
    load()
  }

  async function transfer() {
    setBusy(true)
    const { data, error: e } = await supabase.rpc('post_cash_transfer', { p: {
      company_id: company.id, transfer_date: tr.date, from_account_no: tr.from, to_account_no: tr.to,
      amount: Number(String(tr.amount).replace(',', '.')), description: tr.description || null } }).single()
    setBusy(false)
    if (e) return notice.error(e, { company })
    notice.success({ title: t('tre.transferred').replace('{a}', m(Number(String(tr.amount).replace(',', '.')))),
                     lines: [t('tre.entryNo').replace('{n}', data.entry_no)] })
    setTr({ ...tr, amount: '', description: '' })
    load()
  }

  async function cancel(id) {
    setBusy(true)
    const { data, error: e } = await supabase.rpc('cancel_cash_transfer', { p_transfer: id })
    setBusy(false)
    if (e) return notice.error(e, { company })
    notice.success({ title: t('tre.cancelled'), lines: [t('tre.entryNo').replace('{n}', data)] })
    load()
  }

  const active = accounts.filter((a) => a.active)
  return (
    <section className="tarjeta">
      <h2>{t('tre.title')}</h2>
      <p className="ayuda">{t('tre.intro')}</p>
      <ErrorBox error={error} />

      <h3>{t('tre.accounts')}</h3>
      {accounts.length === 0 ? <Empty text={t('tre.noAccounts')} /> : (
        <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('tre.accounts')}>
          <table className="informe">
            <thead>
              <tr>
                <th>{t('tre.account')}</th><th>{t('tre.kind')}</th><th>{t('tre.bank')}</th><th>IBAN</th>
                <th className="num">{t('tre.balance').replace('{d}', shortDate(today))}</th>
                <th className="num">{t('tre.limit')}</th><th className="num">{t('tre.available')}</th><th>{t('tre.reconciled')}</th><th />
              </tr>
            </thead>
            <tbody>
              {accounts.map((a) => {
                const st = accountState(a.kind, a.balance, a.limit_amount)
                return (
                  <tr key={a.id} className={a.active ? '' : 'inactiva'}>
                    <td><span className="codigo">{a.account_no}</span> {a.name}{!a.active && <span className="insignia"> {t('tre.closed')}</span>}</td>
                    <td>{t(`tre.kinds.${a.kind}`)}</td>
                    <td>{a.bank_name || '—'}</td>
                    <td className="codigo">{ibanBlocks(a.iban) || '—'}</td>
                    <td className={`num ${st.level === 'error' ? 'importe-error' : ''}`}>
                      {m(a.balance)}
                      {st.key && <small className={`tre-estado ${st.level}`}> {st.level === 'error' ? '✕' : '!'} {t(`tre.state.${st.key}`)}</small>}
                    </td>
                    <td className="num">{a.kind === 'cash' ? '—' : m(a.limit_amount)}</td>
                    <td className="num">{m(available(a.kind, a.balance, a.limit_amount))}</td>
                    <td>{a.kind === 'bank' ? (a.reconciled ? shortDate(a.reconciled) : '—') : ''}</td>
                    <td>{!readOnly && <button type="button" className="enlace" onClick={() => setEditing({ ...a })}>{t('tre.edit')}</button>}</td>
                  </tr>
                )
              })}
            </tbody>
          </table>
        </div>
      )}
      {!readOnly && glCandidates.length > 0 && !editing && (
        <p className="ayuda">
          {t('tre.addCreditLine')}{' '}
          {glCandidates.map((c) => (
            <button key={c.id} type="button" className="enlace" onClick={() => setEditing({
              account_no: c.account_no, name: c.name, kind: 'credit_line', bank_name: '', iban: '', limit_amount: '', active: true })}>
              {c.account_no} · {c.name}
            </button>
          ))}
        </p>
      )}
      {editing && (
        <div className="formulario tre-ficha">
          <h4>{t('tre.recordOf').replace('{a}', `${editing.account_no} · ${editing.name}`)}</h4>
          <label>{t('tre.kind')}
            <select value={editing.kind} onChange={(e) => setEditing({ ...editing, kind: e.target.value })}>
              {kindsFor(editing.account_no).map((k) => <option key={k} value={k}>{t(`tre.kinds.${k}`)}</option>)}
            </select>
          </label>
          <label>{t('tre.bank')}<input value={editing.bank_name ?? ''} onChange={(e) => setEditing({ ...editing, bank_name: e.target.value })} /></label>
          <label>IBAN<input value={editing.iban ?? ''} placeholder="ES00 0000 0000 0000 0000 0000" onChange={(e) => setEditing({ ...editing, iban: e.target.value })} /></label>
          {editing.kind !== 'cash' && (
            <label>{t(editing.kind === 'credit_line' ? 'tre.creditLimit' : 'tre.overdraftLimit')}
              <input inputMode="decimal" value={editing.limit_amount ?? ''} onChange={(e) => setEditing({ ...editing, limit_amount: e.target.value })} />
            </label>
          )}
          <label className="casilla"><input type="checkbox" checked={!!editing.active} onChange={(e) => setEditing({ ...editing, active: e.target.checked })} /> {t('tre.active')}</label>
          <p className="ayuda">{t('tre.ibanHelp')}</p>
          <div className="botones">
            <button type="button" disabled={busy} onClick={save}>{t('tre.save')}</button>
            <button type="button" className="secundario" onClick={() => setEditing(null)}>{t('cancel')}</button>
          </div>
        </div>
      )}

      <h3>{t('tre.transfers')}</h3>
      <p className="ayuda">{t('tre.transfersHelp')}</p>
      {!readOnly && active.length >= 2 && (
        <div className="formulario fila-formulario">
          <label>{t('date')}<DateField value={tr.date} company={company} id="traspaso-fecha" onChange={(d) => setTr({ ...tr, date: d })} /></label>
          <label>{t('tre.from')}
            <select value={tr.from} onChange={(e) => setTr({ ...tr, from: e.target.value })}>
              <option value="">—</option>
              {active.map((a) => <option key={a.id} value={a.account_no}>{a.account_no} · {a.bank_name || a.name}</option>)}
            </select>
          </label>
          <label>{t('tre.to')}
            <select value={tr.to} onChange={(e) => setTr({ ...tr, to: e.target.value })}>
              <option value="">—</option>
              {active.filter((a) => a.account_no !== tr.from).map((a) => <option key={a.id} value={a.account_no}>{a.account_no} · {a.bank_name || a.name}</option>)}
            </select>
          </label>
          <label>{t('pay.amount')}<input inputMode="decimal" value={tr.amount} onChange={(e) => setTr({ ...tr, amount: e.target.value })} /></label>
          <label>{t('description')}<input value={tr.description} onChange={(e) => setTr({ ...tr, description: e.target.value })} /></label>
          <button type="button" disabled={busy || !tr.from || !tr.to || !(Number(String(tr.amount).replace(',', '.')) > 0)} onClick={transfer}>
            {t('tre.doTransfer')}
          </button>
        </div>
      )}
      {warnNow && (
        <p className={warnNow.blocked ? 'error' : 'aviso'} role="status">
          {warnNow.blocked ? '✕' : '⚠'} {t(`tre.warn.${warnNow.key}`).replace('{x}', m(warnNow.after)).replace('{l}', m(warnNow.limit))}
        </p>
      )}
      {transfers.length === 0 ? <Empty text={t('tre.noTransfers')} /> : (
        <ul className="lista-simple">
          {transfers.map((x) => (
            <li key={x.id}>
              {shortDate(x.transfer_date)} · {label(x.from_account_id)} → {label(x.to_account_id)} · <strong>{m(x.amount)}</strong>
              {x.description && <> · {x.description}</>}
              {x.cancel_entry_id ? <span className="insignia"> {t('cancelled')}</span>
                : !readOnly && <button type="button" className="enlace" disabled={busy} onClick={() => cancel(x.id)}> {t('tre.cancel')}</button>}
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}
