import { useState } from 'react'
import { useI18n } from '../i18n'
import { companyPath } from '../router'
import { money } from '../format'
import { cardLine, filterCards, reverseSummary, textOf } from '../dashboards'
import { readModel } from '../balanceModels'
import Link from './Link'

// SALDOS AL REVÉS (v0.60.7 · ADR 0064): una tarjeta por cada subcuenta con el saldo contrario a su naturaleza.
// Cada tarjeta: la cuenta, lo que debería ser, el importe, «imposible» o «revisar», dónde la pone el Balance (en el
// modelo elegido en la pantalla del Balance), la nota de la regla, la pregunta de un auditor y el enlace a su Mayor.
// Lo decide la base de datos (erp.reverse_cards, con las reglas de erp.balance_rules); aquí solo se dibuja.
// v0.61.2 (ADR 0068): también en TABLA, que es la vista por defecto (se lee de un vistazo); las tarjetas, a un clic.
//   data: la respuesta de erp.dashboard_data · widget: la tarjeta (kind 'reverse_cards', con widget.cards)
export default function DashReverse({ company, data, widget }) {
  const { t, language } = useI18n()
  const [filter, setFilter] = useState('all')
  const [view, setView] = useState('table')   // v0.61.2: 'table' | 'cards'
  const model = readModel()
  const cards = widget.cards ?? []
  const sum = reverseSummary(cards)
  const shown = filterCards(cards, filter)
  // Saldo deudor positivo: «1.800,00 D»; acreedor: «4.074,70 H»
  const side = (v) => `${money(Math.abs(Number(v)), language)} ${Number(v) >= 0 ? t('rev.d') : t('rev.h')}`

  return (
    <>
      <h3>{textOf(widget, 'label', language)}</h3>
      {cards.length === 0 && <p className="ayuda">{t('rev.none')}</p>}
      {cards.length > 0 && (
        <>
          <div className="reves-resumen" role="group" aria-label={t('rev.filter')}>
            {[['all', 'rev.all', sum.total], ['error', 'rev.errors', sum.errors], ['warning', 'rev.review', sum.review]].map(([f, k, n]) => (
              <button key={f} type="button" aria-pressed={filter === f} className={`reves-filtro ${f}${filter === f ? ' activa' : ''}`}
                      onClick={() => setFilter(f)}>
                <strong>{n}</strong> {t(k)}
              </button>
            ))}
          </div>
          <div className="pestanas-modelo" role="radiogroup" aria-label={t('rev.view')}>
            {['table', 'cards'].map((v) => (
              <button key={v} type="button" role="radio" aria-checked={view === v}
                      className={view === v ? 'activa' : 'secundario'} onClick={() => setView(v)}>{t(`rev.views.${v}`)}</button>
            ))}
          </div>
          {view === 'table' && (
            <div className="tabla-ancha" tabIndex={0} role="region" aria-label={textOf(widget, 'label', language)}>
              <table className="informe reves-tabla">
                <thead>
                  <tr>
                    <th>{t('rev.col.severity')}</th><th>{t('rev.col.account')}</th><th className="num">{t('rev.col.balance')}</th>
                    <th>{t('rev.col.should')}</th><th>{t('rev.where').replace('{m}', t(`fsModel.${model}`)).replace(':', '')}</th>
                    <th>{t('rev.col.why')}</th><th><span className="oculto">{t('rev.ledger')}</span></th>
                  </tr>
                </thead>
                <tbody>
                  {shown.map((c) => {
                    const line = cardLine(c, model)
                    return (
                      <tr key={c.account_no} className={c.severity}>
                        <td className={`reves-gravedad ${c.severity}`}>{c.severity === 'error' ? `✕ ${t('rev.chipError')}` : `! ${t('rev.chipReview')}`}</td>
                        <td><span className="codigo">{c.account_no}</span> {textOf(c, 'name', language)}</td>
                        <td className="num">{side(c.balance)}</td>
                        <td>{t(c.expected === 'debit' ? 'rev.col.debit' : 'rev.col.credit')}</td>
                        <td>{line ? textOf(line, 'label', language) : '—'}</td>
                        <td className="reves-porque">{textOf(c, 'note', language)}</td>
                        <td><Link to={companyPath(company.id, `reports/mayor/${c.account_no}/${data.year}`)} className="enlace">{t('rev.ledgerShort')}</Link></td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          )}
          {view === 'table' && <p className="ayuda">{t('rev.sideHelp')}</p>}
          {view === 'cards' && <ul className="reves-tarjetas">
            {shown.map((c) => {
              const line = cardLine(c, model)
              return (
                <li key={c.account_no} className={`reves-tarjeta ${c.severity}`}>
                  <div className="reves-cabecera">
                    <span><span className="codigo">{c.account_no}</span> {textOf(c, 'name', language)}</span>
                    <span className={`reves-chip ${c.severity}`}>{c.severity === 'error' ? `✗ ${t('rev.chipError')}` : `⚠ ${t('rev.chipReview')}`}</span>
                  </div>
                  <p className="reves-importe">{side(c.balance)}
                    <small> · {t(c.expected === 'debit' ? 'rev.shouldDebit' : 'rev.shouldCredit')}</small></p>
                  {line && <p className="reves-donde">{t('rev.where').replace('{m}', t(`fsModel.${model}`))} <strong>{textOf(line, 'label', language)}</strong></p>}
                  {textOf(c, 'note', language) && <p className="reves-nota">{textOf(c, 'note', language)}</p>}
                  <p className="reves-pregunta">{t(c.severity === 'error' ? 'rev.askError' : 'rev.askReview')}</p>
                  <Link to={companyPath(company.id, `reports/mayor/${c.account_no}/${data.year}`)} className="enlace">{t('rev.ledger')}</Link>
                </li>
              )
            })}
          </ul>}
        </>
      )}
      {textOf(widget, 'help', language) && <p className="ayuda">{textOf(widget, 'help', language)}</p>}
    </>
  )
}
