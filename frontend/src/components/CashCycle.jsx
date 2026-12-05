import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money } from '../format'
import { cyclePhases } from '../horizontal'

// v0.65.0 · EL CICLO DEL DINERO (ADR 0076, H2–H4): el periodo medio de maduración en una línea de tiempo (cuántos días
// tarda un euro en volver a la caja) y las necesidades operativas de fondos (NOF) frente al fondo de maniobra.
// Lo calcula erp.cash_cycle con saldos medios ((apertura + a la fecha) / 2) y los días del periodo.
export default function CashCycle({ company, year }) {
  const { t, language } = useI18n()
  const [c, setC] = useState(null)
  const [error, setError] = useState('')
  const days = (v) => (v == null ? '—' : `${Number(v).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { maximumFractionDigits: 1 })} ${t('cyc.days')}`)
  const m = (v) => `${money(v, language)} €`

  useEffect(() => {
    supabase.rpc('cash_cycle', { p_company: company.id, p_year: Number(year), p_to_date: null })
      .then(({ data, error: e }) => { setError(e ? e.message : ''); setC(e ? null : data) })
  }, [company.id, year])

  if (error) return null           // el bloque no debe impedir ver los ratios
  if (!c) return null
  const phases = cyclePhases(c)
  const total = phases.reduce((s, p) => s + p.days, 0)
  const pay = Number(c.pm_payment ?? 0)
  const scale = Math.max(total, pay, 1)
  const gap = Number(c.fm_minus_nof)

  return (
    <section className="tarjeta ciclo-dinero">
      <h3>{t('cyc.title')}</h3>
      <p className="ayuda">{t('cyc.intro')}</p>

      {phases.length > 0 ? (
        <div className="linea-ciclo" role="img" aria-label={t('cyc.timeline')}>
          <div className="tramos">
            {phases.map((p) => (
              <div key={p.key} className={`tramo ${p.key}`} style={{ width: `${(p.days / scale) * 100}%` }}
                   title={`${t(`cyc.phase.${p.key}`)}: ${days(p.days)}`}>
                <span>{t(`cyc.phase.${p.key}`)}</span><strong>{days(p.days)}</strong>
              </div>
            ))}
          </div>
          {pay > 0 && (
            <div className="tramos">
              <div className="tramo payment" style={{ width: `${(pay / scale) * 100}%` }} title={`${t('cyc.phase.payment')}: ${days(pay)}`}>
                <span>{t('cyc.phase.payment')}</span><strong>{days(pay)}</strong>
              </div>
            </div>
          )}
        </div>
      ) : <p className="ayuda">{t('cyc.noData')}</p>}

      <ul className="cifras-efectos">
        <li><span>{t('cyc.economic')}</span><strong>{days(c.pmm_economic)}</strong></li>
        <li><span>{t('cyc.financial')}</span><strong>{days(c.pmm_financial)}</strong></li>
        <li><span>{t('cyc.nof')}</span><strong>{m(c.nof)}</strong></li>
        <li><span>{t('cyc.fm')}</span><strong>{m(c.fm)}</strong></li>
      </ul>
      <p className={gap >= 0 ? 'cuadre ok' : 'aviso-reves'}>
        {gap >= 0 ? `✓ ${t('cyc.covered').replace('{a}', m(gap))}` : `⚠ ${t('cyc.short').replace('{a}', m(-gap))}`}
      </p>
      <p className="ayuda">
        {t(c.industrial ? 'cyc.howIndustrial' : 'cyc.howTrade')} {!c.with_opening && t('cyc.noOpening')} {t('cyc.nofHow')}
      </p>
    </section>
  )
}
