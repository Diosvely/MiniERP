import { useEffect, useRef, useState } from 'react'
import { useI18n } from '../i18n'
import { money } from '../format'
import { cascadeDomain, cascadeSteps, formula, isDetail, qty } from '../daily'

// v0.99.0 · LA CASCADA (ADR 0110): por qué lo hecho no es lo del plan. Cada causa empieza donde acaba la anterior y al final
// está la diferencia. Verde si ayuda al resultado, rojo si lo empeora; cada barra lleva su importe con su signo (nunca solo
// el color) y, debajo, la cuenta escrita. SVG a mano, con el 0 siempre a la vista.
const ROW = 38, PAD = 8
const NEUTRAL = ['spent', 'committed', 'month_plan']   // un gasto fijo: lo gastado y lo comprometido, menos el plan del mes

// v1.6.0 · Una causa puede traer su propio nombre, con una segunda línea (sub), y su explicación: así la usan los escandallos
export default function Cascade({ metric, title, id, intro }) {
  const { t, language } = useI18n()
  const box = useRef(null)
  const [width, setWidth] = useState(720)
  useEffect(() => {
    const el = box.current
    if (!el || typeof ResizeObserver === 'undefined') return
    const ro = new ResizeObserver(([e]) => setWidth(Math.max(260, Math.round(e.contentRect.width))))
    ro.observe(el)
    return () => ro.disconnect()
  }, [])
  const c = cascadeSteps(metric.causes, metric.direction)
  const details = metric.causes.filter(isDetail)
  const unit = t(`dd.money.${metric.unit === 'eur_unit' && metric.metric === 'contribution' ? 'perOrder' : 'eur'}`)
  const signed = (v) => `${v > 0 ? '+' : v < 0 ? '−' : ''}${money(Math.abs(v), language)}`
  const name = (s) => s.title ? s.title : s.cause === 'customer' ? s.label : t(`dd.cause.${s.cause}`)
  const full = (r) => (r.sub ? `${r.name}, ${r.sub}` : r.name)
  const rows = [...c.steps.map((s) => ({ ...s, key: `${s.cause}${s.label ?? ''}`, name: name(s), tone: NEUTRAL.includes(s.cause) ? 'total' : s.tone })),
    { key: 'total', name: t('dd.difference'), from: 0, to: c.total, amount: c.total, tone: c.tone, last: true }]
  const L = width < 560 ? 104 : 170, R = 96
  const { lo, hi } = cascadeDomain(c), X = (v) => L + ((v - lo) / (hi - lo)) * (width - L - R)
  const H = PAD * 2 + rows.length * ROW
  return (
    <div className="cascada-dia">
      <h3>{t('dd.cascadeTitle').replace('{m}', title)}</h3>
      <p className="ayuda">{intro ?? t(metric.metric === 'overdue' ? 'dd.cascadeHelpOverdue' : metric.direction === 'down' ? 'dd.cascadeHelpCost' : 'dd.cascadeHelpIncome')}</p>
      <div className="cascada-grafico" ref={box}>
        <svg viewBox={`0 0 ${width} ${H}`} width={width} height={H} role="img" aria-labelledby={`${id}-desc`}>
          <desc id={`${id}-desc`}>{rows.map((r) => `${full(r)}: ${signed(r.amount)} ${unit}`).join(' · ')}</desc>
          <line className="eje-cero" x1={X(0)} x2={X(0)} y1={PAD} y2={H - PAD} />
          {rows.map((r, i) => {
            const y = PAD + i * ROW, a = X(Math.min(r.from, r.to)), w = Math.max(X(Math.max(r.from, r.to)) - a, 2)
            return (
              <g key={r.key} className={`paso-cascada ${r.tone}${r.last ? ' final' : ''}`}>
                <title>{`${full(r)}: ${signed(r.amount)} ${unit}`}</title>
                <rect className="zona" x={0} y={y} width={width} height={ROW} />
                <text className="etiqueta" x={L - 8} y={y + ROW / 2 + (r.sub ? -2 : 4)} textAnchor="end">{r.name.length > (width < 560 ? 15 : 24) ? `${r.name.slice(0, width < 560 ? 14 : 23)}…` : r.name}</text>
                {r.sub && <text className="etiqueta sub" x={L - 8} y={y + ROW / 2 + 12} textAnchor="end">{r.sub}</text>}
                <rect x={a} y={y + 9} width={w} height={ROW - 18} rx={3} />
                <text className="valor" x={width - 2} y={y + ROW / 2 + 4} textAnchor="end">{signed(r.amount)}</text>
                {i < rows.length - 1 && !rows[i + 1].last && <line className="conector" x1={X(r.to)} x2={X(r.to)} y1={y + ROW - 9} y2={y + ROW + 9} />}
              </g>)
          })}
        </svg>
      </div>
      <ul className="cascada-cuentas">
        {c.steps.map((s) => (
          <li key={`${s.cause}${s.label ?? ''}`}>
            <span className="cascada-causa"><strong>{full({ ...s, name: name(s) })}</strong> <span className="num">{signed(s.amount)} {unit}</span></span>
            <span>{s.help ?? t(`dd.causeHelp.${s.cause}`)}{s.calc?.length > 1 && !NEUTRAL.includes(s.cause) ? ` ${formula(s.calc, (v) => qty(v, language))}` : ''}</span>
          </li>))}
      </ul>
      {details.length > 0 && <p>{t('dd.reasons')} {details.map((d) => `${t(`dd.reason.${d.label}`)}, ${money(d.amount, language)} €`).join(' · ')}</p>}
    </div>
  )
}
