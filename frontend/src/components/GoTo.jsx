import { useEffect, useMemo, useRef, useState } from 'react'
import { Search } from 'lucide-react'
import { useI18n } from '../i18n'
import { ICON } from '../icons'
import { filterEntries } from '../areas'

// v0.70.0 · «Ir a una pantalla…» (ADR 0081): un cuadro de diálogo con todas las pantallas que se pueden abrir. Se abre
// con Ctrl K (⌘ K en Mac) o con el botón de la barra lateral; se escribe, ↑ ↓ para elegir e Intro para ir.
export default function GoTo({ open, entries, name, where, onPick, onClose }) {
  const { t } = useI18n()
  const box = useRef(null)
  const input = useRef(null)
  const [q, setQ] = useState('')
  const [i, setI] = useState(0)
  const list = useMemo(() => filterEntries(entries, q, (e) => `${name(e)} ${where(e)}`), [entries, q, name, where])

  useEffect(() => {
    const d = box.current
    if (!d) return
    if (open && !d.open) { setQ(''); setI(0); d.showModal?.(); input.current?.focus() }
    if (!open && d.open) d.close?.()
  }, [open])

  function keys(e) {
    if (e.key === 'ArrowDown') { e.preventDefault(); setI((n) => Math.min(n + 1, list.length - 1)) }
    if (e.key === 'ArrowUp') { e.preventDefault(); setI((n) => Math.max(n - 1, 0)) }
    if (e.key === 'Enter' && list[i]) { e.preventDefault(); onPick(list[i]) }
  }
  return (
    <dialog ref={box} className="ir-a" aria-label={t('side.search')} onClose={onClose}
            onClick={(e) => { if (e.target === box.current) onClose() }}>
      <div className="ir-a-caja">
        <label className="ir-a-campo">
          <Search {...ICON} />
          <input ref={input} value={q} placeholder={t('side.searchPlaceholder')} aria-controls="ir-a-lista"
                 aria-activedescendant={list[i] ? `ir-a-${i}` : undefined}
                 onChange={(e) => { setQ(e.target.value); setI(0) }} onKeyDown={keys} />
          <kbd>Esc</kbd>
        </label>
        <ul id="ir-a-lista" role="listbox" className="ir-a-lista">
          {list.length === 0 && <li className="ayuda">{t('side.searchNone')}</li>}
          {list.map((e, n) => (
            <li key={`${e.area}-${typeof e.item === 'string' ? e.item : e.item.key}`} id={`ir-a-${n}`} role="option" aria-selected={n === i}>
              <button type="button" tabIndex={-1} className={n === i ? 'activa' : ''} onMouseEnter={() => setI(n)} onClick={() => onPick(e)}>
                <span>{name(e)}</span><small>{where(e)}</small>
              </button>
            </li>
          ))}
        </ul>
      </div>
    </dialog>
  )
}
