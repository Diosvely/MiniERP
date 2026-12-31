import { useEffect, useRef, useState } from 'react'
import { ArrowRight, ArrowUp, Copy, Square } from 'lucide-react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { useAi } from '../aiContext'
import { ICON } from '../icons'
import { fill } from '../balance3d'
import { addMessage, sendsOnKey, updateMessage } from '../aiPanel'
import { MAX_CONTENT, applyEvent, currentScreen, historyFor, newTurn, readStream, saveModel, savedModel, samplesOf, yearOf } from '../askCompany'
import { MODELS, findModel } from '../../functions/_shared/chatModels.js'
import { blocks, plainText } from '../chatMarkdown'
import { companyPath, useHashRoute } from '../router'
import ErrorBox from './ErrorBox'
import Link from './Link'

// v1.14.0 · PREGÚNTALE A TU EMPRESA (ADR 0126): la IA explica, el ERP calcula, el usuario decide. Las cifras las pide el modelo a
// erp.chat_tool con la sesión de quien pregunta (functions/api/chat.js). Aquí solo se pinta: burbujas, avisos de lo que se consulta, la
// respuesta por trozos, de dónde sale y las preguntas siguientes. La conversación no se guarda: se pierde al cerrar la empresa.
export default function AskCompany({ company, onNavigate }) {
  const { t, language } = useI18n()
  const { topic, about } = useAi()
  const parts = useHashRoute()
  const screen = currentScreen({ parts, topic, about })
  const [text, setText] = useState('')
  const [turns, setTurns] = useState([])
  const [status, setStatus] = useState(null)   // { allowed, used, limit } · limit null = sin límite (el owner)
  const [model, setModel] = useState(() => savedModel())
  const [copied, setCopied] = useState(null)
  const running = useRef(null)
  const end = useRef(null)
  const box = useRef(null)
  const busy = turns.at(-1)?.state === 'busy'

  useEffect(() => { supabase.rpc('ai_status', { p_company: company.id }).then(({ data }) => setStatus(data)) }, [company.id])
  useEffect(() => () => running.current?.abort(), [])   // al cerrar la empresa, se corta
  const growing = turns.at(-1)
  useEffect(() => { if (growing) end.current?.scrollIntoView?.({ block: 'end' }) }, [growing])
  const left = status?.limit == null ? null : Math.max(0, status.limit - status.used)

  async function ask(question) {
    const clean = question.trim()
    if (clean.length < 2 || busy || left === 0) return
    const id = (turns.at(-1)?.id ?? 0) + 1
    const change = (f) => setTurns((all) => updateMessage(all, id, f(all.find((x) => x.id === id))))
    const messages = historyFor(turns, clean)
    setTurns((all) => addMessage(all, newTurn(id, clean, model)))
    setText('')
    const control = new AbortController()
    running.current = control
    let finished = false
    try {
      const { data: { session } } = await supabase.auth.getSession()
      const res = await fetch('/api/chat', {
        method: 'POST', signal: control.signal,
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${session?.access_token ?? ''}` },
        body: JSON.stringify({ company_id: company.id, year: yearOf(screen, company), language, model, messages, ...(screen ? { screen: { route: screen.route, date: screen.date } } : {}) }),
      })
      const type = res.headers.get('content-type') ?? ''
      if (type.includes('json')) {
        const body = await res.json()
        return change((x) => ({ ...x, state: 'error', error: body.error, detail: body.detail }))
      }
      // En «npm run dev» no hay Pages Functions: la ruta no existe
      if (!res.ok || !type.includes('event-stream')) return change((x) => ({ ...x, state: 'error', error: 'local' }))
      await readStream(res.body, (name, data) => {
        change((x) => applyEvent(x, name, data))
        if (name === 'done' || name === 'error') finished = true
        if (name === 'done') setStatus((s) => ({ ...s, used: data.used ?? s?.used, limit: data.limit }))
      })
      if (!finished) change((x) => ({ ...x, state: 'error', error: 'interrupted' }))
    } catch {
      change((x) => (control.signal.aborted ? { ...x, state: 'stopped' } : { ...x, state: 'error', error: 'interrupted' }))
    } finally {
      if (running.current === control) running.current = null
      // si se ha devuelto o se ha parado, el contador lo dice la base
      if (!finished || control.signal.aborted) supabase.rpc('ai_status', { p_company: company.id }).then(({ data }) => { if (data) setStatus(data) })
      box.current?.focus()
    }
  }

  async function copy(turn) {
    try { await navigator.clipboard.writeText(`${plainText(turn.answer)}\n\n${t('ask.fictitious')}`); setCopied(turn.id) } catch { setCopied(null) }
  }

  const message = (turn) => (turn.error === 'local' ? t('aiNotAvailableLocally')
    : turn.error === 'interrupted' ? t('ask.interrupted') : t(`aiError.${turn.error}`) + (turn.detail ? ` (${turn.detail})` : ''))
  const go = { onClick: onNavigate }
  const buttons = (list) => (
    <ul className="chat-preguntas">
      {list.map((q) => <li key={q}><button type="button" className="secundario" disabled={busy || left === 0} onClick={() => ask(q)}>{q}</button></li>)}
    </ul>)

  return (
    <div className="chat-ia">
      <p className="burbuja ia">{t('ask.intro')}</p>
      <ol className="chat-mensajes">
        {turns.map((turn, i) => (
          <li key={turn.id} className="chat-turno">
            <p className="burbuja usuario"><span className="oculto">{t('aiYou')}: </span>{turn.text}</p>
            {turn.tools.length > 0 && <ul className="chat-consultas" aria-label={t('ask.checked')}>{turn.tools.map((x, n) => <li key={n}>{x}</li>)}</ul>}
            {turn.state === 'busy' && !turn.answer && <p className="burbuja ia escribiendo" role="status">{t('ask.thinking')}</p>}
            {turn.answer && (
              <div className="burbuja ia" aria-busy={turn.state === 'busy'}>
                <span className="insignia">{t('ask.fictitious')}</span>
                <Answer source={turn.answer} company={company} link={go} label={t('ask.table')} />
                {turn.state === 'stopped' && <p className="ayuda">{t('ask.stopped')}</p>}
                {turn.sources.length > 0 && <Sources turn={turn} company={company} t={t} link={go} />}
                {turn.state === 'done' && <p className="chat-contesta">{fill(t('ask.answeredBy'), { m: findModel(turn.model)?.name })}</p>}
                {turn.state !== 'busy' && (
                  <button type="button" className="secundario chat-copiar" onClick={() => copy(turn)}><Copy {...ICON} size={14} /> <span aria-live="polite">{t(copied === turn.id ? 'ask.copied' : 'ask.copy')}</span></button>
                )}
              </div>
            )}
            {turn.state === 'stopped' && !turn.answer && <p className="ayuda">{t('ask.stopped')}</p>}
            {turn.state === 'error' && <div className="burbuja ia"><ErrorBox error={message(turn)} company={company} /></div>}
            {turn.suggestions.length > 0 && i === turns.length - 1 && buttons(turn.suggestions)}
          </li>
        ))}
        <li ref={end} aria-hidden="true" className="chat-fin" />
      </ol>
      {/* quien usa lector de pantalla oye la respuesta entera al terminar, no letra a letra */}
      <p className="oculto" role="status">{growing?.state === 'done' ? plainText(growing.answer) : ''}</p>
      {turns.length === 0 && <><p className="ayuda chat-vacio">{t('ask.try')}</p>{buttons(samplesOf(screen, t('ask.samples')))}</>}
      <form className="chat-entrada" onSubmit={(e) => { e.preventDefault(); ask(text) }}>
        <label className="chat-modelo">{t('ask.model')}
          <select value={model} disabled={busy} onChange={(e) => { setModel(e.target.value); saveModel(e.target.value) }}>
            {MODELS.map((m) => <option key={m.key} value={m.key}>{m.name} · {t('ask.models')[m.key]}</option>)}
          </select>
        </label>
        <div className="chat-caja">
          <textarea ref={box} id="pregunta-empresa" rows={1} maxLength={MAX_CONTENT} value={text} placeholder={t('ask.placeholder')} title={t('ask.keys')} aria-label={t('ask.placeholder')} aria-describedby="pregunta-aviso"
                    onChange={(e) => setText(e.target.value)} onKeyDown={(e) => { if (sendsOnKey(e)) { e.preventDefault(); ask(text) } }} />
          {busy
            ? <button key="parar" type="button" aria-label={t('ask.stop')} title={t('ask.stop')} onClick={() => running.current?.abort()}><Square {...ICON} size={16} fill="currentColor" /></button>
            : <button key="enviar" type="submit" aria-label={t('ask.send')} title={t('ask.send')} disabled={text.trim().length < 2 || left === 0}><ArrowUp {...ICON} size={20} /></button>}
        </div>
        <p id="pregunta-aviso" className="chat-aviso">{left !== null && <strong>{fill(t(left === 1 ? 'ask.leftOne' : 'ask.left'), { n: left })} </strong>}{t('ask.noRealData')} {t('ask.notice')}</p>
      </form>
    </div>
  )
}

// Un enlace a una pantalla de la app. El plan contable está fuera de la empresa: se abre en otra pestaña para no perder la conversación
function Screen({ company, to, link, children, ...rest }) {
  return to.startsWith('pgc/')
    ? <Link to={`/${to}`} target="_blank" rel="noopener" {...rest}>{children}</Link>
    : <Link to={companyPath(company.id, to)} {...link} {...rest}>{children}</Link>
}

function Sources({ turn, company, t, link }) {
  const open = turn.sources.filter((s) => s.tool === 'abrir_pantalla')
  const from = turn.sources.filter((s) => s.tool !== 'abrir_pantalla')
  return (
    <footer className="chat-fuentes">
      {open.map((s) => <Screen key={s.screen} company={company} to={s.screen} link={link} className="chat-abrir">{fill(t('ask.open'), { s: s.label })} <ArrowRight {...ICON} size={14} /></Screen>)}
      {from.length > 0 && <p><strong>{t('ask.sources')}</strong> {from.map((s, i) => <span key={`${s.screen}${s.label}`}>{i > 0 && ' · '}<Screen company={company} to={s.screen} link={link} className="enlace">{s.label}</Screen></span>)}</p>}
    </footer>
  )
}

function Answer({ source, company, link, label }) {
  const words = (list) => list.map((x, i) => (
    x.type === 'bold' ? <strong key={i}>{words(x.children)}</strong>
      : x.type === 'italic' ? <em key={i}>{words(x.children)}</em>
        : x.type === 'link' ? <Screen key={i} company={company} to={x.to} link={link} className="enlace">{x.text}</Screen> : x.text))
  return (
    <div className="chat-respuesta">
      {blocks(source).map((b, i) => {
        if (b.type === 'p') return <p key={i}>{words(b.children)}</p>
        if (b.type === 'table') {
          return (
            <div key={i} className="tabla-ancha" tabIndex={0} role="region" aria-label={label}>
              <table><thead><tr>{b.head.map((c, n) => <th key={n}>{words(c)}</th>)}</tr></thead>
                <tbody>{b.rows.map((r, k) => <tr key={k}>{r.map((c, n) => <td key={n}>{words(c)}</td>)}</tr>)}</tbody></table>
            </div>)
        }
        const items = b.items.map((x, n) => <li key={n}>{words(x)}</li>)
        return b.type === 'ol' ? <ol key={i}>{items}</ol> : <ul key={i}>{items}</ul>
      })}
    </div>
  )
}
