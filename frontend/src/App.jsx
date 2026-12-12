import { useEffect, useState } from 'react'
import { supabase } from './supabase'
import { I18nProvider, useI18n } from './i18n'
import { NoticeProvider } from './components/Notice'
import Companies from './components/Companies'
import BusyBar from './components/BusyBar'
import Landing from './components/Landing'
import Glossary from './components/Glossary'
import Practice from './components/Practice'
import Pgc from './components/Pgc'
import TempKeeper from './components/TempKeeper'
import Link from './components/Link'
import ThemeSwitch from './components/ThemeSwitch'
import { useTheme } from './useTheme'
import { useHashRoute } from './router'
import { BookMarked, BookOpen, GraduationCap, LogIn, Menu, X } from 'lucide-react'
import { openAccess, scrollToSection } from './landing'
import { ICON } from './icons'
import { APP_VERSION, versionLabel } from './version'

export default function App() {
  const [session, setSession] = useState(null)

  useEffect(() => {
    // Enlace para compartir: https://…/?demo abre la entrada con el botón de la demo destacado.
    // Ya NO se crea el invitado solo al cargar la página: hace falta pulsar el botón (y el CAPTCHA),
    // para que un robot que visite el enlace no llene la base de datos de usuarios anónimos.
    supabase.auth.getSession().then(({ data }) => setSession(data.session))
    const { data } = supabase.auth.onAuthStateChange((_event, s) => setSession(s))
    return () => data.subscription.unsubscribe()
  }, [])

  return (
    <I18nProvider session={session}>
      <NoticeProvider>
        <Layout session={session} />
      </NoticeProvider>
    </I18nProvider>
  )
}

function Layout({ session }) {
  const { t } = useI18n()
  const theme = useTheme()   // v0.66.1 · el logo de la portada sigue al tema elegido
  const [menu, setMenu] = useState(false)   // v0.66.1 · menú de la portada en pantallas estrechas
  const go = (id) => { setMenu(false); scrollToSection(id) }
  const route = useHashRoute()   // #/glosario se abre con sesión o sin ella; #/practicar (v0.40.0) necesita sesión: guarda tu progreso; #/pgc (v0.48.0) también: los datos los lee quien ha entrado
  return (
    <main>
      {/* Aviso "Cargando…" arriba mientras llegan datos de Supabase (v0.25.0) */}
      <BusyBar />
      {/* v0.49.0 · Latido de las empresas temporales (no se ve) */}
      {session && <TempKeeper session={session} />}
      <header className="cabecera">
        {/* v0.60.4 · en la portada, el logo (con el lema dentro); el nombre sigue en el h1 para los lectores de pantalla */}
        {!session && route[0] !== 'glosario'
          ? <p className="cabecera-logo">
              {/* v0.66.1 · portada clara: el logo según el tema; el h1 es el título de la portada (un solo h1) */}
              <img src={theme === 'dark' ? '/logo-oscuro.svg' : '/logo-claro.svg'} width="1091" height="300"
                   alt={`${t('appTitle')} · ${t('landingTagline')}`} />
            </p>
          : session && (route.length === 0 || route[0] === 'empresa')
            // v0.69.0 · en el Inicio tras entrar, el mismo logo que la portada (dentro del h1, con el nombre en el alt); v0.70.0: también dentro de una empresa
            ? <h1 className="cabecera-logo">
                <img src={theme === 'dark' ? '/logo-oscuro.svg' : '/logo-claro.svg'} width="1091" height="300"
                     alt={`${t('appTitle')} · ${t('landingTagline')}`} />
              </h1>
            : <h1>{t('appTitle')}</h1>}
        {/* v0.66.0 · menú de la portada: lleva a sus secciones sin tocar la ruta */}
        {!session && route[0] !== 'glosario' && (
          <nav className={menu ? 'portada-menu abierto' : 'portada-menu'} aria-label={t('landingLinks')}>
            {/* v0.66.1 · en pantallas estrechas el menú se despliega con este botón (también con el teclado) */}
            <button type="button" className="menu-boton" aria-expanded={menu} aria-controls="portada-menu-lista"
                    onClick={() => setMenu(!menu)}>
              {menu ? <X {...ICON} /> : <Menu {...ICON} />} <span>{t('landingMenu')}</span>
            </button>
            <div id="portada-menu-lista" className="menu-lista">
              {/* v0.68.0-boceto · el menú del boceto: Inicio, Características y Beneficios (v0.68.1: sin «Documentación» ni «Vídeos», que solo llevaban a GitHub y YouTube) */}
              <button type="button" className="activa" onClick={() => { setMenu(false); window.scrollTo({ top: 0, behavior: 'smooth' }) }}>{t('landingB.nav.home')}</button>
              <button type="button" onClick={() => go('funciones')}>{t('landingB.nav.features')}</button>
              <button type="button" onClick={() => go('por-que')}>{t('landingB.nav.benefits')}</button>
            </div>
          </nav>
        )}
        <div className="cabecera-acciones">
          {session && <Link to="/practicar" className="enlace-glosario" aria-label={t('practice')}><GraduationCap {...ICON} /> <span>{t('practice')}</span></Link>}
          {session && <Link to="/pgc" className="enlace-glosario" aria-label={t('pgc.title')}><BookMarked {...ICON} /> <span>{t('pgc.button')}</span></Link>}
          <Link to="/glosario" className="enlace-glosario" aria-label={t('glossary')}><BookOpen {...ICON} /> <span>{t('glossary')}</span></Link>
          {/* v0.74.0 · la versión de la app, siempre a la vista (en todas las pantallas) */}
          <span className="version-app" title={t('appVersion').replace('{v}', APP_VERSION)} aria-label={t('appVersion').replace('{v}', APP_VERSION)}>{versionLabel()}</span>
          <LanguageSwitch />
          {/* v0.66.1 · claro / oscuro (con sesión y sin ella) */}
          <ThemeSwitch />
          {/* v0.59.3 · sin sesión, en la portada: abre el acceso (v0.67.0: cuadro de diálogo; sin tocar el hash, que es la ruta) */}
          {!session && route[0] !== 'glosario' && (
            <button type="button" className="boton-cabecera" aria-label={t('landingSignIn')} onClick={() => openAccess()}>
              <LogIn {...ICON} /> <span>{t('landingSignIn')}</span>
            </button>
          )}
        </div>
      </header>
      {route[0] === 'glosario' ? <Glossary />
        : !session ? <Landing />
          : route[0] === 'practicar' ? <Practice exerciseKey={route[1]} />
            : route[0] === 'pgc' ? <Pgc route={route.slice(1)} />
              : <Companies session={session} />}
    </main>
  )
}

// Banderas dibujadas en SVG: Windows no muestra los emojis de banderas (🇪🇸 se ve como "ES")
function FlagES() {
  return (
    <svg viewBox="0 0 30 20" aria-hidden="true">
      <rect width="30" height="20" fill="#AA151B" />
      <rect y="5" width="30" height="10" fill="#F1BF00" />
    </svg>
  )
}

function FlagGB() {
  return (
    <svg viewBox="0 0 60 30" aria-hidden="true">
      <clipPath id="gb-diagonales"><path d="M30,15 h30 v15 z v15 h-30 z h-30 v-15 z v-15 h30 z" /></clipPath>
      <rect width="60" height="30" fill="#012169" />
      <path d="M0,0 L60,30 M60,0 L0,30" stroke="#fff" strokeWidth="6" />
      <path d="M0,0 L60,30 M60,0 L0,30" clipPath="url(#gb-diagonales)" stroke="#C8102E" strokeWidth="4" />
      <path d="M30,0 v30 M0,15 h60" stroke="#fff" strokeWidth="10" />
      <path d="M30,0 v30 M0,15 h60" stroke="#C8102E" strokeWidth="6" />
    </svg>
  )
}

// Selector de idioma con bandera, como el selector de idioma de las webs de los ERP
function LanguageSwitch() {
  const { language, changeLanguage, t } = useI18n()
  return (
    <div className="idiomas" role="group" aria-label={t('language')}>
      {[['es', 'ES', FlagES], ['en', 'EN', FlagGB]].map(([code, label, Flag]) => (
        <button key={code} type="button" className={language === code ? 'activo' : ''}
                aria-pressed={language === code} onClick={() => changeLanguage(code)}>
          <Flag /> {label}
        </button>
      ))}
    </div>
  )
}
