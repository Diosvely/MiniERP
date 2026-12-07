import { BarChart3, BookOpen, Calculator, FileText, Home, Landmark, ReceiptText, TrendingDown, TrendingUp } from 'lucide-react'
import { useI18n } from '../i18n'
import { PREVIEW, euros } from '../landing'

// v0.66.1 · La vista de la app en la portada, hecha con código (no una captura): nítida a cualquier tamaño y con los dos
// temas. Imita la interfaz por áreas (v0.63.0) con datos FICTICIOS; no es una pantalla real ni se presenta como tal.
const AREA_ICONS = [Home, Calculator, ReceiptText, Landmark, FileText, BarChart3]

export default function ProductPreview() {
  const { t, language } = useI18n()
  const areas = t('landingPreview.areas')
  const max = Math.max(...PREVIEW.income, ...PREVIEW.expense)
  const month = (i) => new Date(2026, i, 1).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'narrow' })
  return (
    <figure className="vista-app" role="img" aria-label={t('landingPreview.alt')}>
      <div className="vista-marco" aria-hidden="true">
        <div className="vista-barra">
          <span className="punto-ventana" /><span className="punto-ventana" /><span className="punto-ventana" />
          <span className="vista-url"><BookOpen size={12} /> {t('landingPreview.window')}</span>
        </div>
        <div className="vista-cinta">
          {(Array.isArray(areas) ? areas : []).map((a, i) => {
            const Icon = AREA_ICONS[i] ?? Home
            return <span key={a} className={i === 5 ? 'activa' : ''}><Icon size={14} /> {a}</span>
          })}
        </div>
        <div className="vista-cuerpo">
          <div className="vista-kpis">
            {PREVIEW.kpis.map(([k, v, delta]) => (
              <div key={k} className="vista-kpi">
                <small>{t(`landingPreview.kpis.${k}`)}</small>
                <strong>{euros(v, language)}</strong>
                <span className={delta >= 0 ? 'sube' : 'baja'}>
                  {delta >= 0 ? <TrendingUp size={13} /> : <TrendingDown size={13} />}
                  {delta.toLocaleString(language === 'en' ? 'en-GB' : 'es-ES')} % {t('landingPreview.vsPrev')}
                </span>
              </div>
            ))}
          </div>
          <div className="vista-grafico">
            <p>{t('landingPreview.chart')}</p>
            <svg viewBox="0 0 360 120">
              {[0, 1, 2].map((g) => <line key={g} className="rejilla" x1="0" x2="360" y1={10 + g * 45} y2={10 + g * 45} />)}
              {PREVIEW.income.map((v, i) => {
                const x = 6 + i * 29.5
                const hi = (v / max) * 90, he = (PREVIEW.expense[i] / max) * 90
                return (
                  <g key={i}>
                    <rect className="ingreso" x={x} y={100 - hi} width="11" height={hi} rx="2" />
                    <rect className="gasto" x={x + 12} y={100 - he} width="11" height={he} rx="2" />
                    <text x={x + 11.5} y="116" textAnchor="middle">{month(i)}</text>
                  </g>
                )
              })}
            </svg>
            <p className="vista-leyenda">
              <span><i className="ingreso" /> {t('landingPreview.income')}</span>
              <span><i className="gasto" /> {t('landingPreview.expense')}</span>
            </p>
          </div>
        </div>
      </div>
    </figure>
  )
}
