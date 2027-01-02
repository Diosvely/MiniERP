import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import DateField from './DateField'
import { CAUSES } from '../creditMemo'

// v1.21.6 · rectificativa recibida: por qué se rectifica y cuándo llegó. Avisa si cae en otro trimestre; no mueve nada (ADR 0137)
export default function CreditMemoPeriod({ company, cause, receivedOn, postingDate, corrected, onCause, onReceived }) {
  const { t } = useI18n()
  const [period, setPeriod] = useState(null)
  const asked = cause ? [cause, receivedOn, postingDate, corrected].join('/') : ''
  useEffect(() => {
    if (!asked) return undefined
    let alive = true
    supabase.rpc('credit_memo_period', { p_company: company.id, p_cause: cause, p_received: receivedOn, p_posting: postingDate, p_corrected: corrected || null })
      .then(({ data }) => { if (alive) setPeriod(data ? { ...data, asked } : null) })
    return () => { alive = false }
  }, [asked, company.id])   // eslint-disable-line react-hooks/exhaustive-deps -- «asked» junta las cuatro cosas que se preguntan
  const now = period?.asked === asked ? period : null
  const fill = (key) => t(key).replaceAll('{d}', `${now.due_quarter}T ${now.due_year}`).replaceAll('{p}', `${now.posting_quarter}T ${now.posting_year}`)

  return (
    <>
      <div className="rejilla-cabecera">
        <label>{t('txe.cause')}
          <select value={cause} onChange={(e) => onCause(e.target.value)}>
            <option value="">{t('txe.chooseCause')}</option>
            {CAUSES.map((c) => <option key={c} value={c}>{t(`txe.causes.${c}`)}</option>)}
          </select>
        </label>
        <label>{t('txe.received')}
          <DateField value={receivedOn} company={company} id="factura-recepcion" onChange={onReceived} />
        </label>
      </div>
      {!cause && <p className="ayuda">{t('txe.help')}</p>}
      {now && (
        <div className={now.ok && now.rule !== 'amend' ? 'ayuda' : 'avisos-operacion'} role="note">
          <p>{t(`txe.rule.${now.rule}`)}</p>
          {now.due_quarter == null ? <p>⚠ {t('txe.unknown')}</p>
            : now.ok ? <p>✓ {fill('txe.ok')}</p>
            : <p>⚠ {fill('txe.wrong')}{now.settled && <> {fill('txe.settled')}</>}</p>}
        </div>
      )}
    </>
  )
}
