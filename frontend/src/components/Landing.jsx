import { useEffect, useRef, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { useNotice } from '../notice'
import ErrorBox from './ErrorBox'
import Turnstile, { CAPTCHA_KEY } from './Turnstile'
import { BriefcaseBusiness, CirclePlay, Code2, Eye, LogIn, MailCheck, X } from 'lucide-react'
import { ICON } from '../icons'
import { ACCESS_EVENT, FEATURES, LINKEDIN, REPO, YOUTUBE } from '../landing'
import LandingCharts from './LandingCharts'
import ProductPreview from './ProductPreview'
import JournalEntry from './JournalEntry'

const MIN_PASSWORD = 8   // el mismo mínimo que "Cambiar contraseña"

// PANTALLA DE ENTRADA (sin sesión).
// v0.67.0 («Cuaderno contable», versión ligera): la primera pantalla dice una sola cosa (título, frase y 2 botones) y el
// acceso (entrar y crear cuenta) se abre en un cuadro de diálogo, desde aquí o desde la cabecera (openAccess). Cambia la
// decisión de la v0.66.0 (acceso fijo arriba) a petición de Diosvely. Debajo, la vista de la app a todo el ancho con un
// asiento que cuadra (JournalEntry), las funciones como el índice de un libro, un gráfico cada vez (pestañas) y el cierre
// como la línea de sumas, con doble raya.
// El CAPTCHA (Turnstile) se pinta en la portada mientras el diálogo está cerrado y dentro del diálogo cuando se abre: un
// diálogo modal deja inerte lo de detrás, así que el widget tiene que estar donde se puede usar. Cada token vale una vez.
// La lógica de entrar, crear cuenta e invitado es la de v0.26.0 / v0.28.0; el alta y el error del invitado se confirman
// en el cuadro de avisos (v0.59.1), que se abre DESPUÉS de cerrar el diálogo de acceso para que no quede detrás.
export default function Landing() {
  const { t, language } = useI18n()
  const notice = useNotice()
  const dialog = useRef(null)
  const [open, setOpen] = useState(false)        // diálogo de acceso abierto
  const [tab, setTab] = useState('signin')       // 'signin' | 'signup'
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [show, setShow] = useState(false)        // mostrar la contraseña
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [sent, setSent] = useState(false)        // cuenta creada: falta confirmar el correo
  // CAPTCHA (Turnstile): un token por intento. Sin clave configurada no se pide.
  const [token, setToken] = useState(null)
  const [round, setRound] = useState(0)          // al cambiar, el widget pide un token nuevo
  const waiting = Boolean(CAPTCHA_KEY) && !token
  const captcha = CAPTCHA_KEY ? { captchaToken: token } : undefined
  const used = () => setRound((r) => r + 1)
  const fromLink = new URLSearchParams(window.location.search).has('demo')   // llegó con ?demo

  const reset = (next) => { setTab(next); setError(''); setSent(false); setShow(false) }
  const openDialog = (next = 'signin') => {
    reset(next); setToken(null); setOpen(true)
    if (!dialog.current?.open) dialog.current?.showModal?.()
  }
  const closeDialog = () => { if (dialog.current?.open) dialog.current.close(); setOpen(false); setToken(null) }
  // La cabecera abre el diálogo con un evento (openAccess en landing.js), sin tocar el hash de la ruta
  useEffect(() => {
    const onOpen = () => openDialog('signin')
    window.addEventListener(ACCESS_EVENT, onOpen)
    return () => window.removeEventListener(ACCESS_EVENT, onOpen)
  })

  // Invitado: sesión anónima de Supabase, solo puede ver las empresas demo
  async function guest() {
    setError(''); setBusy(true)
    const { error } = await supabase.auth.signInAnonymously({ options: captcha })
    setBusy(false); used()
    if (error) notice.error(error, { before: t('landingGuestFailed') })
  }

  async function submit(e) {
    e.preventDefault()
    setError('')
    if (tab === 'signup' && password.length < MIN_PASSWORD) return setError(t('passwordShort'))
    setBusy(true)
    if (tab === 'signin') {
      const { error } = await supabase.auth.signInWithPassword({ email, password, options: captcha })
      setBusy(false); used()
      if (error) setError(error.message)
      return
    }
    const { data, error } = await supabase.auth.signUp({ email, password, options: captcha })
    setBusy(false); used()
    if (error) { closeDialog(); return notice.error(error, { before: t('landingSignUpFailed') }) }
    // Con la confirmación por correo activada, Supabase no abre sesión hasta que se pulsa el enlace
    if (!data.session) {
      setSent(true); setPassword('')
      closeDialog()
      notice.success({ title: t('landingAccountCreated'),
        lines: [t('landingCheckEmail').replace('{e}', email), t('landingCheckEmailHelp')] })
    }
  }

  const long = password.length >= MIN_PASSWORD
  const demoButton = (autoFocus, label = 'viewDemo') => (
    <button type="button" className={fromLink ? 'boton-demo resaltado' : 'boton-demo'} autoFocus={autoFocus && fromLink}
            disabled={busy || waiting} onClick={guest}><Eye {...ICON} /> {t(label)}</button>
  )
  const captchaWidget = (
    <>
      <Turnstile onToken={setToken} resetKey={round} language={language} />
      {waiting && <p className="ayuda captcha-espera" role="status">{t('captchaWaiting')}</p>}
    </>
  )

  const title = t('landingTitle'), accent = t('landingTitleAccent')
  const cut = title.indexOf(accent)

  return (
    <div className="entrada">
      {/* ---------- Primera pantalla: una sola idea, dos botones ---------- */}
      <section className="portada-hero" aria-labelledby="portada-titulo">
        <p className="portada-kicker">{t('landingKicker')}</p>
        <h1 id="portada-titulo">
          {cut < 0 ? title : <>{title.slice(0, cut)}<span className="acento">{accent}</span>{title.slice(cut + accent.length)}</>}
        </h1>
        <p className="entrada-sub">{t('landingSubtitle')}</p>
        <div className="portada-botones">
          {demoButton(true, 'landingExplore')}
          <button type="button" className="secundario boton-acceso" onClick={() => openDialog('signin')}>
            <LogIn {...ICON} /> {t('landingAccessButton')}
          </button>
        </div>
        <p className="ayuda portada-ayuda">
          {t('landingGuestShort')} · <a className="enlace-video" href={YOUTUBE} target="_blank" rel="noopener noreferrer"><CirclePlay {...ICON} /> {t('landingVideo')}</a>
        </p>
        {!open && captchaWidget}
      </section>

      {/* ---------- La app, a todo el ancho, con el asiento encima ---------- */}
      <div className="portada-vista"><ProductPreview /><JournalEntry /></div>

      {/* ---------- Acceso (v0.67.0): cuadro de diálogo nativo; Esc o la X lo cierran ---------- */}
      <dialog ref={dialog} id="acceso" className="entrada-acceso" aria-labelledby="acceso-titulo" onClose={() => { setOpen(false); setToken(null) }}>
        <div className="acceso-cabecera">
          <h2 id="acceso-titulo">{t('landingAccessTitle')}</h2>
          <button type="button" className="acceso-cerrar" aria-label={t('close')} onClick={closeDialog}><X {...ICON} /></button>
        </div>
        <p className="ayuda">{t('landingAccessHelp')}</p>
        <div className="pestanas-acceso" role="tablist" aria-label={t('login')}>
          {['signin', 'signup'].map((k) => (
            <button key={k} type="button" role="tab" id={`tab-${k}`} aria-selected={tab === k} aria-controls="panel-acceso"
                    className={tab === k ? 'activa' : ''} onClick={() => reset(k)}>
              {t(k === 'signin' ? 'landingSignIn' : 'landingSignUp')}
            </button>
          ))}
        </div>

        {sent ? (
          <div id="panel-acceso" role="tabpanel" aria-labelledby="tab-signup" className="enviado">
            <p className="exito"><MailCheck {...ICON} /> {t('landingCheckEmail').replace('{e}', email)}</p>
            <p className="ayuda">{t('landingCheckEmailHelp')}</p>
            <button type="button" className="secundario" onClick={() => reset('signin')}>{t('landingSignIn')}</button>
          </div>
        ) : (
          <form id="panel-acceso" role="tabpanel" aria-labelledby={`tab-${tab}`} onSubmit={submit}>
            <label htmlFor="acceso-email">{t('email')}</label>
            <input id="acceso-email" type="email" autoComplete="email" required value={email}
                   onChange={(e) => setEmail(e.target.value)} />

            <label htmlFor="acceso-password">{t('landingPassword')}</label>
            <div className="campo-password">
              <input id="acceso-password" type={show ? 'text' : 'password'} required value={password}
                     autoComplete={tab === 'signin' ? 'current-password' : 'new-password'}
                     aria-describedby={tab === 'signup' ? 'requisitos-password' : undefined}
                     onChange={(e) => setPassword(e.target.value)} />
              <button type="button" className="secundario" aria-pressed={show} onClick={() => setShow(!show)}>
                {show ? t('landingHide') : t('landingShow')}
              </button>
            </div>
            {tab === 'signup' && (
              <p id="requisitos-password" className={long ? 'requisito ok' : 'requisito'}>
                {long ? '✓' : '○'} {t('landingPasswordRule').replace('{n}', MIN_PASSWORD)}
              </p>
            )}

            <button type="submit" disabled={busy || waiting}>
              {busy ? `${t('loadingData')}…` : t(tab === 'signin' ? 'signIn' : 'landingCreate')}
            </button>
            <ErrorBox error={error} />
          </form>
        )}
        {/* CAPTCHA de Cloudflare: con el diálogo abierto, el widget vive aquí */}
        {open && captchaWidget}
      </dialog>

      {/* ---------- Funciones: el índice ---------- */}
      <section id="funciones" className="portada-seccion" aria-labelledby="funciones-titulo">
        <h2 id="funciones-titulo">{t('landingFeaturesTitle')}</h2>
        <ol className="portada-funciones">
          {FEATURES.map((k, i) => (
            <li key={k}>
              <span className="indice-n" aria-hidden="true">{String(i + 1).padStart(2, '0')}</span>
              <strong>{t(`landingFeature.${k}.title`)}</strong>
              <span>{t(`landingFeature.${k}.text`)}</span>
            </li>
          ))}
        </ol>
      </section>

      {/* ---------- Lo que vas a ver: un gráfico cada vez ---------- */}
      <section id="graficos" className="portada-seccion" aria-labelledby="graficos-titulo">
        <h2 id="graficos-titulo">{t('landingSeeTitle')}</h2>
        <p className="entrada-sub">{t('landingSeeSub')}</p>
        <LandingCharts />
      </section>

      {/* ---------- Cierre: como la línea de sumas del diario, con doble raya ---------- */}
      <section className="portada-cierre" aria-labelledby="banda-titulo">
        <div>
          <h2 id="banda-titulo">{t('landingBandTitle')}</h2>
          <p>{t('landingCloseText')}</p>
        </div>
        {demoButton(false)}
      </section>

      {/* ---------- Pie ---------- */}
      <footer className="entrada-pie">
        <p className="portada-marca">MiniERP <span>{t('landingTagline')}</span></p>
        <p>{t('landingAbout')}</p>
        <nav className="pie-enlaces" aria-label={t('landingLinks')}>
          <a href={REPO} target="_blank" rel="noopener noreferrer"><Code2 {...ICON} /> GitHub</a>
          <a href={LINKEDIN} target="_blank" rel="noopener noreferrer"><BriefcaseBusiness {...ICON} /> LinkedIn</a>
          <a href={YOUTUBE} target="_blank" rel="noopener noreferrer"><CirclePlay {...ICON} /> YouTube</a>
        </nav>
        <p>Diosvely Pérez Arteaga</p>
      </footer>
    </div>
  )
}
