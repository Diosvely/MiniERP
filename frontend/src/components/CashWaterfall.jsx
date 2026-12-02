import { useI18n } from '../i18n'
import { money } from '../format'
import { waterfall } from '../chart'
import Waterfall from './Waterfall'

// CASCADA DEL EFE: de dónde viene y a dónde va el dinero del año, en un solo vistazo.
//   Efectivo inicial → + Explotación → + Inversión → + Financiación → = Efectivo final
// Las dos barras de saldo, en el color principal; los flujos que suman, en verde y con "+"; los que restan, en rojo y
// con "−". v0.61.0: el dibujo es el de la cascada genérica (Waterfall), que usa también el Resumen de dirección.
export default function CashWaterfall({ check, method }) {
  const { t, language } = useI18n()
  const flows = check[method] ?? {}
  const bars = waterfall(check.cash_opening, ['A', 'B', 'C'].map((k) => ({ key: k, value: flows[k] ?? 0 })))
  const summary = t('cfw.summary').replace('{a}', money(check.cash_opening, language))
    .replace('{b}', money(check.cash_closing, language))
  return <Waterfall bars={bars} label={(k, short) => t(`cfw.${k}${short ? 'Short' : ''}`)} summary={summary} />
}
