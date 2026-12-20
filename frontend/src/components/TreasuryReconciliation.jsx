import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { workDate } from '../workDate'
import { useNotice } from '../notice'
import { downloadXlsx, fileName } from '../exportXlsx'
import { companyPath } from '../router'
import { STATEMENT_TEMPLATE, parseStatementCsv, selectionState } from '../treasury'
import DateField from './DateField'
import ErrorBox from './ErrorBox'
import Empty from './Empty'
import Link from './Link'
import ReportActions from './ReportActions'

// v0.62.2 · TESORERÍA III (ADR 0071): la conciliación bancaria con extractos de PRÁCTICA (generados con semilla o
// escritos a mano; nunca el fichero de un banco real: ADR 0010). A la izquierda el extracto, a la derecha el Mayor de
// la 572; se emparejan, lo que el banco tiene y la contabilidad no se registra desde aquí, y el estado de conciliación
// explica la diferencia. Se cierra cuando cuadra.
const monthStart = (d) => `${d.slice(0, 7)}-01`
const monthEnd = (d) => { const x = new Date(`${d.slice(0, 7)}-01T00:00:00Z`); x.setUTCMonth(x.getUTCMonth() + 1); x.setUTCDate(0); return x.toISOString().slice(0, 10) }

export default function TreasuryReconciliation({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const m = (v) => money(v, language)
  const today = workDate(company)
  const [banks, setBanks] = useState([])
  const [postAccounts, setPostAccounts] = useState([])
  const [statements, setStatements] = useState([])
  const [current, setCurrent] = useState(null)
  const [lines, setLines] = useState([])
  const [ledger, setLedger] = useState([])
  const [matches, setMatches] = useState({})     // id → { auto, entry_id }
  const [report, setReport] = useState(null)
  const [selBank, setSelBank] = useState([])
  const [selLedger, setSelLedger] = useState([])
  const [form, setForm] = useState(null)          // { mode: 'practice' | 'manual', account_no, from, to, seed, opening, csv }
  const [posting, setPosting] = useState(null)    // { line, account_no, pct }
  const [reason, setReason] = useState(null)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)

  // v0.88.0 · leer (sin tocar el estado) y enseñar, por separado: el efecto solo pone en marcha la lectura
  const readList = () => Promise.all([
    supabase.from('cash_accounts').select('id, active, kind, bank_name, gl_accounts(account_no, name)').eq('company_id', company.id).eq('kind', 'bank'),
    supabase.from('bank_statements').select('id, period_from, period_to, opening_balance, closing_balance, source, seed, status, hidden_differences, closed_at, reopen_reason, gl_accounts(account_no, name)')
      .eq('company_id', company.id).order('period_to', { ascending: false }),
    supabase.from('gl_accounts').select('account_no, name').eq('company_id', company.id).eq('account_type', 'posting').order('account_no'),
  ])
  const loadList = (keep) => readList().then((r) => showList(r, keep))
  function showList([b, s, a], keep) {
    const failed = b.error || s.error || a.error
    if (failed) return setError(failed.message)
    setBanks((b.data ?? []).filter((x) => x.active).map((x) => ({ account_no: x.gl_accounts?.account_no, name: x.bank_name || x.gl_accounts?.name }))
      .sort((p, q) => p.account_no.localeCompare(q.account_no)))
    setStatements(s.data ?? [])
    setPostAccounts((a.data ?? []).filter((x) => /^(6|7|52|17)/.test(x.account_no)))
    const id = keep ?? current?.id ?? s.data?.[0]?.id
    if (id) loadStatement(id, s.data ?? [])
  }
  async function loadStatement(id, list = statements) {
    const [l, g, r, mt] = await Promise.all([
      supabase.from('bank_statement_lines').select('id, line_no, booking_date, value_date, concept, amount, reference, match_id').eq('statement_id', id).order('line_no'),
      supabase.rpc('statement_ledger', { p_statement: id }),
      supabase.rpc('reconciliation_report', { p_statement: id }),
      supabase.from('bank_matches').select('id, auto, entry_id').eq('statement_id', id),
    ])
    const failed = l.error || g.error || r.error || mt.error
    if (failed) return setError(failed.message)
    setCurrent(list.find((x) => x.id === id) ?? null)
    setLines(l.data ?? []); setLedger(g.data ?? []); setReport(r.data)
    setMatches(Object.fromEntries((mt.data ?? []).map((x) => [x.id, x])))
    setSelBank([]); setSelLedger([])
  }
  useEffect(() => { loadList() }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps

  async function run(fn, success) {
    setBusy(true)
    const res = await fn()
    setBusy(false)
    if (res.error) { notice.error(res.error, { company }); return null }
    if (success) notice.success(typeof success === 'function' ? success(res.data) : success)
    return res
  }

  async function create() {
    let res
    if (form.mode === 'practice') {
      res = await run(() => supabase.rpc('generate_practice_statement', { p_company: company.id, p_account_no: form.account_no,
        p_from: form.from, p_to: form.to, p_seed: form.seed ? Number(form.seed) : null }), { title: t('rec.generated') })
    } else {
      const parsed = parseStatementCsv(form.csv)
      if (parsed.errors.length) return notice.error({ message: t('rec.csvErrors').replace('{r}', parsed.errors.map((e) => e.row).join(', ')) }, { company })
      res = await run(() => supabase.rpc('save_statement', { p: { company_id: company.id, account_no: form.account_no, period_from: form.from,
        period_to: form.to, opening_balance: form.opening === '' ? null : Number(String(form.opening).replace(',', '.')), lines: parsed.lines } }),
      { title: t('rec.saved') })
    }
    if (res) { setForm(null); loadList(res.data) }
  }
  const reload = () => loadList(current.id)
  async function auto() {
    const res = await run(() => supabase.rpc('auto_match', { p_statement: current.id }), (n) => ({ title: t('rec.autoDone').replace('{n}', n) }))
    if (res) reload()
  }
  async function match() {
    const res = await run(() => supabase.rpc('match_lines', { p_statement: current.id, p_lines: selBank, p_journal_lines: selLedger }), { title: t('rec.matched') })
    if (res) reload()
  }
  async function unmatch(id) {
    const res = await run(() => supabase.rpc('unmatch', { p_match: id }), { title: t('rec.unmatched') })
    if (res) reload()
  }
  async function postLine() {
    const res = await run(() => supabase.rpc('post_bank_line', { p_line: posting.line.id, p_account_no: posting.account_no,
      p_withholding_pct: Number(String(posting.pct || 0).replace(',', '.')) }), (n) => ({ title: t('rec.posted'), lines: [t('tre.entryNo').replace('{n}', n)] }))
    if (res) { setPosting(null); reload() }
  }
  async function close() {
    const res = await run(() => supabase.rpc('close_reconciliation', { p_statement: current.id }), { title: t('rec.closedOk') })
    if (res) reload()
  }
  async function reopen() {
    const res = await run(() => supabase.rpc('reopen_reconciliation', { p_statement: current.id, p_reason: reason }), { title: t('rec.reopened') })
    if (res) { setReason(null); reload() }
  }
  async function remove() {
    const res = await run(() => supabase.rpc('delete_statement', { p_statement: current.id }), { title: t('rec.deleted') })
    if (res) { setCurrent(null); setLines([]); setLedger([]); setReport(null); loadList(null) }
  }

  const open = current?.status === 'open' && !readOnly
  const sel = selectionState(lines.filter((l) => selBank.includes(l.id)), ledger.filter((l) => selLedger.includes(l.journal_line_id)))
  const toggle = (list, setList, id) => setList(list.includes(id) ? list.filter((x) => x !== id) : [...list, id])

  function exportExcel() {
    const r = report
    downloadXlsx({
      title: `${t('rec.reportTitle')} · ${current.gl_accounts?.account_no} · ${company.name}`,
      subtitle: `${shortDate(current.period_from)} – ${shortDate(current.period_to)} · ${t('rec.practiceLabel')}`,
      sheet: t('rec.sheet'), file: fileName(t('rec.reportTitle'), company.name, current.period_to),
      columns: [{ header: '', key: 'label', type: 'text', width: 52 }, { header: '€', key: 'amount', type: 'money', width: 16 }],
      rows: [
        { label: t('rec.r.bank').replace('{d}', shortDate(current.period_to)), amount: Number(r.bank_closing) },
        { label: t('rec.r.ledgerIn'), amount: Number(r.ledger_in_pending) },
        { label: t('rec.r.ledgerOut'), amount: Number(r.ledger_out_pending) },
        { label: t('rec.r.bankOnly'), amount: -(Number(r.bank_in_pending) + Number(r.bank_out_pending)) },
        { label: t('rec.r.adjusted'), amount: Number(r.adjusted) },
        { label: t('rec.r.books').replace('{d}', shortDate(current.period_to)), amount: Number(r.books) },
        { label: t('rec.r.difference'), amount: Number(r.difference) },
      ],
    })
  }

  return (
    <section className="tarjeta">
      <div className="titulo-informe">
        <h2>{t('rec.title')}</h2>
        {report && <ReportActions onExcel={exportExcel} info={`${company.name} · ${current.gl_accounts?.account_no}`} />}
      </div>
      <p className="ayuda">{t('rec.intro')}</p>
      <ErrorBox error={error} company={company} />

      <div className="fila-formulario">
        <label>{t('rec.statement')}
          <select value={current?.id ?? ''} onChange={(e) => loadStatement(e.target.value)}>
            {statements.length === 0 && <option value="">—</option>}
            {statements.map((s) => (
              <option key={s.id} value={s.id}>
                {s.gl_accounts?.account_no} · {shortDate(s.period_from)} – {shortDate(s.period_to)} · {t(`rec.source.${s.source}`)} · {t(`rec.status.${s.status}`)}
              </option>
            ))}
          </select>
        </label>
        {!readOnly && !form && banks.length > 0 && (
          <>
            <button type="button" className="secundario" onClick={() => setForm({ mode: 'practice', account_no: banks[0].account_no, from: monthStart(today), to: monthEnd(today), seed: '', opening: '', csv: '' })}>
              + {t('rec.newPractice')}
            </button>
            <button type="button" className="secundario" onClick={() => setForm({ mode: 'manual', account_no: banks[0].account_no, from: monthStart(today), to: monthEnd(today), seed: '', opening: '', csv: STATEMENT_TEMPLATE })}>
              + {t('rec.newManual')}
            </button>
          </>
        )}
      </div>
      {banks.length === 0 && <p className="aviso">⚠ {t('rec.noBanks')}</p>}

      {form && (
        <div className="formulario tre-ficha">
          <h4>{t(form.mode === 'practice' ? 'rec.newPractice' : 'rec.newManual')}</h4>
          <label>{t('rec.bank')}
            <select value={form.account_no} onChange={(e) => setForm({ ...form, account_no: e.target.value })}>
              {banks.map((b) => <option key={b.account_no} value={b.account_no}>{b.account_no} · {b.name}</option>)}
            </select>
          </label>
          <label>{t('rec.from')}<DateField value={form.from} company={company} id="conc-desde" onChange={(d) => setForm({ ...form, from: d })} /></label>
          <label>{t('rec.to')}<DateField value={form.to} company={company} id="conc-hasta" onChange={(d) => setForm({ ...form, to: d })} /></label>
          {form.mode === 'practice'
            ? <label>{t('rec.seed')}<input inputMode="numeric" value={form.seed} placeholder={t('rec.seedHint')} onChange={(e) => setForm({ ...form, seed: e.target.value })} /></label>
            : <label>{t('rec.opening')}<input inputMode="decimal" value={form.opening} placeholder={t('rec.openingHint')} onChange={(e) => setForm({ ...form, opening: e.target.value })} /></label>}
          {form.mode === 'manual' && (
            <label className="ancho-completo">{t('rec.csv')}
              <textarea rows={6} value={form.csv} onChange={(e) => setForm({ ...form, csv: e.target.value })} spellCheck={false} />
            </label>
          )}
          <p className="ayuda">{t(form.mode === 'practice' ? 'rec.practiceHelp' : 'rec.manualHelp')}</p>
          <div className="botones">
            <button type="button" disabled={busy || !form.account_no || !form.from || !form.to} onClick={create}>{t(form.mode === 'practice' ? 'rec.generate' : 'rec.saveStatement')}</button>
            <button type="button" className="secundario" onClick={() => setForm(null)}>{t('cancel')}</button>
          </div>
        </div>
      )}

      {!current && !form && <Empty text={t('rec.none')} />}
      {current && report && (
        <>
          <p className="ayuda">
            <strong>{t('rec.practiceLabel')}</strong> · {current.gl_accounts?.account_no} {current.gl_accounts?.name} ·{' '}
            {t('rec.opening')} {m(current.opening_balance)} € · {t('rec.closing')} {m(current.closing_balance)} €
            {current.source === 'practice' && current.hidden_differences != null && <> · {t('rec.hidden').replace('{n}', current.hidden_differences)}</>}
            {current.status === 'closed' && <> · <span className="insignia">✓ {t('rec.status.closed')} {current.closed_at && shortDate(current.closed_at.slice(0, 10))}</span></>}
            {current.reopen_reason && <> · {t('rec.reopenedFor')} «{current.reopen_reason}»</>}
          </p>
          {!report.opening_ok && <p className="aviso">⚠ {t('rec.openingMismatch').replace('{x}', m(report.previous_closing))}</p>}

          {open && (
            <div className="fila-formulario">
              <button type="button" disabled={busy} onClick={auto}>{t('rec.auto')}</button>
              <button type="button" className="secundario" disabled={busy || !sel.ok} onClick={match}>
                {t('rec.match')} {(selBank.length + selLedger.length) > 0 && `(${m(sel.bank)} / ${m(sel.books)})`}
              </button>
              {(selBank.length + selLedger.length) > 0 && !sel.ok && <span className="aviso">{t('rec.selDiff').replace('{x}', m(sel.diff))}</span>}
            </div>
          )}

          <div className="conciliacion">
            <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('rec.bankSide')}>
              <h3>{t('rec.bankSide')}</h3>
              <table className="informe">
                <thead><tr><th className="col-estado" />{open && <th className="col-estado" />}<th className="col-fecha">{t('date')}</th><th>{t('rec.concept')}</th><th className="num">{t('pay.amount')}</th></tr></thead>
                <tbody>
                  {lines.map((l) => (
                    <tr key={l.id} className={l.match_id ? 'emparejada' : ''}>
                      <td title={t(l.match_id ? 'rec.isMatched' : 'rec.isPending')}>{l.match_id ? '✓' : '○'}</td>
                      {open && <td>{!l.match_id && <input type="checkbox" aria-label={l.concept} checked={selBank.includes(l.id)} onChange={() => toggle(selBank, setSelBank, l.id)} />}</td>}
                      <td>{shortDate(l.booking_date)}</td>
                      <td>
                        {l.concept}{l.reference && <small> · {l.reference}</small>}
                        {open && !l.match_id && (
                          <div className="acciones-linea">
                            <button type="button" className="enlace" onClick={() => setPosting({ line: l, account_no: l.amount < 0 ? (postAccounts.find((a) => a.account_no.startsWith('626'))?.account_no ?? '') : (postAccounts.find((a) => a.account_no.startsWith('769'))?.account_no ?? ''), pct: '' })}>
                              {t('rec.post')}
                            </button>
                            {' · '}<Link to={companyPath(company.id, 'payments')} className="enlace">{t(l.amount > 0 ? 'rec.asCollection' : 'rec.asPayment')} →</Link>
                          </div>
                        )}
                        {l.match_id && (
                          <div className="acciones-linea">
                            {matches[l.match_id]?.entry_id ? t('rec.postedHere') : t(matches[l.match_id]?.auto ? 'rec.byAuto' : 'rec.byHand')}
                            {open && !matches[l.match_id]?.entry_id && <> · <button type="button" className="enlace" onClick={() => unmatch(l.match_id)}>{t('rec.unmatch')}</button></>}
                          </div>
                        )}
                      </td>
                      <td className="num">{m(l.amount)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('rec.booksSide')}>
              <h3>{t('rec.booksSide')}</h3>
              <table className="informe">
                <thead><tr><th className="col-estado" />{open && <th className="col-estado" />}<th className="col-fecha">{t('date')}</th><th>{t('rec.entry')}</th><th className="num">{t('pay.amount')}</th></tr></thead>
                <tbody>
                  {ledger.length === 0 && <tr><td colSpan={5} className="ayuda">{t('rec.noLedger')}</td></tr>}
                  {ledger.map((l) => (
                    <tr key={l.journal_line_id} className={l.match_id ? 'emparejada' : l.posting_date < current.period_from ? 'transito' : ''}>
                      <td title={t(l.match_id ? 'rec.isMatched' : 'rec.isPending')}>{l.match_id ? '✓' : '○'}</td>
                      {open && <td>{!l.match_id && <input type="checkbox" aria-label={l.description} checked={selLedger.includes(l.journal_line_id)} onChange={() => toggle(selLedger, setSelLedger, l.journal_line_id)} />}</td>}
                      <td>{shortDate(l.posting_date)}</td>
                      <td>{l.entry_no ? `${t('rec.entryShort')} ${l.entry_no} · ` : ''}{l.description}{l.posting_date < current.period_from && <small> · {t('rec.previous')}</small>}</td>
                      <td className="num">{m(l.amount)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>

          {posting && (
            <div className="formulario tre-ficha">
              <h4>{t('rec.postTitle').replace('{c}', posting.line.concept).replace('{x}', m(posting.line.amount))}</h4>
              <label>{t('rec.account')}
                <select value={posting.account_no} onChange={(e) => setPosting({ ...posting, account_no: e.target.value })}>
                  <option value="">—</option>
                  {postAccounts.map((a) => <option key={a.account_no} value={a.account_no}>{a.account_no} · {a.name}</option>)}
                </select>
              </label>
              {posting.line.amount > 0 && (
                <label>{t('rec.withholding')}<input inputMode="decimal" value={posting.pct} placeholder="19" onChange={(e) => setPosting({ ...posting, pct: e.target.value })} /></label>
              )}
              <p className="ayuda">{t(posting.line.amount < 0 ? 'rec.postHelpOut' : 'rec.postHelpIn')}</p>
              <div className="botones">
                <button type="button" disabled={busy || !posting.account_no} onClick={postLine}>{t('rec.postDo')}</button>
                <button type="button" className="secundario" onClick={() => setPosting(null)}>{t('cancel')}</button>
              </div>
            </div>
          )}

          <h3>{t('rec.reportTitle')}</h3>
          <table className="informe estado-conciliacion">
            <tbody>
              <tr><th scope="row">{t('rec.r.bank').replace('{d}', shortDate(current.period_to))}</th><td className="num">{m(report.bank_closing)}</td></tr>
              <tr><th scope="row">{t('rec.r.ledgerIn')}</th><td className="num">{m(report.ledger_in_pending)}</td></tr>
              <tr><th scope="row">{t('rec.r.ledgerOut')}</th><td className="num">{m(report.ledger_out_pending)}</td></tr>
              <tr><th scope="row">{t('rec.r.bankOnly')}</th><td className="num">{m(-(Number(report.bank_in_pending) + Number(report.bank_out_pending)))}</td></tr>
              <tr className="total"><th scope="row">{t('rec.r.adjusted')}</th><td className="num">{m(report.adjusted)}</td></tr>
              <tr className="total"><th scope="row">{t('rec.r.books').replace('{d}', shortDate(current.period_to))}</th><td className="num">{m(report.books)}</td></tr>
              <tr className={report.balanced ? '' : 'importe-error'}>
                <th scope="row">{t('rec.r.difference')}</th>
                <td className="num">{report.balanced ? '✓ 0,00' : `✕ ${m(report.difference)}`}</td>
              </tr>
            </tbody>
          </table>
          <p className={report.can_close ? 'exito' : 'ayuda'} role="status">
            {current.status === 'closed' ? `✓ ${t('rec.isClosed')}`
              : report.bank_unmatched > 0 ? `○ ${t('rec.pendingBank').replace('{n}', report.bank_unmatched)}`
              : report.balanced ? `✓ ${t('rec.ready')}` : `✕ ${t('rec.notBalanced')}`}
          </p>
          {!readOnly && (
            <div className="botones">
              {current.status === 'open' && <button type="button" disabled={busy || !report.can_close} onClick={close}>{t('rec.close')}</button>}
              {current.status === 'closed' && reason === null && <button type="button" className="secundario" onClick={() => setReason('')}>{t('rec.reopen')}</button>}
              {current.status === 'open' && <button type="button" className="secundario" disabled={busy} onClick={remove}>{t('rec.delete')}</button>}
            </div>
          )}
          {reason !== null && (
            <div className="formulario fila-formulario">
              <label>{t('rec.reopenReason')}<input value={reason} onChange={(e) => setReason(e.target.value)} /></label>
              <button type="button" disabled={busy || !reason.trim()} onClick={reopen}>{t('rec.reopen')}</button>
              <button type="button" className="secundario" onClick={() => setReason(null)}>{t('cancel')}</button>
            </div>
          )}
        </>
      )}
    </section>
  )
}
