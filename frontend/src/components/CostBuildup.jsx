import { useEffect, useRef, useState } from 'react'
import { useI18n } from '../i18n'
import { money } from '../format'

// v0.72.0 · EL COSTE ACUMULADO FASE A FASE (ADR 0083), en el estilo de la cascada de la PyG: una barra por centro que
// crece desde lo recibido del centro anterior (tono suave) con lo añadido en ese centro: materiales y conversión (en el
// centro Terminado, los generales de fábrica). Una línea de puntos lleva el acumulado de un centro al siguiente: el
// traspaso. v0.73.0: si en el centro se queda producción en curso o hay merma anormal, la parte que no pasa al siguiente
// sale rayada encima de la barra y el traspaso parte de lo que sí pasa. SVG a mano, sin librerías.
//   bars: buildupBars(...) · scale: chartScale(...) (la misma para todos los productos) · names: { '01': 'Recepción…' }
const H = 300, PAD = { l: 52, r: 12, t: 28, b: 58 }

export default function CostBuildup({ bars, scale, names, units, summary }) {
  const { t, language } = useI18n()
  const box = useRef(null)
  const [width, setWidth] = useState(720)
  useEffect(() => {
    const el = box.current
    if (!el || typeof ResizeObserver === 'undefined') return
    const ro = new ResizeObserver(([e]) => setWidth(Math.max(300, Math.round(e.contentRect.width))))
    ro.observe(el)
    return () => ro.disconnect()
  }, [])

  const W = width
  const plotH = H - PAD.t - PAD.b
  const y = (v) => PAD.t + scale.y(v, plotH)
  const slot = (W - PAD.l - PAD.r) / Math.max(bars.length, 1)
  const bw = Math.min(72, slot * 0.56)
  const cx = (i) => PAD.l + slot * i + slot / 2
  const narrow = W < 560
  const locale = language === 'en' ? 'en-GB' : 'es-ES'
  const axis = (v) => (v >= 1000 ? `${(v / 1000).toLocaleString(locale, { maximumFractionDigits: 1 })} ${t('kpi.thousand')}` : String(v))
  const amount = (v) => (narrow && v >= 1000 ? `${(v / 1000).toLocaleString(locale, { maximumFractionDigits: 2 })} ${t('kpi.thousand')}` : money(v, language))

  return (
    <div className="escandallo-grafico" ref={box}>
      <svg viewBox={`0 0 ${W} ${H}`} width={W} height={H} role="img" aria-label={summary}>
        {scale.ticks.map((v) => (
          <g key={v} className="marca">
            <line x1={PAD.l} x2={W - PAD.r} y1={y(v)} y2={y(v)} className={v === 0 ? 'cero' : 'pauta'} />
            <text x={PAD.l - 8} y={y(v) + 4} textAnchor="end">{axis(v)}</text>
          </g>
        ))}
        {bars.map((b, i) => {
          const x = cx(i) - bw / 2
          const seg = (from, to, cls) => (to > from
            ? <rect className={cls} x={x} y={y(to)} width={bw} height={Math.max(y(from) - y(to), 1)} />
            : null)
          const top = b.gross ?? b.top
          const addedTall = y(b.received) - y(top) > 18
          return (
            <g key={b.center} className="centro-barra">
              {seg(0, b.received, 'recibido')}
              {seg(b.received, b.received + b.materials, 'materiales')}
              {seg(b.received + b.materials, top, b.kind === 'finished' ? 'generales' : 'conversion')}
              {b.kept > 0 && <rect className="quedado" x={x} y={y(top)} width={bw} height={Math.max(y(b.top) - y(top), 2)} />}
              {i < bars.length - 1 && (
                <line className="traspaso" x1={x + bw} x2={cx(i + 1) - bw / 2} y1={y(b.top)} y2={y(b.top)} />
              )}
              <text className="valor" x={cx(i)} y={y(top) - (b.kept > 0 ? 22 : 8)} textAnchor="middle">{amount(b.top)}</text>
              {b.kept > 0 && <text className="quedado-valor" x={cx(i)} y={y(top) - 8} textAnchor="middle">−{amount(b.kept)}</text>}
              {addedTall && !narrow && (
                <text className="anadido" x={cx(i)} y={(y(b.received) + y(top)) / 2 + 4} textAnchor="middle">+{amount(b.added)}</text>
              )}
              <text className="etiqueta" x={cx(i)} y={H - PAD.b + 18} textAnchor="middle">
                {narrow ? b.center : `${b.center} · ${names[b.center] ?? ''}`}
              </text>
              <text className="unidad" x={cx(i)} y={H - PAD.b + 34} textAnchor="middle">
                → {units[b.unit] ?? ''}
              </text>
            </g>
          )
        })}
      </svg>
      <ul className="leyenda-costes">
        <li><span className="muestra recibido" />{t('cost.legend.received')}</li>
        <li><span className="muestra materiales" />{t('cost.legend.materials')}</li>
        <li><span className="muestra conversion" />{t('cost.legend.conversion')}</li>
        <li><span className="muestra generales" />{t('cost.legend.overhead')}</li>
        {bars.some((b) => b.kept > 0) && <li><span className="muestra quedado" />{t('cost.legend.kept')}</li>}
      </ul>
    </div>
  )
}
