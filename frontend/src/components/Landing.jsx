import { useEffect, useRef, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { useNotice } from '../notice'
import ErrorBox from './ErrorBox'
import Turnstile, { CAPTCHA_KEY } from './Turnstile'
import { ArrowRight, BriefcaseBusiness, Calculator, ChartColumnIncreasing, CircleCheck, CirclePlay, Code2, Eye, FileText, Globe,
  LayoutGrid, ListChecks, MailCheck, Percent, Play, Rocket, ShieldCheck, Trophy, X, Zap } from 'lucide-react'
import { ICON } from '../icons'
import { ACCESS_EVENT, LINKEDIN, REPO, YOUTUBE } from '../landing'
import BocetoDashboard from './BocetoDashboard'
import BocetoCharts from './BocetoCharts'

const MIN_PASSWORD = 8   // el mismo mínimo que "Cambiar contraseña"
const STRIP_ICONS = [Calculator, FileText, Percent, ChartColumnIncreasing, ShieldCheck, Globe]
const WHY_ICONS = [Zap, ChartColumnIncreasing, LayoutGrid, ListChecks]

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
  const captchaWidget = (
    <>
      <Turnstile onToken={setToken} resetKey={round} language={language} />
      {waiting && <p className="ayuda captcha-espera" role="status">{t('captchaWaiting')}</p>}
    </>
  )

  const B = (k) => t(`landingB.${k}`)
  const list = (k) => (Array.isArray(B(k)) ? B(k) : [])
  // Textos provisionales: sustituyen frases del boceto que R-08 o el ADR 0010 no permiten (se ven con borde de puntos)
  const prov = (text) => <span className="provisional" title={t('landingB.provisional')}>{text}</span>

  return (
    <div className="entrada boceto">
      {/* ---------- Hero del boceto: texto a la izquierda y el panel inclinado a la derecha ---------- */}
      <section className="bo-hero" aria-labelledby="portada-titulo">
        <div className="bo-texto">
          <h1 id="portada-titulo">{B('titleTop')} <span className="bo-degradado">{B('titleAccent')}</span></h1>
          <p className="bo-sub">{prov(B('subtitle'))}</p>
          <ul className="bo-checks">{list('checks').map((x) => <li key={x}><CircleCheck size={18} /> {x}</li>)}</ul>
          <div className="bo-botones">
            <button type="button" className="bo-principal" onClick={() => openDialog('signup')}><Rocket {...ICON} /> {B('start')} <ArrowRight size={16} /></button>
            <button type="button" className={fromLink ? 'bo-secundario resaltado' : 'bo-secundario'} autoFocus={fromLink}
                    disabled={busy || waiting} onClick={guest}><Play size={16} fill="currentColor" /> {B('demo')}</button>
          </div>
          {/* el hueco de la prueba social del boceto se rellena con lo que ya existe: el aviso de la demo y el vídeo */}
          <p className="bo-nota">
            <span><Eye size={16} /> {t('landingGuestShort')}</span>
            <a href={YOUTUBE} target="_blank" rel="noopener noreferrer"><CirclePlay size={16} /> {t('landingVideo')}</a>
          </p>
          {!open && captchaWidget}
        </div>
        <div className="bo-vista"><BocetoDashboard /></div>
      </section>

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

      {/* ---------- Franja de las 6 funciones ---------- */}
      <ul id="funciones" className="bo-franja">
        {list('strip').map(([title, text], i) => {
          const Icon = STRIP_ICONS[i]
          return (
            <li key={title}><Icon size={30} strokeWidth={1.6} className={`bo-ico c${i}`} aria-hidden="true" />
              <strong>{i === 5 ? prov(title) : title}</strong><span>{i === 1 ? prov(text) : text}</span></li>
          )
        })}
      </ul>

      {/* ---------- Solución integral y los 4 gráficos ---------- */}
      <section id="graficos" className="bo-integral" aria-labelledby="integral-titulo">
        <div className="bo-integral-texto">
          <p className="bo-insignia">{B('badge')}</p>
          <h2 id="integral-titulo">{B('integralTitle')}</h2>
          <p>{B('integralText')}</p>
          <ul className="bo-lista">{list('integralList').map((x, i) => <li key={x}><CircleCheck size={17} /> {i === 1 ? prov(x) : x}</li>)}</ul>
          <a className="bo-contorno" href={REPO} target="_blank" rel="noopener noreferrer">{B('discover')} <ArrowRight size={16} /></a>
        </div>
        <BocetoCharts />
      </section>

      {/* ---------- ¿Por qué elegir MiniERP? ---------- */}
      <section id="por-que" className="bo-porque" aria-labelledby="porque-titulo">
        <div><h2 id="porque-titulo">{B('whyTitle')}</h2><p>{B('whySub')}</p></div>
        <ul>
          {list('why').map(([title, text], i) => {
            const Icon = WHY_ICONS[i]
            return <li key={title}><Icon size={26} strokeWidth={1.7} className={`bo-ico w${i}`} aria-hidden="true" /><strong>{i === 3 ? prov(title) : title}</strong><span>{i === 3 ? prov(text) : text}</span></li>
          })}
        </ul>
        <div className="bo-trofeo"><Trophy size={40} strokeWidth={1.5} aria-hidden="true" /><div><strong>{prov(B('trophyTitle'))}</strong><span>{prov(B('trophyText'))}</span></div></div>
      </section>

      {/* ---------- Banda final azul con el portátil ---------- */}
      <section className="bo-banda" aria-labelledby="banda-titulo">
        <div className="bo-portatil" aria-hidden="true"><div className="bo-pantalla"><BocetoDashboard compact /></div><div className="bo-teclado" /></div>
        <div className="bo-banda-texto">
          <h2 id="banda-titulo">{B('bandTitle')}</h2>
          <p>{prov(B('bandText'))}</p>
          <div className="bo-banda-botones">
            <button type="button" className="bo-verde" disabled={busy || waiting} onClick={guest}><Rocket {...ICON} /> {prov(B('bandButton'))} <ArrowRight size={16} /></button>
            <a href={REPO} target="_blank" rel="noopener noreferrer">{B('bandMore')} <ArrowRight size={14} /></a>
          </div>
        </div>
        <ul className="bo-banda-checks">{list('bandChecks').map((x, i) => <li key={x}><CircleCheck size={18} /> {i === 2 ? prov(x) : x}</li>)}</ul>
        <svg className="bo-subida" viewBox="0 0 220 150" aria-hidden="true">
          {[30, 48, 66, 88, 112, 138].map((h, i) => <rect key={i} x={20 + i * 32} y={150 - h} width="22" height={h} rx="2" />)}
          <path d="M10 120 C70 110 110 80 150 50 S200 18 214 8" /><path d="M200 6 L216 6 L212 22" />
        </svg>
      </section>

      {/* ---------- Pie ---------- */}
      <footer className="bo-pie">
        <img src="/logo-claro.svg" width="1091" height="300" alt={`${t('appTitle')} · ${t('landingTagline')}`} className="bo-pie-logo" />
        <nav aria-label={t('landingLinks')}>
          <a href="#/">{B('nav.home')}</a><span aria-hidden="true">|</span>
          <a href={REPO} target="_blank" rel="noopener noreferrer">{B('nav.docs')}</a><span aria-hidden="true">|</span>
          <a href={YOUTUBE} target="_blank" rel="noopener noreferrer">{B('nav.videos')}</a>
        </nav>
        <p className="bo-redes">
          <a href={YOUTUBE} target="_blank" rel="noopener noreferrer" aria-label="YouTube"><CirclePlay {...ICON} /></a>
          <a href={LINKEDIN} target="_blank" rel="noopener noreferrer" aria-label="LinkedIn"><BriefcaseBusiness {...ICON} /></a>
          <a href={REPO} target="_blank" rel="noopener noreferrer" aria-label="GitHub"><Code2 {...ICON} /></a>
        </p>
        <p className="bo-copy">{B('copyright')}</p>
      </footer>
    </div>
  )
}
