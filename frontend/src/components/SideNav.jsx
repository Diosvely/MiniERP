import { useEffect, useRef, useState } from 'react'
import { ArrowLeftRight, ChevronDown, ChevronRight, PanelLeftClose, PanelLeftOpen, Plus, Search } from 'lucide-react'
import { AREA_ICONS } from '../sidebar'
import { companyInitials as initials } from '../inicio'
import { useI18n } from '../i18n'
import { ICON } from '../icons'
import { companyPath, navigate } from '../router'
import { BOTTOM_AREAS, firstScreen, isActive, isAdvanced, screenOf, showGroupTitle, visibleGroups } from '../areas'
import { DashboardMenu } from './TopBar'
import Link from './Link'

// v0.70.0 · BARRA LATERAL (ADR 0081, sustituye a las pestañas y la cinta de la v0.63.0). Una lista de áreas a la
// izquierda; solo se despliega una, la de la pantalla abierta. Se pliega a una columna de iconos (se recuerda en este
// navegador). En el móvil es un cajón que se abre con «Menú». Arriba: la empresa, «Ir a…» (Ctrl K) y «+ Nuevo».
export default function SideNav({ company, areas, area, section, param, navOpts, label, hint, mode, onMode, onBack,
                                  onSearch, newItems, collapsed, onCollapse, extra, drawer = false, onClose }) {
  const { t } = useI18n()
  // El área desplegada: la de la pantalla abierta, salvo que se haya pulsado otra
  // (lo pulsado vale mientras no cambie la pantalla)
  const [picked, setPicked] = useState(null)
  const open = picked?.at === section ? picked.area : area
  const setOpen = (id) => setPicked({ area: id, at: section })
  const [newOpen, setNewOpen] = useState(false)
  const newBox = useRef(null)
  useEffect(() => {
    if (!newOpen) return
    const close = (e) => { if (!newBox.current?.contains(e.target)) setNewOpen(false) }
    document.addEventListener('mousedown', close)
    return () => document.removeEventListener('mousedown', close)
  }, [newOpen])

  const go = (target, adv) => {
    if (adv) onMode('auditor')
    navigate(companyPath(company.id, target))
    window.scrollTo?.({ top: 0 })
    onClose?.()
  }
  // Pulsar un área: Inicio abre su pantalla; las demás se despliegan (plegada la barra, abren su primera pantalla)
  function pickArea(id) {
    if (id === 'home') return go('home')
    if (collapsed && !drawer) {
      const first = firstScreen(id, navOpts)
      return first ? go(first) : onCollapse(false)
    }
    setOpen(open === id ? null : id)
  }
  const itemLabel = (it) => {
    if (typeof it !== 'string') return t(`areaItem.${it.key}`)
    const [s, p] = it.split('/')
    if (!p && s === 'ecpn') return t('areaItem.ecpn')
    return p ? t(`areaItem.${s}_${p}`) : (s === 'treasury' ? t('areaItem.treasury_accounts') : label(s))
  }

  function areaBlock(a) {
    const Icon = AREA_ICONS[a.id]
    const here = a.id === area
    const expanded = open === a.id && a.id !== 'home' && (!collapsed || drawer)
    const groups = a.id === 'home' ? [] : visibleGroups(a.id, navOpts)
    return (
      <li key={a.id}>
        <button type="button" className={`lateral-area${here ? ' aqui' : ''}${a.id === 'home' && section === 'home' ? ' activa' : ''}`}
                aria-expanded={a.id === 'home' ? undefined : expanded} aria-current={a.id === 'home' && section === 'home' ? 'page' : undefined}
                title={collapsed && !drawer ? t(`area.${a.id}`) : undefined} onClick={() => pickArea(a.id)}>
          <Icon {...ICON} />
          <span className="lateral-texto">{t(`area.${a.id}`)}</span>
          {a.id !== 'home' && <span className="lateral-flecha">{expanded ? <ChevronDown {...ICON} size={15} /> : <ChevronRight {...ICON} size={15} />}</span>}
        </button>
        {expanded && (
          <div className="lateral-sub" role="group" aria-label={t('area.ribbon').replace('{a}', t(`area.${a.id}`))}>
            {groups.map((g) => (
              <div key={g.id} className="lateral-grupo">
                {showGroupTitle(g) && <span className="lateral-titulo">{t(`areaGroup.${g.id}`)}</span>}
                {g.items.map((it) => {
                  if (it.dash) return <DashboardMenu key={it.dash} company={company} kind={it.dash} active={section === 'tableros' ? param : null} />
                  if (it.href) return <Link key={it.key} to={it.href} className="lateral-boton">{itemLabel(it)}</Link>
                  const active = isActive(it, section, param)
                  const adv = isAdvanced(it, navOpts)
                  return (
                    <button key={it} type="button" className={`lateral-boton${active ? ' activa' : ''}${adv ? ' avanzado' : ''}`}
                            aria-current={active ? 'page' : undefined}
                            title={[hint(screenOf(it)), adv ? t('area.auditorHint') : ''].filter(Boolean).join(' · ') || undefined}
                            onClick={() => go(it, adv)}>
                      {itemLabel(it)}
                      {adv && <span className="etiqueta-modo">{t('mode.auditor')}</span>}
                    </button>
                  )
                })}
              </div>
            ))}
            {a.id === 'config' && extra}
          </div>
        )}
      </li>
    )
  }

  const work = areas.filter((a) => !BOTTOM_AREAS.includes(a.id))
  const bottom = areas.filter((a) => BOTTOM_AREAS.includes(a.id))
  return (
    <nav className={`lateral${collapsed && !drawer ? ' plegada' : ''}${drawer ? ' cajon' : ''}`} aria-label={t('area.nav')}>
      <button type="button" className="lateral-empresa" onClick={onBack} title={t('side.change')}>
        <span className="lateral-avatar" aria-hidden="true">{initials(company.name)}</span>
        <span className="lateral-texto">
          <strong>{company.name}</strong>
          <small>{t(`territory.${company.tax_territory}`)}</small>
        </span>
        <ArrowLeftRight {...ICON} size={15} className="icono-svg lateral-flecha" />
      </button>
      <button type="button" className="lateral-buscar" onClick={onSearch} title={collapsed && !drawer ? t('side.search') : undefined}>
        <Search {...ICON} size={16} /> <span className="lateral-texto">{t('side.search')}</span>
        <kbd className="lateral-texto">Ctrl K</kbd>
      </button>
      {newItems.length > 0 && (
        <div className="lateral-nuevo" ref={newBox}>
          <button type="button" aria-expanded={newOpen} aria-controls="menu-nuevo" onClick={() => setNewOpen(!newOpen)}
                  title={collapsed && !drawer ? t('side.new') : undefined}>
            <Plus {...ICON} size={16} /> <span className="lateral-texto">{t('side.new')}</span>
          </button>
          {newOpen && (
            <ul id="menu-nuevo" className="lateral-nuevo-lista">
              {newItems.map((n) => (
                <li key={n.id}><button type="button" onClick={() => { setNewOpen(false); go(n.screen) }}>{t(`side.newItem.${n.id}`)}</button></li>
              ))}
            </ul>
          )}
        </div>
      )}
      <ul className="lateral-areas">{work.map(areaBlock)}</ul>
      <div className="lateral-pie">
        <ul className="lateral-areas">{bottom.map(areaBlock)}</ul>
        <div className="modo" role="group" aria-label={t('modeLabel')}>
          {['basic', 'auditor'].map((m) => (
            <button key={m} type="button" className={mode === m ? 'activo' : ''} aria-pressed={mode === m}
                    title={t(`modeHelp.${m}`)} onClick={() => onMode(m)}>
              {collapsed && !drawer ? t(`mode.${m}`).slice(0, 1) : t(`mode.${m}`)}
            </button>
          ))}
        </div>
        {!drawer && (
          <button type="button" className="lateral-plegar" aria-pressed={collapsed} onClick={() => onCollapse(!collapsed)}
                  title={collapsed ? t('side.expand') : undefined}>
            {collapsed ? <PanelLeftOpen {...ICON} size={16} /> : <PanelLeftClose {...ICON} size={16} />}
            <span className="lateral-texto">{collapsed ? t('side.expand') : t('side.collapse')}</span>
          </button>
        )}
      </div>
    </nav>
  )
}
