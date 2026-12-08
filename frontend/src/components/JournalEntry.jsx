import { useI18n } from '../i18n'
import { ENTRY, amount, entryTotals } from '../landing'

// v0.67.0 · «Cuaderno contable»: un asiento del libro diario dibujado con código en la portada. Es la firma visual de la
// página (Debe / Haber que cuadran). Datos FICTICIOS: una compra de mercaderías con IVA; no sale de ninguna empresa.
export default function JournalEntry() {
  const { t, language } = useI18n()
  const totals = entryTotals()
  const date = new Date(ENTRY.date).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { day: 'numeric', month: 'short', year: 'numeric' })
  const cell = (v) => (v ? amount(v, language) : '')
  return (
    <figure className="asiento-portada">
      <figcaption>
        <span className="asiento-numero">{t('landingEntry.number').replace('{n}', ENTRY.number)} · {date}</span>
        <strong>{t('landingEntry.concept')}</strong>
        <small>{t('landingEntry.company')}</small>
      </figcaption>
      <table>
        <thead>
          <tr><th scope="col">{t('landingEntry.account')}</th><th scope="col">{t('landingEntry.debit')}</th><th scope="col">{t('landingEntry.credit')}</th></tr>
        </thead>
        <tbody>
          {ENTRY.lines.map(([acc, d, h]) => (
            <tr key={acc} className={h ? 'haber' : ''}>
              <th scope="row"><span className="cuenta">{acc}</span> {t(`landingEntry.accounts.${acc}`)}</th>
              <td>{cell(d)}</td><td>{cell(h)}</td>
            </tr>
          ))}
        </tbody>
        <tfoot>
          <tr><th scope="row">{t('landingEntry.total')}</th><td>{amount(totals.debit, language)}</td><td>{amount(totals.credit, language)}</td></tr>
        </tfoot>
      </table>
      {totals.debit === totals.credit && <p className="asiento-cuadra">✓ {t('landingEntry.balanced')}</p>}
    </figure>
  )
}
