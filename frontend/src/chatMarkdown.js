// EL FORMATO DE LAS RESPUESTAS DEL CHAT (v1.14.0, ADR 0126, D9): negrita, cursiva, listas, tablas pequeñas y enlaces a pantallas de
// la app. Devuelve una lista de bloques, no HTML: lo que escriba el modelo entre «<» y «>» se ve como texto y no se ejecuta nunca. Un
// enlace que no sea a una pantalla de la lista se queda en su texto.
import { isScreen } from '../functions/_shared/chatScreens.js'

const INLINE = /\*\*(.+?)\*\*|(?<![\p{L}\d*])\*([^*\s](?:[^*]*[^*\s])?)\*(?![\p{L}\d*])|\[([^\]]+)\]\(([^)\s]*)\)|`([^`]+)`/u

export function inline(text) {
  const out = []
  let rest = text
  for (let m = INLINE.exec(rest); m; m = INLINE.exec(rest)) {
    if (m.index) out.push({ type: 'text', text: rest.slice(0, m.index) })
    if (m[1]) out.push({ type: 'bold', children: inline(m[1]) })
    else if (m[2]) out.push({ type: 'italic', children: inline(m[2]) })
    else if (m[3]) {
      const to = m[4].replace(/^#?\/?/, '')
      out.push(isScreen(to) ? { type: 'link', to, text: m[3] } : { type: 'text', text: m[3] })
    } else out.push({ type: 'text', text: m[5] })
    rest = rest.slice(m.index + m[0].length)
  }
  if (rest) out.push({ type: 'text', text: rest })
  return out
}

const cells = (line) => line.trim().replace(/^\||\|$/g, '').split('|').map((c) => inline(c.trim()))
const isRow = (line) => /^\s*\|.*\|\s*$/.test(line)
const isRule = (line) => /^\s*\|[\s:|-]+\|\s*$/.test(line) && line.includes('-')
const BULLET = /^\s*[-*•]\s+(.*)$/
const NUMBER = /^\s*\d+[.)]\s+(.*)$/

// Algún modelo escribe las comillas como «&#34;». Se cambian por su signo; lo que salga se pinta como texto, nunca como HTML (v1.19.1)
const SIGNS = { '#34': '"', quot: '"', '#39': "'", apos: "'", lt: '<', gt: '>', amp: '&' }
const readable = (text) => text.replace(/&(#34|quot|#39|apos|lt|gt|amp);/g, (_, x) => SIGNS[x])

export function blocks(raw) {
  const source = readable(raw)
  const out = []
  // mientras se escribe, una negrita a medias no enseña sus asteriscos
  const text = (source.match(/\*\*/g) ?? []).length % 2 ? `${source.replace(/\*\*$/, '')}${/\*\*$/.test(source) ? '' : '**'}` : source
  let paragraph = []
  const close = () => { if (paragraph.length) out.push({ type: 'p', children: inline(paragraph.join(' ')) }); paragraph = [] }
  const item = (type, value) => {
    close()
    const last = out.at(-1)
    if (last?.type === type && last.open) last.items.push(inline(value))
    else out.push({ type, items: [inline(value)], open: true })
  }
  for (const line of text.split(/\r?\n/)) {
    const bullet = BULLET.exec(line)
    const number = NUMBER.exec(line)
    if (isRow(line)) {
      close()
      const last = out.at(-1)
      if (last?.type === 'table' && last.open) { if (!isRule(line)) last.rows.push(cells(line)) } else if (!isRule(line)) out.push({ type: 'table', head: cells(line), rows: [], open: true })
      continue
    }
    if (bullet) { item('ul', bullet[1]); continue }
    if (number) { item('ol', number[1]); continue }
    if (!line.trim()) { close(); if (out.at(-1)?.type === 'table') out.at(-1).open = false; continue }
    if (/^\s*([-*_])\1{2,}\s*$/.test(line)) { close(); continue }
    const title = /^\s*#{1,6}\s+(.*)$/.exec(line)
    if (title) { close(); out.push({ type: 'p', children: [{ type: 'bold', children: inline(title[1].replace(/\*\*/g, '')) }] }); continue }
    if (out.at(-1)?.open) out.at(-1).open = false
    paragraph.push(line.trim())
  }
  close()
  return out.map((b) => (b.type === 'table' ? { type: b.type, head: b.head, rows: b.rows } : b.items ? { type: b.type, items: b.items } : b))
}

// El texto sin formato, para «Copiar»
const words = (list) => list.map((x) => x.text ?? words(x.children)).join('')
export const plainText = (source) => blocks(source).map((b) => {
  if (b.type === 'p') return words(b.children)
  if (b.type === 'table') return [b.head, ...b.rows].map((r) => r.map(words).join('\t')).join('\n')
  return b.items.map((x, i) => `${b.type === 'ol' ? `${i + 1}.` : '-'} ${words(x)}`).join('\n')
}).join('\n\n')
