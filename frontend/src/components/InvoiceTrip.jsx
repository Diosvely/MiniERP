import { useEffect, useRef, useState } from 'react'
import { useI18n } from '../i18n'
import { TRIP, euros2 } from '../landing'

// v0.66.2 · La firma de la portada: una factura de venta recorre el ERP (factura → asiento → mayor → cuentas anuales).
// - Pasar el ratón (o llegar con el tabulador) por un importe lo resalta en todos los pasos: se ve adónde va cada euro.
// - El único movimiento de la página: los pasos entran uno tras otro la primera vez que se ven. Sin JavaScript o con
//   «reducir movimiento», todo está visible desde el principio (la clase que los oculta la pone el script).
const STEPS = ['invoice', 'entry', 'ledger', 'statements']

export default function InvoiceTrip() {
  const { t, language } = useI18n()
  const box = useRef(null)
  const [hi, setHi] = useState(null)
  const [stage, setStage] = useState('')   // '' visible · 'espera' oculto hasta verse · 'visto' animado
  useEffect(() => {
    const el = box.current
    const still = globalThis.matchMedia?.('(prefers-reduced-motion: reduce)').matches
    if (!el || still || typeof IntersectionObserver === 'undefined') return
    setStage('espera')
    const io = new IntersectionObserver(([e]) => { if (e.isIntersecting) { setStage('visto'); io.disconnect() } }, { threshold: 0.25 })
    io.observe(el)
    return () => io.disconnect()
  }, [])
  const money = (v) => euros2(v, language)
  // Un importe con su pista: se resalta junto a los demás de la misma pista
  // (función, no componente: así el importe no se vuelve a montar y no pierde el foco al resaltarse)
  const amount = (v, track) => (
    <span tabIndex={0} className={hi === track ? 'importe pista activa' : 'importe pista'} data-pista={track}
          onMouseEnter={() => setHi(track)} onMouseLeave={() => setHi(null)} onFocus={() => setHi(track)} onBlur={() => setHi(null)}>
      {money(v)}
    </span>
  )
  const body = {
    invoice: (
      <div className="factura-papel">
        <p className="factura-cabecera"><strong>{t('landingTrip.invoice.number')}</strong><span>{t('landingTrip.invoice.client')}</span></p>
        <dl>
          <dt>{t('landingTrip.invoice.base')}</dt><dd>{amount(TRIP.base, 'base')}</dd>
          <dt>{t('landingTrip.invoice.vat')}</dt><dd>{amount(TRIP.vat, 'vat')}</dd>
          <dt className="total">{t('landingTrip.invoice.total')}</dt><dd className="total">{amount(TRIP.total, 'total')}</dd>
        </dl>
      </div>
    ),
    entry: (
      <table className="asiento-mini">
        <thead><tr><th scope="col" /><th scope="col">{t('landingTrip.debit')}</th><th scope="col">{t('landingTrip.credit')}</th></tr></thead>
        <tbody>
          {TRIP.entry.map(([k, d, c, track]) => (
            <tr key={k}>
              <th scope="row">{t(`landingTrip.accounts.${k}`)}</th>
              <td>{d ? amount(d, track) : ''}</td>
              <td>{c ? amount(c, track) : ''}</td>
            </tr>
          ))}
        </tbody>
      </table>
    ),
    ledger: (
      <div className="mayor-mini">
        <p className="mayor-cuenta">{t('landingTrip.accounts.a430')}</p>
        <div className="mayor-t">
          <span className="lado"><small>{t('landingTrip.debit')}</small>{amount(TRIP.total, 'total')}</span>
          <span className="lado"><small>{t('landingTrip.credit')}</small>—</span>
        </div>
        <p className="mayor-saldo">{t('landingTrip.balance')}: {amount(TRIP.total, 'total')}</p>
      </div>
    ),
    statements: (
      <ul className="estados-mini">
        {TRIP.statements.map(([k, v, track]) => (
          <li key={k}><span>{t(`landingTrip.lines.${k}`)}</span>{amount(v, track)}</li>
        ))}
      </ul>
    ),
  }
  return (
    <ol ref={box} className={`recorrido ${stage}`}>
      {STEPS.map((k, i) => (
        <li key={k} className="recorrido-paso" style={{ '--i': i }}>
          <h3><span className="paso-num">{i + 1}</span> {t(`landingTrip.steps.${k}.title`)}</h3>
          <p>{t(`landingTrip.steps.${k}.text`)}</p>
          {body[k]}
        </li>
      ))}
    </ol>
  )
}
