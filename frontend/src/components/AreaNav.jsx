import { BookOpenCheck, Building2, ChartColumn, GraduationCap, House, Landmark, ReceiptText, Settings, ShoppingCart } from 'lucide-react'
import { useI18n } from '../i18n'
import { ICON } from '../icons'
import { companyPath, navigate } from '../router'
import { isActive, screenOf } from '../areas'
import { DashboardMenu } from './TopBar'
import Link from './Link'

// v0.63.0 · INTERFAZ POR ÁREAS (ADR 0072): las pestañas de las áreas arriba y, debajo, la cinta con las pantallas del
// área abierta en grupos con nombre (Registrar · Consultar · Cierre…). Gana el ancho de la pantalla para las tablas.
const ICONS = { home: House, accounting: BookOpenCheck, billing: ShoppingCart, treasury: Landmark, taxes: ReceiptText,
                business: Building2, reports: ChartColumn, learn: GraduationCap, config: Settings }

// v0.63.0 · En modo Básico las pantallas del modo Auditor salen atenuadas con la etiqueta «Auditor»: al pulsarlas se
// cambia a Auditor (onAuditor) y se abre la pantalla.
export default function AreaNav({ company, areas, area, groups, section, param, label, hint, onArea, extra, advanced = () => false, onAuditor }) {
  const { t } = useI18n()
  const itemLabel = (it) => {
    if (typeof it !== 'string') return it.to ? `${label(it.to)} ↗` : t(`areaItem.${it.key}`)
    const [s, p] = it.split('/')
    // v0.65.1 · nombres cortos en la cinta donde el largo no cabe (el completo sale al pasar el ratón)
    if (!p && s === 'ecpn') return t('areaItem.ecpn')
    return p ? t(`areaItem.${s}_${p}`) : (s === 'treasury' ? t('areaItem.treasury_accounts') : label(s))
  }
  const go = (it) => {
    if (advanced(it)) onAuditor?.()
    const target = typeof it === 'string' ? it : it.to
    navigate(companyPath(company.id, target))
    window.scrollTo?.({ top: 0 })
  }
  // Flechas ← → entre las pestañas
  function tabKeys(e) {
    if (!['ArrowRight', 'ArrowLeft'].includes(e.key)) return
    const tabs = [...e.currentTarget.querySelectorAll('button')]
    const i = tabs.indexOf(document.activeElement)
    if (i < 0) return
    e.preventDefault()
    tabs[(i + (e.key === 'ArrowRight' ? 1 : tabs.length - 1)) % tabs.length].focus()
  }
  return (
    <div className="areas">
      <nav className="areas-pestanas" aria-label={t('area.nav')} onKeyDown={tabKeys}>
        {areas.map((a) => {
          const Icon = ICONS[a.id]
          return (
            <button key={a.id} type="button" className={a.id === area ? 'activa' : ''} aria-current={a.id === area ? 'true' : undefined}
                    onClick={() => onArea(a.id)}>
              <Icon {...ICON} /> {t(`area.${a.id}`)}
            </button>
          )
        })}
      </nav>
      {(groups.length > 0 || extra) && (
        <div className="cinta" role="region" aria-label={t('area.ribbon').replace('{a}', t(`area.${area}`))}>
          {groups.map((g) => (
            <div key={g.id} className="cinta-grupo">
              <div className="cinta-botones">
                {g.items.map((it) => {
                  if (it.dash) return <DashboardMenu key={it.dash} company={company} kind={it.dash} active={section === 'tableros' ? param : null} />
                  if (it.href) return <Link key={it.key} to={it.href} className="cinta-boton">{itemLabel(it)}</Link>
                  const active = isActive(it, section, param)
                  const adv = advanced(it)
                  return (
                    <button key={typeof it === 'string' ? it : `to-${it.to}`} type="button"
                            className={`cinta-boton${active ? ' activa' : ''}${it.to ? ' atajo' : ''}${adv ? ' avanzado' : ''}`}
                            aria-current={active ? 'page' : undefined}
                            title={[it.to ? t('area.shortcut') : hint(screenOf(it)), adv ? t('area.auditorHint') : ''].filter(Boolean).join(' · ') || undefined}
                            onClick={() => go(it)}>
                      {itemLabel(it)}
                      {adv && <span className="etiqueta-modo">{t('mode.auditor')}</span>}
                    </button>
                  )
                })}
              </div>
              <span className="cinta-titulo">{t(`areaGroup.${g.id}`)}</span>
            </div>
          ))}
          {extra}
        </div>
      )}
    </div>
  )
}

