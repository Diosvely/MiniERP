// =====================================================================
// EL FRENO DE LOS IMPUESTOS (v1.20.0, ADR 0130)
// ---------------------------------------------------------------------
// Un importe de impuestos solo se enseña si lo ha dado el ERP en esta pregunta (o lo ha escrito el usuario). Lo comprueba el servidor, no
// el modelo. Mira de dónde sale cada cifra, no si está bien explicada: una cifra del ERP puesta en el sitio que no es, no la ve.
// =====================================================================

const TAX = /hacienda|impuest|fiscal|tribut|retenci[oó]n|\b(igic|iva|irpf|vat|tax(es)?|withholdings?)\b|\bmodelo (111|115|200|303|390|420|425)\b|\b47[0-5]\d*\b/i
export const isTax = (text) => TAX.test(text)

// Las cifras que son dinero o porcentaje: con €, con %, con dos decimales o con puntos en los miles. Los años, las cuentas y los modelos, no
const SPACE = ' \u00a0\u2009\u202f'
const NUMBER = new RegExp(`(€[${SPACE}]?)?(?<![\\w.,])(\\d{1,3}(?:([.,'’${SPACE}])\\d{3}(?!\\d))(?:\\3\\d{3}(?!\\d))*|\\d+)(?:[.,](\\d{1,2})(?!\\d))?(?![\\d])(?:[*_${SPACE}]*(€|%|euros?\\b|eur\\b|por ciento|mil(?:lones|lón)?\\b|millions?\\b|k\\b))?`, 'gi')
export function figures(text) {
  const out = []
  for (const [all, before, whole, group, decimals, unit] of String(text).matchAll(NUMBER)) {
    if (!before && !unit && decimals?.length !== 2 && !(group && !SPACE.includes(group))) continue
    const scale = /^mill/i.test(unit ?? '') ? 1e6 : /^(mil|k)$/i.test(unit ?? '') ? 1e3 : 1
    const value = Number(`${whole.replace(/\D/g, '')}.${decimals ?? 0}`) * scale
    // «unos 130.613 €» es la misma cifra que 130.613,10: vale si es el redondeo de una que ha dado el ERP
    out.push({ text: all.trim(), value, margin: decimals?.length === 2 ? 0.0051 : (scale * 10 ** -(decimals?.length ?? 0)) / 2 + 1e-6 })
  }
  return out
}

// Todas las cifras de lo que devuelve una consulta: los números y las que van dentro de un texto
export function numbersIn(value) {
  if (typeof value === 'number') return [Math.abs(value)]
  if (typeof value === 'string') return figures(value).map((f) => f.value)
  return value && typeof value === 'object' ? Object.values(value).flatMap(numbersIn) : []
}

export const unknownFigures = (text, known) => figures(text).filter((f) => !known.some((k) => Math.abs(k - f.value) <= f.margin)).map((f) => f.text)

// En una pregunta que no es de impuestos, la respuesta se ve según llega, menos el trozo de línea que va detrás de una cifra o de una
// palabra de impuestos: ese espera al final de la línea. Si la línea habla de impuestos con un importe que no es del ERP, no sale.
export function lineBrake({ known, emit, onBlock }) {
  let line = ''
  let shown = 0
  const close = (end) => {
    const bad = isTax(line) && unknownFigures(line, known).length > 0
    if (bad) onBlock(shown > 0); else emit(line.slice(shown) + end)
    line = ''; shown = 0
  }
  return {
    push(text) {
      const parts = text.split('\n')
      parts.forEach((part, i) => {
        line += part
        if (i < parts.length - 1) return close('\n')
        const at = line.search(/[\d€]/)
        const safe = at >= 0 || isTax(line) ? shown : line.length
        if (safe > shown) { emit(line.slice(shown, safe)); shown = safe }
      })
    },
    end() { if (line) close('') },
  }
}
