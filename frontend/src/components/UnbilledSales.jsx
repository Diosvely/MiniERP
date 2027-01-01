import { money, shortDate } from '../format'
import { useI18n } from '../i18n'

// v1.21.5 · también las compras apuntadas sin factura (4009), con «purchase» (ADR 0136)
// v1.21.4 · ventas apuntadas sin factura (4309), apunte a apunte (ADR 0135). «steps»: en la factura, qué hacer con cada uno
export default function UnbilledSales({ items, steps = false, purchase = false }) {
  const { t, language } = useI18n()
  const m = (v) => `${money(v, language)} €`
  return (
    <ul className="lista-sin-facturar">
      {items.flatMap((u) => [
        ...u.accruals.map((a) => (
          <li key={a.code}>
            <strong>{a.code}</strong> · {a.description} · {m(a.amount)}
            {a.reversed_on && ` · ${t('ubl.reversed').replace('{d}', shortDate(a.reversed_on))}`}
            {steps && <> · {t(a.reversed_on ? 'ubl.stepReversed' : purchase ? 'ubl.stepPurchase' : 'ubl.stepActive')}</>}
          </li>)),
        Number(u.other) !== 0 && <li key={u.account_no}>{u.account_no} {u.name} · {m(u.other)} · {t('ubl.other')}</li>,
      ])}
    </ul>
  )
}
