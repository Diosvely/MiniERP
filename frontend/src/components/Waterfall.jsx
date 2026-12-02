import { useEffect, useRef, useState } from 'react'
import { useI18n } from '../i18n'
import { money } from '../format'

// CASCADA GENÉRICA (v0.61.0, sacada de la del estado de flujos): barras de saldo y tramos que suman o restan.
//   bars: los tramos de chart.waterfall ([{ key, from, to, kind }]); kind 'total' (color principal), 'start' (verde:
//         el punto de partida que es un ingreso, la cifra de negocios), 'up' (verde, «+») o 'down' (rojo, «−»)
//   label(key, short): el nombre de cada barra (short: la pantalla es estrecha) · summary: el texto para el lector
// El signo escrito dice lo mismo que el color. Una línea marca el 0.
const H = 250, PAD = { l: 8, r: 8, t: 26, b: 52 }

export default function Waterfall({ bars, label, summary }) {
  const { t, language } = useI18n()
  const box = useRef(null)
  const [width, setWidth] = useState(640)
  useEffect(() => {
    const el = box.current
    if (!el || typeof ResizeObserver === 'undefined') return
    const ro = new ResizeObserver(([e]) => setWidth(Math.max(280, Math.round(e.contentRect.width))))
    ro.observe(el)
    return () => ro.disconnect()
  }, [])

  const ends = bars.flatMap((b) => [b.from, b.to])
  // Sin eje dibujado: la escala va del menor al mayor nivel (con el 0), con un poco de aire para los importes
  const span = Math.max(...ends, 0) - Math.min(...ends, 0) || 1
  const lo = Math.min(0, ...ends) - (Math.min(0, ...ends) < 0 ? span * 0.08 : 0), hi = Math.max(0, ...ends) + span * 0.04
  const W = width
  const y = (v) => PAD.t + ((hi - v) * (H - PAD.t - PAD.b)) / (hi - lo || 1)
  const slot = (W - PAD.l - PAD.r) / bars.length
  const bw = Math.min(64, slot * 0.6)
  const cx = (i) => PAD.l + slot * i + slot / 2
  // En pantallas estrechas (o con muchas barras) no caben los importes completos: miles con un decimal («−24,6 mil»)
  const short = W < 520 || slot < 90
  const locale = language === 'en' ? 'en-GB' : 'es-ES'
  const amount = (v) => (short && Math.abs(v) >= 1000
    ? `${(Math.abs(v) / 1000).toLocaleString(locale, { maximumFractionDigits: 1 })} ${t('kpi.thousand')}`
    : money(Math.abs(v), language))
  const signed = (b) => (b.kind === 'total' || b.kind === 'start' ? `${b.to < 0 ? '−' : ''}${amount(b.to)}`
    : `${b.kind === 'up' ? '+' : '−'}${amount(b.to - b.from)}`)

  return (
    <div className="cascada" ref={box}>
      <svg viewBox={`0 0 ${W} ${H}`} width={W} height={H} role="img" aria-label={summary}>
        <line className="cero" x1={PAD.l} x2={W - PAD.r} y1={y(0)} y2={y(0)} />
        {bars.map((b, i) => {
          const top = y(Math.max(b.from, b.to)), h = Math.max(Math.abs(y(b.from) - y(b.to)), 1.5)
          return (
            <g key={b.key} className={`tramo ${b.kind}`}>
              <rect x={cx(i) - bw / 2} y={top} width={bw} height={h} rx="3" />
              {/* conector punteado hasta la siguiente barra: el nivel del que parte */}
              {i < bars.length - 1 && (
                <line className="conector" x1={cx(i) + bw / 2} x2={cx(i + 1) - bw / 2} y1={y(b.to)} y2={y(b.to)} />
              )}
              <text className="valor" x={cx(i)} y={(b.to >= b.from ? top : top + h + 14) - (b.to >= b.from ? 6 : 0)}
                    textAnchor="middle">{signed(b)}</text>
              <text className="etiqueta" x={cx(i)} y={H - 6} textAnchor="middle">{label(b.key, short)}</text>
            </g>
          )
        })}
      </svg>
    </div>
  )
}
