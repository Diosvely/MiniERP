import { useI18n } from '../i18n'
import { companyPath } from '../router'
import { waterfall } from '../chart'
import { dashPath, euros, fmtMetric, headlineText, quickAlarm, reverseSummary, storyHeadline, textOf, waterfallSteps, zoneBar, zoneStatus } from '../dashboards'
import Link from './Link'
import Waterfall from './Waterfall'

// v0.61.0 · LOS BLOQUES DEL «RESUMEN DE DIRECCIÓN» POR PREGUNTAS (ADR 0066), sacados del tablero de Power BI de
// Diosvely. Las cifras llegan de erp.dashboard_data (las mismas reglas que el Balance y la PyG); aquí solo se cuentan.
// El estado nunca va solo en el color: siempre con ✓, !, ✕ o su texto.

const item = (widget, code) => widget.items.find((it) => it.code === code)
const val = (it) => (it?.value == null ? null : Number(it.value))

// La frase resumen: título, explicación y aviso de errores (reglas fijas en dashboards.storyHeadline)
export function DashHeadline({ company, widget }) {
  const { t, language } = useI18n()
  const h = headlineText(storyHeadline(widget.items, widget.cards), t, language)
  return (
    <div className="frase-resumen">
      <h3 className="oculto">{textOf(widget, 'label', language)}</h3>
      <p><strong>{h.title}</strong> {h.line}</p>
      {h.warn && (
        <p className="frase-aviso">
          <span aria-hidden="true">✕ </span>{h.warn}{' '}
          <Link to={dashPath(company.id, 'saldos_reves')} className="enlace">{t('dash.story.seeAlerts')} →</Link>
        </p>
      )}
    </div>
  )
}

// La cascada de las ventas al resultado; «Otras partidas» hace que cuadre siempre
export function DashFall({ company, widget }) {
  const { t, language } = useI18n()
  const w = waterfallSteps(widget.items)
  if (!w) return null
  const bars = waterfall(w.start.value, w.steps.map((s) => ({ key: s.key, value: s.value })))
  bars[0].key = w.start.key
  bars[0].kind = 'start'
  bars[bars.length - 1].key = w.end.key
  const byKey = Object.fromEntries(widget.items.map((it) => [it.code, it]))
  const label = (k, short) => (k === 'other' ? t(short ? 'dash.fall.otherShort' : 'dash.fall.other')
    : short ? t(`dash.fall.short.${k}`) : textOf(byKey[k], 'label', language))
  const summary = t('dash.fall.summary').replace('{a}', euros(w.start.value, language)).replace('{b}', euros(w.end.value, language))
  return (
    <>
      <h3>{textOf(widget, 'label', language)}</h3>
      <Waterfall bars={bars} label={label} summary={summary} />
      {Math.abs(w.other) >= 0.005 && (
        <p className="ayuda">
          {t('dash.fall.otherNote').replace('{x}', euros(w.other, language))}{' '}
          <Link to={companyPath(company.id, 'pyg')} className="enlace">{t('dash.link.pyg')}</Link>
        </p>
      )}
    </>
  )
}

// ¿Me puedo fiar de la contabilidad? Saldos al revés, errores y la alarma de la prueba ácida
export function DashTrust({ company, widget, here }) {
  const { t, language } = useI18n()
  const s = reverseSummary(widget.cards)
  const cr = item(widget, 'CR'), qr = item(widget, 'QR'), inv = item(widget, 'INV')
  const alarm = quickAlarm(val(cr), val(qr), val(inv))
  return (
    <>
      <h3>{textOf(widget, 'label', language)}</h3>
      {s.total === 0 ? <p className="ratio-estado ok">✓ {t('dash.trust.none')}</p> : (
        <p className="confianza-cifras">
          <span><strong>{s.total}</strong> {t('dash.trust.reverse')}</span>
          <span className={s.errors ? 'confianza-error' : ''}><strong>{s.errors}</strong> {t('dash.trust.errors')}{s.errors ? ' ✕' : ''}</span>
        </p>
      )}
      {alarm && (
        <p className="confianza-alarma">
          <strong>✕ {t('dash.trust.alarm')}</strong>{' '}
          {t('dash.trust.alarmText').replace('{q}', fmtMetric(qr.value, 'ratio', language))
            .replace('{c}', fmtMetric(cr.value, 'ratio', language)).replace('{i}', euros(inv.value, language))}
        </p>
      )}
      {/* v0.61.2: en el propio tablero «Saldos al revés» el enlace sobra */}
      {s.total > 0 && here !== 'saldos_reves' && <Link to={dashPath(company.id, 'saldos_reves')} className="enlace">{t('dash.story.seeAlerts')} →</Link>}
    </>
  )
}

// Cada ratio sobre su zona de referencia: banda clara (la zona), una marca (el valor) y el estado con su texto
export function DashZones({ company, widget }) {
  const { t, language } = useI18n()
  const zone = (it) => {
    const f = (v) => fmtMetric(v, it.unit, language)
    if (it.ref_min != null && it.ref_max != null) return `${f(it.ref_min)}–${f(it.ref_max)}`
    return it.ref_min != null ? `≥ ${f(it.ref_min)}` : it.ref_max != null ? `≤ ${f(it.ref_max)}` : ''
  }
  return (
    <>
      <div className="grafico-cabecera">
        <h3>{textOf(widget, 'label', language)}</h3>
        <Link to={companyPath(company.id, 'ratios')} className="enlace">{t('dash.link.ratios')}</Link>
      </div>
      <ul className="zonas">
        {widget.items.map((it) => {
          const st = zoneStatus(it.value, it.ref_min, it.ref_max)
          const b = zoneBar(it.value, it.ref_min, it.ref_max)
          const read = st === 'high' ? textOf(it, 'read_high', language) : st === 'low' ? textOf(it, 'read_low', language) : ''
          return (
            <li key={it.code} className={`zona-fila ${st ?? ''}`}>
              <span className="zona-nombre">{textOf(it, 'label', language)}</span>
              <span className="zona-barra" aria-hidden="true">
                {b.from != null && <i className="zona-banda" style={{ left: `${b.from}%`, width: `${Math.max(1, b.to - b.from)}%` }} />}
                {b.value != null && <i className="zona-marca" style={{ left: `${b.value}%` }} />}
              </span>
              <span className="zona-valor">
                <strong>{fmtMetric(it.value, it.unit, language)}</strong>{' '}
                {st && <span className={`ratio-estado ${st}`}>{st === 'ok' ? '✓' : '!'} {t(`dash.zones.${st}`).replace('{z}', zone(it))}</span>}
                {read && <small className="zona-lectura">{read}</small>}
              </span>
            </li>
          )
        })}
      </ul>
      {textOf(widget, 'help', language) && <p className="ayuda">{textOf(widget, 'help', language)}</p>}
    </>
  )
}
