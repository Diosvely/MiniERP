import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { workQuarter, workYear } from '../workDate'
import { money } from '../format'
import { downloadXlsx, fileName } from '../exportXlsx'
import { annualTotals, bridge, countRecipients } from '../withholdings'
import ErrorBox from './ErrorBox'
import ReportActions from './ReportActions'

// Casillas del borrador: modelo 111 (actividades económicas, dinerarias) y modelo 115 (alquileres)
const BOXES = { 111: ['07', '08', '09'], 115: ['01', '02', '03'] }

// v1.21.9 · La retención de una persona y la de la nómina se declaran cuando se pagan; la de una sociedad que alquila, con su factura (ADR 0140).
// Lo retenido y aún sin pagar va aparte, y hay un resumen anual por perceptor para el 190 y el 180.
// Retenciones IRPF del trimestre: practicadas (las ingresa la empresa: 111 / 115) y soportadas (pagos a cuenta)
// Como el informe de retenciones de un programa contable o el informe de retenciones de un ERP grande
export default function Withholdings({ company }) {
  const { t, language } = useI18n()
  const [years, setYears] = useState([])
  const [year, setYear] = useState(() => workYear(company))   // año de la fecha de trabajo
  const [quarter, setQuarter] = useState(() => workQuarter(company))
  const [summary, setSummary] = useState([])
  const [detail, setDetail] = useState([])
  const [waiting, setWaiting] = useState([])
  const [manual, setManual] = useState(null)
  const [annual, setAnnual] = useState([])
  const [tab, setTab] = useState('quarter')
  const [error, setError] = useState('')

  const m = (v) => money(v, language)
  const pct = (v) => `${Number(v).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES')} %`

  useEffect(() => {
    supabase.from('fiscal_years').select('year').eq('company_id', company.id).order('year')
      .then(({ data, error }) => {
        if (error) return setError(error.message)
        setYears(data.map((r) => r.year))
        if (data.length && !data.some((r) => r.year === Number(year))) setYear(data[data.length - 1].year)
      })
  }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps -- solo al cambiar de empresa: elegir otro año no vuelve a pedir la lista

  useEffect(() => {
    let alive = true
    const y = Number(year), q = Number(quarter), year4 = tab === 'annual'
    const from = year4 ? `${y}-01-01` : `${y}-${String(q * 3 - 2).padStart(2, '0')}-01`
    const to = year4 ? `${y}-12-31` : `${y}-${['03-31', '06-30', '09-30', '12-31'][q - 1]}`
    const at = { p_company: company.id, p_year: y }
    Promise.all([
      year4 ? supabase.rpc('withholding_annual', at) : supabase.rpc('withholding_detail', { ...at, p_quarter: q }),
      supabase.rpc('withholding_waiting', { p_company: company.id, p_date: to }),
      supabase.rpc('withholding_manual', { p_company: company.id, p_from: from, p_to: to }),
      year4 ? { data: [] } : supabase.rpc('withholding_summary', { ...at, p_quarter: q }),
    ]).then(([d, w, x, sum]) => {
      if (!alive) return
      const failed = d.error || w.error || x.error || sum.error
      if (failed) return setError(failed.code === 'PGRST202' ? t('wh.dbMissing') : failed.message)
      setError(''); setSummary(sum.data); setWaiting(w.data); setManual(x.data?.[0] ?? null)
      if (year4) setAnnual(d.data); else setDetail(d.data)
    })
    return () => { alive = false }
  }, [company.id, year, quarter, tab])   // eslint-disable-line react-hooks/exhaustive-deps -- t solo cambia con el idioma

  const withheld = summary.filter((r) => r.side === 'withheld')
  const suffered = summary.filter((r) => r.side === 'suffered')
  const forms = [...new Set(withheld.map((r) => r.form))]
  const total = (rows, f) => rows.reduce((s, r) => s + Number(r[f]), 0)

  return (
    <>
      <section className="tarjeta">
        <h2>{t('withholdingsTitle')}</h2>
        <p className="ayuda">{t('withholdingsIntro')}</p>
        <div className="pestanas" role="group" aria-label={t('withholdingsTitle')}>
          {['quarter', 'annual'].map((x) => (
            <button key={x} type="button" className={tab === x ? 'activa' : ''} aria-pressed={tab === x} onClick={() => setTab(x)}>
              {t(`wh.tab.${x}`)}<small>{t(`wh.tabSub.${x}`)}</small>
            </button>))}
        </div>
        <div className="rejilla-tres">
          <label>{t('year')}
            <select value={year} onChange={(e) => setYear(e.target.value)}>
              {years.map((y) => <option key={y} value={y}>{y}</option>)}
            </select>
          </label>
          {tab === 'quarter' && <label>{t('quarter')}
            <select value={quarter} onChange={(e) => setQuarter(e.target.value)}>
              {[1, 2, 3, 4].map((q) => <option key={q} value={q}>{q}T</option>)}
            </select>
          </label>}
        </div>
        <ErrorBox error={error} company={company} />
      </section>

      {tab === 'annual' && ['190', '180'].map((form) => <Annual key={form} form={form} rows={annual.filter((r) => r.form === form)} year={year} company={company} m={m} pct={pct} t={t} />)}

      {/* Retenciones practicadas: un borrador por modelo */}
      {tab === 'quarter' && <section className="tarjeta">
        <h2>{t('withheldTitle')}</h2>
        {forms.length === 0 && <p className="ayuda">{t('noWithholdings')}</p>}
        {forms.map((form) => {
          const rows = withheld.filter((r) => r.form === form)
          const [b1, b2, b3] = BOXES[form] ?? ['', '', '']
          return (
            <div key={form} className="modelo-retenciones">
              <h3>{t('form')} {form} · {t(`withholdingForm.${form}`)}</h3>
              <p className="ayuda">{form === '111' && rows.some((r) => r.withholding_code === 'payroll') ? t('formBoxes111')
                : t('formBoxes').replace('{a}', b1).replace('{b}', b2).replace('{c}', b3)}</p>
              <div className="tabla-ancha">
              <table>
                <thead>
                  <tr>
                    <th>IRPF</th><th className="num">{t('recipients')}</th>
                    <th className="num">{t('taxBase')}</th><th className="num">{t('withheldAmount')}</th>
                  </tr>
                </thead>
                <tbody>
                  {rows.map((r) => (
                    <tr key={r.withholding_code}>
                      <td>{r.withholding_code === 'payroll' ? t('payrollRow') : pct(r.rate_pct)}</td><td className="num">{r.recipients}</td>
                      <td className="num">{m(r.base)}</td><td className="num">{m(r.amount)}</td>
                    </tr>
                  ))}
                  <tr className="total">
                    <td>{t('total')}</td>
                    <td className="num">{countRecipients(detail, rows, form)}</td>
                    <td className="num">{m(total(rows, 'base'))}</td><td className="num">{m(total(rows, 'amount'))}</td>
                  </tr>
                </tbody>
              </table>
              </div>
            </div>
          )
        })}
        <p className="ayuda">{t('withholdingPaymentHelp')}</p>
        <p className="ayuda">{t('payrollWithholdingHelp')}</p>
        {detail.some((d) => d.unknown_legal_form) && <p className="aviso">⚠ {t('wh.unknownForm')}</p>}
      </section>}

      {/* Lo que está en la 4751 y todavía no toca declarar, y lo que se metió con un asiento */}
      {(waiting.length > 0 || Number(manual?.entries) > 0) && (
        <section className="tarjeta">
          <h2>{t('wh.waitingTitle')}</h2>
          {Number(manual?.entries) > 0 && <p className="aviso">⚠ {t('wh.manual').replace('{n}', manual.entries).replace('{m}', m(manual.amount))}</p>}
          {waiting.length > 0 && <>
            <p className="ayuda">{t('wh.waitingHelp')}</p>
            <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('wh.waitingTitle')}>
              <table>
                <thead><tr><th scope="col">{t('tf.form')}</th><th scope="col">{t('wh.document')}</th><th scope="col">{t('wh.recipient')}</th><th scope="col">{t('date')}</th><th scope="col" className="num">{t('withheldAmount')}</th></tr></thead>
                <tbody>
                  {waiting.map((w) => (
                    <tr key={w.doc_id}><td>{w.form}</td><td>{w.source === 'payroll' ? `${t('wh.payroll')} ${w.doc_no}` : w.doc_no}</td><td>{w.recipient ?? '—'}</td><td>{w.posting_date}</td><td className="num">{m(w.amount)}</td></tr>))}
                  <tr className="total"><td colSpan={4}>{t('total')}</td><td className="num">{m(bridge(waiting))}</td></tr>
                </tbody>
              </table>
            </div>
          </>}
        </section>
      )}

      {/* Retenciones soportadas: nos las retienen los clientes (pago a cuenta del Impuesto sobre Sociedades) */}
      {tab === 'quarter' && <section className="tarjeta">
        <h2>{t('sufferedTitle')}</h2>
        <p className="ayuda">{t('sufferedHelp')}</p>
        {suffered.length === 0 ? <p className="ayuda">{t('noWithholdings')}</p> : (
          <table>
            <tbody>
              {suffered.map((r) => (
                <tr key={r.withholding_code}>
                  <td>IRPF {pct(r.rate_pct)}</td><td className="num">{m(r.base)}</td><td className="num">{m(r.amount)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>}

      {tab === 'quarter' && <section className="tarjeta">
        <h2>{t('withholdingDetail')} ({detail.length})</h2>
        {detail.length === 0 && <p className="ayuda">{t('noWithholdings')}</p>}
        <ul>
          {detail.map((d) => (
            <li key={`${d.doc_id}-${d.event_date}-${d.withholding_code}`}>
              <strong>
                <span className="codigo">{d.source === 'payroll' ? `${t('wh.payroll')} ${d.doc_no}` : d.doc_no}</span>
                {d.source === 'payroll' ? `${t('recipients')}: ${d.recipients}` : d.recipient}
                <span className="insignia">{d.side === 'withheld' ? `${t('form')} ${d.form}` : t('suffered')}</span>
              </strong>
              <span>
                {t(`wh.basis.${d.basis}`).replace('{d}', d.event_date)} · {d.source === 'payroll' ? '' : `${d.tax_id ?? '—'} · IRPF ${pct(d.rate_pct)} · `}{t('base')} {m(d.base)}
                {' · '}<strong>{m(d.amount)}</strong> · {t('entry')} {d.entry_no}
              </span>
            </li>
          ))}
        </ul>
      </section>}
    </>
  )
}

// El resumen anual de un modelo, perceptor a perceptor: 190 (trabajo y profesionales) o 180 (alquileres)
function Annual({ form, rows, year, company, m, pct, t }) {
  const total = annualTotals(rows)
  const title = `${t('form')} ${form} · ${t(`wh.annual.${form}`)}`
  const kind = (r) => t(`wh.kind.${r.kind}`) + (r.rate_pct == null ? '' : ` · ${pct(r.rate_pct)}`)
  const excel = () => downloadXlsx({
    title: `${title} · ${company.name}`, subtitle: String(year), sheet: form, file: fileName(t('form'), form, company.name, String(year)),
    columns: [{ header: t('wh.recipient'), key: 'recipient', type: 'text', width: 34 }, { header: t('tf.col.vat'), key: 'tax_id', type: 'text', width: 14 }, { header: t('wh.type'), key: 'type', type: 'text', width: 24 },
      { header: t('taxBase'), key: 'base', type: 'money' }, ...[1, 2, 3, 4].map((q) => ({ header: `${q}T`, key: `q${q}`, type: 'money' })), { header: t('withheldAmount'), key: 'amount', type: 'money' }],
    rows: rows.map((r) => ({ ...r, type: kind(r) })),
  })
  return (
    <section className="tarjeta">
      <h2>{title} · {year}</h2>
      <p className="ayuda">{t(`wh.annualHelp.${form}`)}</p>
      {rows.length === 0 ? <p className="ayuda">{t('wh.noAnnual')}</p> : (
        <>
          {rows.some((r) => r.missing_tax_id && r.kind !== 'payroll') && <p className="aviso">⚠ {t('wh.noTaxId')}</p>}
          <ReportActions info={`${company.name} · ${title} · ${year}`} onExcel={excel} />
          <div className="tabla-ancha" tabIndex={0} role="region" aria-label={title}>
            <table className="casillas">
              <thead><tr><th scope="col">{t('wh.recipient')}</th><th scope="col">{t('tf.col.vat')}</th><th scope="col">{t('wh.type')}</th><th scope="col" className="num">{t('taxBase')}</th>
                {[1, 2, 3, 4].map((q) => <th key={q} scope="col" className="num">{q}T</th>)}<th scope="col" className="num">{t('withheldAmount')}</th></tr></thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={`${r.recipient_key}-${r.kind}-${r.rate_pct}`}><td>{r.recipient}</td><td>{r.tax_id ?? '—'}</td><td>{kind(r)}</td><td className="num">{m(r.base)}</td>
                    {[1, 2, 3, 4].map((q) => <td key={q} className="num">{m(r[`q${q}`])}</td>)}<td className="num"><strong>{m(r.amount)}</strong></td></tr>))}
                <tr className="total"><td colSpan={3}>{t('total')} · {t('recipients')}: {total.recipients}</td><td className="num">{m(total.base)}</td>
                  {[1, 2, 3, 4].map((q) => <td key={q} className="num">{m(total[`q${q}`])}</td>)}<td className="num">{m(total.amount)}</td></tr>
              </tbody>
            </table>
          </div>
        </>
      )}
    </section>
  )
}
