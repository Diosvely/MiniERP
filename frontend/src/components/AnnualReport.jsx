import { useEffect, useState } from 'react'
import { Printer } from 'lucide-react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { workYear } from '../workDate'
import { useNotice } from '../notice'
import ErrorBox from './ErrorBox'
import { EQUITY, FIN_ASSETS, FIN_LIABILITIES, FIXED_ASSETS, NOTE_KEYS, TEXT_ONLY, assetMoves, credit, debit, equityClosing, flow } from '../annualReport'

// v0.65.1 · LA MEMORIA DE LAS CUENTAS ANUALES, modelo PYMES (ADR 0077, H5). Cada nota tiene lo que el ERP rellena solo
// (erp.memory_data) y lo que escribe el alumno (erp.memory_notes, por ejercicio). Se imprime o se guarda en PDF desde el
// navegador. Datos ficticios.
export default function AnnualReport({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [years, setYears] = useState([])
  const [year, setYear] = useState(() => workYear(company))
  const [d, setD] = useState(null)
  const [notes, setNotes] = useState({})
  const [editing, setEditing] = useState(null)   // { key, text }
  const [error, setError] = useState('')
  const m = (v) => (Number(v) < 0 ? `(${money(-v, language)})` : money(v, language))

  useEffect(() => {
    supabase.from('fiscal_years').select('year').eq('company_id', company.id).order('year')
      .then(({ data, error: e }) => {
        if (e) return setError(e.message)
        setYears(data.map((r) => r.year))
        if (data.length && !data.some((r) => r.year === Number(year))) setYear(data[data.length - 1].year)
      })
  }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps

  async function load() {
    const [a, b] = await Promise.all([
      supabase.rpc('memory_data', { p_company: company.id, p_year: Number(year) }),
      supabase.from('memory_notes').select('note_key, body').eq('company_id', company.id).eq('year', Number(year)),
    ])
    if (a.error || b.error) return setError((a.error || b.error).message)
    setError(''); setD(a.data); setNotes(Object.fromEntries((b.data ?? []).map((n) => [n.note_key, n.body])))
  }
  useEffect(() => { load() }, [company.id, year])   // eslint-disable-line react-hooks/exhaustive-deps

  async function save() {
    const { error: e } = await supabase.rpc('save_memory_note', { p_company: company.id, p_year: Number(year), p_key: editing.key, p_body: editing.text })
    if (e) return notice.error(e, { company })
    notice.success({ title: t('mem.saved').replace('{n}', t(`mem.note.${editing.key}`)) })
    setEditing(null)
    load()
  }

  // v0.98.0 · un hecho con sus cifras debajo: en el móvil se lee entero, sin desplazar una tabla
  const figures = (key, title, pairs) => (
    <p key={key}><strong>{title}</strong><br />{pairs.map(([k, v]) => `${t(`mem.col.${k}`)}: ${m(v)}`).join(' · ')}</p>)
  const table = (head, rows) => (
    <div className="tabla-ancha"><table className="informe">
      <thead><tr>{head.map((h, i) => <th key={i} className={i ? 'num' : ''}>{h}</th>)}</tr></thead>
      <tbody>{rows.map((r, i) => <tr key={i}>{r.map((c, j) => <td key={j} className={j ? 'num' : ''}>{j && typeof c === 'number' ? m(c) : c}</td>)}</tr>)}</tbody>
    </table></div>
  )

  function auto(key) {
    if (!d) return null
    const pg = d.pyg ?? {}
    switch (key) {
      case 'basis': return <p>{t('mem.auto.basis').replace('{from}', shortDate(d.starting_date)).replace('{to}', shortDate(d.ending_date))
        .replace('{cur}', d.company?.currency ?? 'EUR')}</p>
      // v0.98.0 · las cifras del año anterior, tal como se declararon, y lo que cambiaría en ellas
      case 'comparatives': {
        const rs = (d.restatements ?? []).filter((x) => x.restate)
        const es = d.estimates ?? []
        if (rs.length + es.length === 0) return <p>{t('mem.auto.noRestatements')}</p>
        return (<>
          {rs.length > 0 && <p>{t('mem.auto.restated')}</p>}
          {rs.map((x) => figures(x.code, `${t(`rst.kind.${x.kind}`)} · ${x.affected_year} · ${x.description}`,
            [['gross', x.gross], ['tax', -x.tax], ['reserves', x.net]]))}
          {es.map((x) => <p key={`${x.asset}${x.date}`}>{t('mem.auto.estimate').replace('{a}', x.asset).replace('{d}', shortDate(x.date))
            .replace('{o}', m(x.old_monthly)).replace('{n}', m(x.new_monthly)).replace('{r}', x.reason)}</p>)}
        </>)
      }
      case 'subsequent': {
        const ev = d.subsequent ?? []
        return (<>
          {ev.length === 0 && <p>{t('mem.auto.noSubsequent')}</p>}
          {ev.map((x) => (
            <p key={`${x.date}${x.description}`}><strong>{shortDate(x.date)} · {x.description}.</strong>{' '}
              {t(`mem.auto.subsequent.${x.kind}`).replace('{m}', m(x.effect)).replaceAll('{y}', d.year)}{x.partner && ` ${x.partner}.`}{x.notes && ` ${x.notes}`}</p>))}
          {d.formulated_on && <p>{t('mem.auto.formulated').replace('{d}', shortDate(d.formulated_on))}</p>}
        </>)
      }
      case 'related': {
        const rel = d.related ?? []
        if (rel.length === 0) return <p>{t('mem.auto.noRelated')}</p>
        return (<>
          {rel.flatMap((p) => p.operations.map((o) => figures(o.invoice_id, `${p.name} · ${t(`rel.relationIs.${p.relation}`)} · ${o.description || o.invoice_no}`,
            [['price', o.price], ['fair', o.fair_value], ['reserves', o.type === 'purchase' ? -o.difference : o.difference]])))}
          <p>{t('mem.auto.related')}</p>
          {rel.filter((p) => p.over_threshold).map((p) => <p key={p.partner_id} className="aviso">⚠ {t('mem.auto.threshold').replace('{p}', p.name).replace('{m}', m(p.threshold))}</p>)}
        </>)
      }
      case 'result': return (<>
        {table([t('mem.col.base'), t('mem.col.amount')], [[t('mem.auto.resultOfYear'), Number(d.result)]])}
        {d.distribution.length
          ? table([t('mem.col.application'), t('mem.col.amount')], d.distribution.map((x) => [`${x.account_no} · ${x.name}`, Number(x.amount)]))
          : <p className="ayuda">{t('mem.auto.noDistribution')}</p>}
      </>)
      case 'fixed_assets': return table([t('mem.col.item'), t('mem.col.opening'), t('mem.col.in'), t('mem.col.out'), t('mem.col.closing')],
        FIXED_ASSETS.map(([k, p, contra]) => { const x = assetMoves(d, p, contra); return [t(`mem.fa.${k}`), x.opening, x.in, x.out, x.closing] }))
      case 'fin_assets': return table([t('mem.col.item'), t('mem.col.closing')], FIN_ASSETS.map(([k, p]) => [t(`mem.fin.${k}`), debit(d, p)]))
      case 'fin_liabilities': return table([t('mem.col.item'), t('mem.col.long'), t('mem.col.short')],
        FIN_LIABILITIES.map(([k, lp, cp]) => [t(`mem.liab.${k}`), credit(d, lp), credit(d, cp)]))
      case 'equity': return table([t('mem.col.item'), t('mem.col.opening'), t('mem.col.closing')],
        EQUITY.map(([k, p]) => [t(`mem.eq.${k}`), credit(d, p, 'opening'), equityClosing(d, k, p)]))
      case 'tax': return table([t('mem.col.item'), t('mem.col.amount')], [
        [t('mem.tax.before'), Number(pg.PC ?? 0)], [t('mem.tax.expense'), Number(pg.P18 ?? 0)], [t('mem.tax.result'), Number(pg.PD ?? 0)],
        [t('mem.tax.payable'), credit(d, ['4752'])], [t('mem.tax.withheld'), debit(d, ['473'])],
        [t('mem.tax.deferredAsset'), debit(d, ['474'])], [t('mem.tax.deferredLiability'), credit(d, ['479'])]])
      case 'income': return table([t('mem.col.item'), t('mem.col.amount')], [
        [t('mem.inc.goods'), flow(d, ['600', '61'])], [t('mem.inc.materials'), flow(d, ['601', '602'])],
        [t('mem.inc.wages'), flow(d, ['640', '641'])], [t('mem.inc.social'), flow(d, ['642', '643', '644', '649'])],
        [t('mem.inc.sales'), Number(pg.P1 ?? 0)]])
      case 'grants': return table([t('mem.col.item'), t('mem.col.opening'), t('mem.col.closing')], [
        [t('mem.grants.equity'), credit(d, ['130', '131', '132'], 'opening'), credit(d, ['130', '131', '132'])],
        [t('mem.grants.income'), '', -flow(d, ['746', '747'])]])
      case 'other': return <p>{t('mem.auto.staff').replace('{n}', Number(d.staff_avg).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES'))}</p>
      case 'payment_period': {
        const dd = (v) => (v == null ? '—' : `${Number(v).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES')} ${t('cyc.days')}`)
        return table([t('mem.col.item'), t('mem.col.days'), t('mem.col.amount')], [
          [t('mem.pmp.paid'), dd(d.pmp.paid_ratio), Number(d.pmp.paid)],
          [t('mem.pmp.pending'), dd(d.pmp.pending_ratio), Number(d.pmp.pending)],
          [t('mem.pmp.days'), dd(d.pmp.days), '']])
      }
      default: return null
    }
  }

  return (
    <section className="tarjeta memoria">
      <div className="titulo-informe">
        <h2>{t('mem.title')} {year}</h2>
        <div className="acciones-informe">
          <button type="button" className="secundario" onClick={() => window.print()}><Printer size={16} aria-hidden="true" /> {t('print')}</button>
        </div>
      </div>
      <p className="ayuda">{t('mem.intro')}</p>
      <div className="rejilla-tres">
        <label>{t('year')}
          <select value={year} onChange={(e) => setYear(e.target.value)}>{years.map((y) => <option key={y} value={y}>{y}</option>)}</select>
        </label>
      </div>
      <ErrorBox error={error} company={company} />
      {d && (
        <>
          <p className="solo-impresion">{d.company?.name} · {d.company?.vat_no ?? ''} · {t('mem.title')} {year}</p>
          {NOTE_KEYS.map((key, i) => (
            <article key={key} className="nota-memoria">
              <h3>{i + 1}. {t(`mem.note.${key}`)}</h3>
              {auto(key)}
              {editing?.key === key ? (
                <div className="nota-editar">
                  <textarea rows={5} value={editing.text} aria-label={t(`mem.note.${key}`)} placeholder={t(`mem.hint.${key}`)}
                            onChange={(e) => setEditing({ key, text: e.target.value })} />
                  <div className="botones">
                    <button type="button" onClick={save}>{t('mem.save')}</button>
                    <button type="button" className="secundario" onClick={() => setEditing(null)}>{t('cancel')}</button>
                  </div>
                </div>
              ) : (
                <>
                  {notes[key] ? <p className="texto-nota">{notes[key]}</p>
                    : TEXT_ONLY.includes(key) && <p className="ayuda">{t(`mem.hint.${key}`)}</p>}
                  {!readOnly && (
                    <button type="button" className="enlace nota-editar" onClick={() => setEditing({ key, text: notes[key] ?? '' })}>
                      {notes[key] ? t('mem.edit') : t('mem.write')}
                    </button>
                  )}
                </>
              )}
            </article>
          ))}
          <p className="ayuda">{t('mem.footer')}</p>
        </>
      )}
    </section>
  )
}
