import { Fragment, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { markHalves } from '../wideLayout'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import Accounts from './Accounts'
import JournalEntryForm from './JournalEntryForm'
import GeneralJournal from './GeneralJournal'
import Partners from './Partners'
import Taxes from './Taxes'
import Invoices from './Invoices'
import TaxSettlement from './TaxSettlement'
import Reports from './Reports'
import Checks from './Checks'
import Assets from './Assets'
import Adjustments from './Adjustments'
import SubsequentEvents from './SubsequentEvents'
import Payroll from './Payroll'
import PayrollAgreement from './PayrollAgreement'
import Seasonal from './Seasonal'
import PayrollHours from './PayrollHours'
import PayrollSlip from './PayrollSlip'
import PayrollIrpf from './PayrollIrpf'
import PayrollTermination from './PayrollTermination'
import PersonnelZoom from './PersonnelZoom'
import TaxForms from './TaxForms'
import FinancialStatements from './FinancialStatements'
import YearClosing from './YearClosing'
import CorporateTax from './CorporateTax'
import Equity from './Equity'
import Financing from './Financing'
import Investments from './Investments'
import Grants from './Grants'
import EquityStatement from './EquityStatement'
import CaseStudy from './CaseStudy'
import CostCenters from './CostCenters'
import CostMonth from './CostMonth'
import CostSheet from './CostSheet'
import CostStandard from './CostStandard'
import CostMargin from './CostMargin'
import CostBudget from './CostBudget'
import CostBudgetVsActual from './CostBudgetVsActual'
import Stock from './Stock'
import Orders from './Orders'
import { RetailBehind, RetailCash, RetailCount, RetailMargin, RetailSector } from './Retail'
import AcceptOrder from './AcceptOrder'
import Recipes from './Recipes'
import Bookings from './Bookings'
import Allotments from './Allotments'
import Ric from './Ric'
import FfeReserve from './FfeReserve'
import PartnerStatement from './PartnerStatement'
import DailyClose from './DailyClose'
import Usali from './Usali'
import { HotelBundles, HotelDepartments, HotelStays } from './Hotel'
import { Contracts, Retentions } from './Contracts'
import ProductionReport from './ProductionReport'
import Today from './Today'
import WorkCalendar from './WorkCalendar'
import { Norms, Workforce } from './Workforce'
import { Outlays, Recurring, ServiceMargin, Timesheets } from './Services'
import { OnlineReturns, OnlineSettlements } from './Online'
import Abc from './Abc'
import Decisions from './Decisions'
import Forecast from './Forecast'
import MonthBar from './MonthBar'
import TempBadge from './TempBadge'
import SyntheticInfo from './SyntheticInfo'
import SideNav from './SideNav'
import { AREA_ICONS } from '../sidebar'
import { companyInitials as initials } from '../inicio'
import GoTo from './GoTo'
import { LayoutGrid, Menu, Plus, Search } from 'lucide-react'
import { ICON } from '../icons'
import { SCREENS } from '../screens'
import { MOBILE_BAR, areaOf, isAdvanced, newActions, searchEntries, visibleAreas } from '../areas'
import Dashboard from './Dashboard'
import Entries from './Entries'
import Withholdings from './Withholdings'
import Payments from './Payments'
import Treasury from './Treasury'
import ProRata from './ProRata'
import CashFlow from './CashFlow'
import Together from './Together'
import Ratios from './Ratios'
import HorizontalAnalysis from './HorizontalAnalysis'
import AnnualReport from './AnnualReport'
import AiPanel from './AiPanel'
import { AiProvider } from './AiContext'
import CompanyAccess from './CompanyAccess'
import EntryDetail from './EntryDetail'
import DeleteCompany from './DeleteCompany'
import Home from './Home'
import Term from './Term'
import { SECTION_TERM } from '../glossary'
import { companyPath, navigate, useHashRoute } from '../router'
import ErrorBox from './ErrorBox'
import Loading from './Loading'
import { computeWorkDate } from '../workDate'

// Modo elegido: se guarda en este navegador (si no deja guardar, siempre empieza en Básico)
const savedMode = () => { try { return localStorage.getItem('erp-modo') === 'auditor' ? 'auditor' : 'basic' } catch { return 'basic' } }
const saveMode = (m) => { try { localStorage.setItem('erp-modo', m) } catch { /* sin almacenamiento */ } }
// v0.70.0 · Barra lateral plegada o no: se recuerda en este navegador
const savedFold = () => { try { return localStorage.getItem('erp-menu-plegado') === '1' } catch { return false } }
const saveFold = (v) => { try { localStorage.setItem('erp-menu-plegado', v ? '1' : '0') } catch { /* sin almacenamiento */ } }

//   readOnly   → empresa demo de otro usuario (o rol viewer): solo consultar
//   canPublish → el propietario de la app o el titular de los datos (Miembro) publican/despublican la demo
//   isOwner    → el propietario de la app: ve el apartado Accesos (quién entra y con qué rol)
export default function CompanyView({ company: base, readOnly, canPublish, isOwner, onChanged, onBack }) {
  const { t } = useI18n()

  // FECHA DE TRABAJO (la «fecha de trabajo» de los ERP): hoy si la empresa está al día; si es histórica o importada, la de su
  // último asiento. Se calcula una vez al abrir la empresa y las pantallas la leen de company.work_date.
  const [work, setWork] = useState(null)
  const [workMonth, setWorkMonth] = useState(null)   // v0.47.0 · contabilidad mes a mes: el mes abierto (erp.work_month)
  const [monthKey, setMonthKey] = useState(0)        // se vuelve a leer al cerrar o reabrir un mes
  // v0.41.1 · pantalla ancha: empareja las tarjetas pequeñas (y vuelve a mirarlo cuando la pantalla carga sus datos)
  const contentRef = useRef(null)
  useLayoutEffect(() => {
    const el = contentRef.current
    if (!el) return
    markHalves(el)
    const obs = new MutationObserver(() => markHalves(el))
    obs.observe(el, { childList: true, subtree: true })
    // v0.71.0 · la colocación depende de la altura de las tarjetas, que cambia con el ancho de la ventana
    let timer
    const onResize = () => { clearTimeout(timer); timer = setTimeout(() => markHalves(el), 150) }
    window.addEventListener('resize', onResize)
    return () => { obs.disconnect(); window.removeEventListener('resize', onResize); clearTimeout(timer) }
  }, [])

  useEffect(() => {
    let alive = true
    Promise.all([
      supabase.from('fiscal_years').select('starting_date, ending_date, status').eq('company_id', base.id),
      supabase.from('journal_entries').select('posting_date').eq('company_id', base.id).eq('status', 'posted')
        .order('posting_date', { ascending: false }).limit(1),
      base.monthly ? supabase.rpc('work_month', { p_company: base.id }) : Promise.resolve({ data: null }),
    ]).then(([y, e, w]) => {
      if (!alive) return
      // Mes a mes: la fecha de trabajo es la del mes abierto (la del último asiento del mes o el día 1)
      const wm = base.monthly && w.data?.year ? w.data : null
      setWorkMonth(wm)
      setWork(wm?.work_date ?? computeWorkDate({ years: y.data ?? [], lastPosted: e.data?.[0]?.posting_date ?? null }))
    })
    return () => { alive = false }
  }, [base.id, base.monthly, monthKey])
  const company = useMemo(() => ({ ...base, work_date: work ?? undefined, work_month: workMonth ?? undefined }), [base, work, workMonth])
  const [mode, setModeState] = useState(savedMode)
  const setMode = (m) => { setModeState(m); saveMode(m) }

  // Pantallas a las que tiene acceso (en los dos modos): el modo solo cambia el menú, no los permisos
  const screens = SCREENS.filter((s) => !(s.write && readOnly) && !(s.owner && !(isOwner && company.my_role === 'admin'))
    && !(s.caseOnly && !company.case_key))
  const allowed = screens.map((s) => s.id)
  const byId = Object.fromEntries(screens.map((s) => [s.id, s]))
  // v0.63.0 · las áreas arriba y la cinta (ADR 0072): lo que se ve depende de los permisos y del modo
  const navOpts = { allowed: new Set(allowed), basic: new Set(screens.filter((s) => s.basic).map((s) => s.id)), isBasic: mode === 'basic' }

  // Textos del menú: el de la liquidación dice IVA (303) o IGIC (420) según el territorio
  const tax = company.tax_territory === 'canary_islands' ? { tax: 'IGIC', form: '420' } : { tax: 'IVA', form: '303' }
  const label = (id) => t(`nav.${id}.label`).replace('{tax}', tax.tax).replace('{form}', tax.form)
  const sub = (id) => t(`nav.${id}.sub`).replace('{tax}', tax.tax).replace('{form}', tax.form)

  // La pantalla sale de la dirección (#/empresa/<id>/<pantalla>): el botón atrás, recargar y compartir el enlace funcionan.
  // Si no viene o no está permitida (p. ej. "entry" en una demo), se abre el Inicio.
  const route = useHashRoute()
  const fromRoute = route[0] === 'empresa' && route[1] === company.id ? route[2] : null
  const section = allowed.includes(fromRoute) ? fromRoute : 'home'
  // Lo que va detrás de la pantalla: asiento/<año>/<nº> · reports/mayor/<cuenta>/<año>
  const params = section === fromRoute ? route.slice(3) : []
  useEffect(() => {
    if (fromRoute !== section) navigate(companyPath(company.id, section), { replace: true })
  }, [fromRoute, section, company.id])
  // Pantalla del modo Auditor abierta en modo Básico (por un enlace o desde el Inicio): se muestra con un aviso
  const advanced = mode === 'basic' && !byId[section]?.basic

  const [refreshKey, setRefreshKey] = useState(0)
  const [error, setError] = useState('')
  const [draft, setDraft] = useState(null)   // asiento propuesto por el Tutor de asientos

  function go(id) {
    navigate(companyPath(company.id, id))
    window.scrollTo?.({ top: 0 })
  }

  // Publicar como demo: se pide la mención y que acepte que los datos serán públicos. Despublicar es directo.
  const [publishing, setPublishing] = useState(null)   // { credit, accepted } mientras se rellena
  async function setDemo(demo, credit) {
    setError('')
    const { error } = await supabase.rpc('set_company_demo', { p_company: company.id, p_demo: demo, p_credit: credit ?? null })
    if (error) return setError(error.message)
    setPublishing(null)
    onChanged({ ...company, is_demo: demo, data_credit: credit?.trim() || company.data_credit })
  }

  // Borrar la empresa: solo su admin, y nunca mientras sea una demo publicada (primero se despublica)
  const [deleting, setDeleting] = useState(false)
  const canDelete = company.my_role === 'admin'

  // El área de la pantalla abierta (la barra lateral despliega esa)
  const area = areaOf(section)
  const companyActions = canPublish || canDelete
  const areas = visibleAreas(navOpts, { companyActions })
  // La ruta Área › Pantalla (en Tesorería, la pestaña abierta)
  const crumb = section === 'treasury' ? t(`areaItem.treasury_${['forecast', 'reconcile', 'bills', 'remittances'].includes(params[0]) ? params[0] : 'accounts'}`) : label(section)

  // v0.70.0 · Barra lateral (ADR 0081): plegada o no, el cajón del móvil, «Ir a…» y «+ Nuevo»
  const [collapsed, setCollapsedState] = useState(savedFold)
  const setCollapsed = (v) => { setCollapsedState(v); saveFold(v) }
  const [drawer, setDrawer] = useState(false)
  const [search, setSearch] = useState(false)
  const [newSheet, setNewSheet] = useState(false)
  const newItems = readOnly ? [] : newActions(new Set(allowed))
  const entries = searchEntries(areas, navOpts)
  const entryName = (e) => {
    const it = e.item
    if (it === 'home') return t('area.home')
    if (typeof it !== 'string') return t(`areaItem.${it.key}`)
    const [s0, p] = it.split('/')
    if (!p && s0 === 'ecpn') return t('areaItem.ecpn')
    return p ? t(`areaItem.${s0}_${p}`) : (s0 === 'treasury' ? t('areaItem.treasury_accounts') : label(s0))
  }
  const entryWhere = (e) => (e.area === 'home' ? '' : [t(`area.${e.area}`), e.group ? t(`areaGroup.${e.group}`) : ''].filter(Boolean).join(' › '))
  function pickEntry(e) {
    setSearch(false); setDrawer(false)
    if (typeof e.item !== 'string') return navigate(e.item.href)
    if (isAdvanced(e.item, navOpts)) setMode('auditor')
    go(e.item)
  }
  // Ctrl K (⌘ K en Mac) abre «Ir a…» desde cualquier pantalla de la empresa; Escape cierra el cajón del móvil
  useEffect(() => {
    function keys(e) {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') { e.preventDefault(); setSearch(true) }
      if (e.key === 'Escape') { setDrawer(false); setNewSheet(false) }
    }
    window.addEventListener('keydown', keys)
    return () => window.removeEventListener('keydown', keys)
  }, [])

  // v0.41.2 · «Pasar al asiento» desde el Tutor del panel: lleva la propuesta a Nuevo asiento (estés donde estés)
  function draftFromTutor(d) {
    setDraft(d)
    if (section !== 'entry') go('entry')
  }

  const navProps = { company, areas, area, section, param: params[0] ?? null, navOpts, label, hint: sub, mode, onMode: setMode,
    onBack, onSearch: () => { setDrawer(false); setSearch(true) }, newItems, extra: (canPublish || canDelete) ? (
    <div className="lateral-grupo">
      <span className="lateral-titulo">{t('areaGroup.companyActions')}</span>
      {canPublish && (
        <button type="button" className="lateral-boton"
                onClick={() => { setDrawer(false); (company.is_demo ? setDemo(false) : setPublishing({ credit: company.data_credit ?? '', accepted: false })) }}>
          {company.is_demo ? t('unpublishDemo') : t('publishDemo')}
        </button>
      )}
      {canDelete && (
        <button type="button" className="lateral-boton peligro" disabled={company.is_demo}
                title={company.is_demo ? t('deleteCompanyDemoHint') : undefined}
                onClick={() => { setDrawer(false); setDeleting(true); window.scrollTo?.({ top: 0 }) }}>
          {t('deleteCompanyMenu')}
        </button>
      )}
    </div>) : null }
  const BAR_ICONS = { home: AREA_ICONS.home, journal: AREA_ICONS.accounting, reports: AREA_ICONS.reports }
  function barButton(b) {
    const Icon = BAR_ICONS[b.id]
    const on = b.id === 'reports' ? area === 'reports' : section === b.screen
    return (
      <button key={b.id} type="button" className={on ? 'activa' : ''} aria-current={on ? 'page' : undefined} onClick={() => go(b.screen)}>
        <Icon {...ICON} size={20} /><span>{t(`side.bar_${b.id}`)}</span>
      </button>
    )
  }

  return (
    <AiProvider company={company}>
    <div className={`empresa-layout${collapsed ? ' menu-plegado' : ''}`}>
      {/* v0.70.0 · La barra lateral (ADR 0081): sustituye a las pestañas y la cinta de la v0.63.0 */}
      <SideNav {...navProps} collapsed={collapsed} onCollapse={setCollapsed} />
      {/* En el móvil, la misma barra en un cajón que se abre con «Menú» */}
      {drawer && (
        <div className="cajon-fondo" onClick={(e) => { if (e.target === e.currentTarget) setDrawer(false) }}>
          <SideNav {...navProps} drawer onClose={() => setDrawer(false)} />
        </div>
      )}
      <div className="empresa-principal">
      {/* v0.70.0 · Móvil: una sola línea arriba (menú, empresa y ruta, buscar) */}
      <div className="movil-cabecera">
        <button type="button" className="icono" aria-label={t('side.menu')} aria-expanded={drawer} onClick={() => setDrawer(true)}><Menu {...ICON} size={22} /></button>
        <span className="lateral-avatar" aria-hidden="true">{initials(company.name)}</span>
        <span className="movil-titulo">
          <strong>{company.name} {company.is_demo && <span className="insignia">{t('demoBadge')}</span>}</strong>
          <small>{section === 'home' ? t(`territory.${company.tax_territory}`) : `${area !== 'home' ? `${t(`area.${area}`)} › ` : ''}${crumb}`}</small>
        </span>
        <button type="button" className="icono" aria-label={t('side.search')} onClick={() => setSearch(true)}><Search {...ICON} size={20} /></button>
      </div>
      {company.data_credit && <p className="mencion">📊 {company.data_credit}</p>}
      {company.monthly && workMonth && (
        <MonthBar company={company} readOnly={readOnly} onChanged={() => { setWork(null); setMonthKey((k) => k + 1); setRefreshKey((k) => k + 1) }} />)}
      {/* v0.49.0 · Empresa temporal de un registrado: cuándo se borra */}
      {company.temporary && <TempBadge company={company} />}
      {/* v0.59.0 · Empresa sintética: su semilla y «Copiar datos para informar de un error» */}
      {company.synthetic_seed && (
        <SyntheticInfo company={company} onDone={() => { onChanged({ id: company.id, synthetic_left: 0 }); setRefreshKey((k) => k + 1) }} />)}

      <section className="empresa-contenido" ref={contentRef}>
        {readOnly && <p className="solo-lectura">👁 {t('readOnly')}</p>}
        <ErrorBox error={error} company={company} />
        {company.is_data_owner && <p className="titular">🤝 {t('dataOwnerBanner')}</p>}
        {deleting && !company.is_demo && (
          <DeleteCompany company={company} onCancel={() => setDeleting(false)} onDeleted={onBack} />
        )}
        {publishing && (
          <section className="tarjeta publicar-demo">
            <h2>{t('publishTitle')}</h2>
            <p className="ayuda">{t('publishIntro')}</p>
            <label>{t('publishCredit')}
              <input maxLength={200} value={publishing.credit} placeholder={t('publishCreditPlaceholder')}
                     onChange={(e) => setPublishing({ ...publishing, credit: e.target.value })} />
            </label>
            <label className="opcion">
              <input type="checkbox" checked={publishing.accepted}
                     onChange={(e) => setPublishing({ ...publishing, accepted: e.target.checked })} />
              {t('publishAccept')}
            </label>
            <div className="fila">
              <button type="button" className="secundario" onClick={() => setPublishing(null)}>{t('cancel')}</button>
              <button type="button" disabled={!publishing.accepted} onClick={() => setDemo(true, publishing.credit)}>{t('publishDemo')}</button>
            </div>
          </section>
        )}
        {section !== 'home' && (
          <p className="ruta">
            {area !== 'home' && <>{t(`area.${area}`)} › </>}
            {SECTION_TERM[section] ? <Term id={SECTION_TERM[section]}>{crumb}</Term> : crumb}
          </p>
        )}
        {advanced && (
          <p className="aviso-modo">
            🔍 {t('modeAdvancedScreen')}
            <button type="button" className="enlace" onClick={() => setMode('auditor')}>{t('modeSwitchAuditor')}</button>
          </p>
        )}

        {work === null ? <Loading /> : (<Fragment key={`mes-${monthKey}`}>{/* v0.47.0 · al cerrar o reabrir un mes, las pantallas empiezan con la fecha nueva */}
        {section === 'tableros' && <Dashboard key={params[0] ?? 'resumen'} company={company} code={params[0] ?? 'resumen'} />}
        {section === 'home' && <Home company={company} readOnly={readOnly} mode={mode} onAuditor={() => setMode('auditor')} />}
        {section === 'today' && <Today key={params[0] ?? 'hoy'} company={company} readOnly={readOnly} date={params[0]} />}
        {section === 'production_report' && <ProductionReport company={company} readOnly={readOnly} />}
        {section === 'work_calendar' && <WorkCalendar company={company} readOnly={readOnly} />}
        {section === 'workforce' && <Workforce company={company} readOnly={readOnly} />}
        {section === 'norms' && <Norms company={company} readOnly={readOnly} />}
        {section === 'entry' && !readOnly && (
          <JournalEntryForm key={params[0] ?? 'nuevo'} company={company} draft={draft} editId={params[0]} onPosted={() => setRefreshKey((k) => k + 1)} />
        )}
        {section === 'entries' && <Entries company={company} readOnly={readOnly} refreshKey={refreshKey} />}
        {section === 'journal' && <GeneralJournal company={company} readOnly={readOnly} refreshKey={refreshKey} />}
        {section === 'corporate_tax' && <CorporateTax company={company} readOnly={readOnly} />}
        {section === 'closing' && <YearClosing company={company} readOnly={readOnly} />}
        {section === 'equity' && <Equity company={company} readOnly={readOnly} />}
        {section === 'financing' && <Financing company={company} readOnly={readOnly} />}
        {section === 'investments' && <Investments company={company} readOnly={readOnly} />}
        {section === 'grants' && <Grants company={company} readOnly={readOnly} />}
        {section === 'ecpn' && <EquityStatement company={company} />}
        {section === 'case' && <CaseStudy company={company} />}
        {section === 'retail_cash' && <RetailCash company={company} readOnly={readOnly} />}
        {section === 'retail_count' && <RetailCount company={company} readOnly={readOnly} />}
        {section === 'retail_margin' && <RetailMargin company={company} />}
        {section === 'retail_sector' && <RetailSector company={company} readOnly={readOnly} />}
        {section === 'retail_behind' && <RetailBehind company={company} />}
        {section === 'hotel_stays' && <HotelStays company={company} readOnly={readOnly} />}
        {section === 'hotel_bundles' && <HotelBundles company={company} readOnly={readOnly} />}
        {section === 'hotel_usali' && <Usali key={params.slice(0, 2).join('/') || 'mes'} company={company} readOnly={readOnly} month={params[0]} line={params[1]} />}
        {section === 'hotel_departments' && <HotelDepartments company={company} readOnly={readOnly} />}
        {section === 'recipes' && <Recipes key={params[0] ?? 'ultimo'} company={company} readOnly={readOnly} month={params[0]} />}
        {section === 'bookings' && <Bookings key={params[0] ?? 'proximo'} company={company} readOnly={readOnly} month={params[0]} />}
        {section === 'ric' && <Ric company={company} readOnly={readOnly} />}
        {section === 'ffe_reserve' && <FfeReserve company={company} readOnly={readOnly} />}
        {section === 'allotments' && <Allotments key={params[0] ?? 'ultimo'} company={company} readOnly={readOnly} month={params[0]} />}
        {section === 'statement' && <PartnerStatement key={params[1] ?? 'hoy'} company={company} readOnly={readOnly} partner={params[0]} date={params[1]} />}
        {section === 'daily_close' && <DailyClose key={params[0] ?? 'ultimo'} company={company} readOnly={readOnly} date={params[0]} />}
        {section === 'accept_order' && <AcceptOrder company={company} readOnly={readOnly} />}
        {section === 'online_settlements' && <OnlineSettlements company={company} readOnly={readOnly} />}
        {section === 'recurring' && <Recurring company={company} readOnly={readOnly} />}
        {section === 'outlays' && <Outlays company={company} readOnly={readOnly} />}
        {section === 'timesheets' && <Timesheets company={company} readOnly={readOnly} />}
        {section === 'service_margin' && <ServiceMargin company={company} />}
        {section === 'contracts' && <Contracts company={company} readOnly={readOnly} />}
        {section === 'retentions' && <Retentions company={company} readOnly={readOnly} />}
        {section === 'online_returns' && <OnlineReturns company={company} readOnly={readOnly} />}
        {section === 'cost_centers' && <CostCenters company={company} readOnly={readOnly} />}
        {section === 'cost_month' && <CostMonth company={company} readOnly={readOnly} />}
        {section === 'stock' && <Stock company={company} readOnly={readOnly} />}
        {section === 'orders' && <Orders company={company} readOnly={readOnly} />}
        {section === 'abc' && <Abc company={company} readOnly={readOnly} />}
        {section === 'decisions' && <Decisions company={company} />}
        {section === 'forecast' && <Forecast company={company} readOnly={readOnly} />}
        {section === 'cost_sheet' && <CostSheet company={company} />}
        {section === 'cost_standard' && <CostStandard company={company} />}
        {section === 'cost_margin' && <CostMargin company={company} />}
        {section === 'cost_budget' && <CostBudget company={company} readOnly={readOnly} />}
        {section === 'cost_budget_actual' && <CostBudgetVsActual company={company} />}
        {section === 'invoices' && <Invoices company={company} readOnly={readOnly} />}
        {section === 'payments' && <Payments company={company} readOnly={readOnly} />}
        {section === 'treasury' && <Treasury company={company} readOnly={readOnly} tab={params[0]} />}
        {section === 'assets' && <Assets company={company} readOnly={readOnly} />}
        {section === 'adjustments' && <Adjustments company={company} readOnly={readOnly} />}
        {section === 'subsequent' && <SubsequentEvents company={company} readOnly={readOnly} />}
        {section === 'payroll' && <Payroll company={company} readOnly={readOnly} />}
        {section === 'payroll_agreement' && <PayrollAgreement company={company} readOnly={readOnly} />}
        {section === 'seasonal' && <Seasonal key={params[0] ?? 'hoy'} company={company} readOnly={readOnly} date={params[0]} />}
        {section === 'payroll_hours' && <PayrollHours company={company} readOnly={readOnly} />}
        {section === 'payroll_slip' && <PayrollSlip key={params[0] ?? 'ultima'} company={company} initial={params[0]} />}
        {section === 'payroll_irpf' && <PayrollIrpf key={params[0] ?? 'ultima'} company={company} initial={params[0]} />}
        {section === 'payroll_termination' && <PayrollTermination company={company} readOnly={readOnly} />}
        {section === 'personnel' && <PersonnelZoom key={params[0] ?? 'mes'} company={company} initial={params[0]} />}
        {section === 'settlement' && <TaxSettlement company={company} readOnly={readOnly} />}
        {section === 'forms' && <TaxForms company={company} />}
        {section === 'prorata' && <ProRata company={company} readOnly={readOnly} />}
        {section === 'withholdings' && <Withholdings company={company} />}
        {section === 'taxes' && <Taxes company={company} readOnly={readOnly} onChanged={onChanged} />}
        {section === 'together' && <Together key={params.join('/')} company={company} params={params} />}
        {section === 'balance' && <FinancialStatements key={params.join('/')} company={company} statement="balance" params={params} />}
        {section === 'pyg' && <FinancialStatements key={params.join('/')} company={company} statement="pyg" params={params} />}
        {section === 'cashflow' && <CashFlow key={params.join('/')} company={company} params={params} />}
        {section === 'ratios' && <Ratios key={params.join('/')} company={company} params={params} />}
        {section === 'horizontal' && <HorizontalAnalysis company={company} />}
        {section === 'memory' && <AnnualReport company={company} readOnly={readOnly} />}
        {section === 'reports' && <Reports company={company} params={params} />}
        {section === 'checks' && <Checks company={company} readOnly={readOnly} onChanged={onChanged} />}
        {section === 'asiento' && <EntryDetail key={params.join('/')} company={company} year={params[0]} entryNo={params[1]} />}
        {section === 'accounts' && <Accounts company={company} readOnly={readOnly} />}
        {section === 'partners' && <Partners company={company} readOnly={readOnly} />}
        {section === 'access' && isOwner && <CompanyAccess company={company} />}
        </Fragment>)}
      </section>
      </div>
      {/* v0.70.0 · Móvil: la barra de abajo con lo de cada día, «+ Nuevo» en el centro y «Menú» */}
      <nav className="movil-barra" aria-label={t('side.bar')}>
        {MOBILE_BAR.filter((b) => b.screen === 'home' || allowed.includes(b.screen)).slice(0, 2).map((b) => barButton(b))}
        {newItems.length > 0 && (
          <div className="movil-nuevo">
            <button type="button" className="mas" aria-label={t('side.new')} aria-expanded={newSheet} onClick={() => setNewSheet(!newSheet)}><Plus {...ICON} size={22} /></button>
            {newSheet && (
              <ul className="lateral-nuevo-lista">
                {newItems.map((n) => <li key={n.id}><button type="button" onClick={() => { setNewSheet(false); go(n.screen) }}>{t(`side.newItem.${n.id}`)}</button></li>)}
              </ul>
            )}
          </div>
        )}
        {MOBILE_BAR.filter((b) => allowed.includes(b.screen)).slice(2).map((b) => barButton(b))}
        <button type="button" className={drawer ? 'activa' : ''} onClick={() => setDrawer(true)}><LayoutGrid {...ICON} size={20} /><span>{t('side.menu')}</span></button>
      </nav>
      <GoTo open={search} entries={entries} name={entryName} where={entryWhere} onPick={pickEntry} onClose={() => setSearch(false)} />
      <AiPanel company={company} canWrite={!readOnly} onDraft={draftFromTutor} />
    </div>
    </AiProvider>
  )
}
