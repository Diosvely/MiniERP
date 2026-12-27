// Lo común de las Pages Functions (v1.12.0): /api/ai, /api/tutor y /api/export/v1. No es una ruta: no exporta onRequest.

// v0.60.5 (SEG-20) · Cloudflare no aplica public/_headers a lo que responden las Pages Functions: las cabeceras de
// seguridad van aquí. La respuesta lleva cifras de la empresa o el texto del usuario: que no se guarde en ninguna caché.
export const API_HEADERS = {
  'Content-Type': 'application/json; charset=utf-8',
  'Cache-Control': 'no-store',
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
  'Content-Security-Policy': "default-src 'none'; frame-ancestors 'none'",
}
export const json = (body, status = 200, extra = {}) =>
  new Response(JSON.stringify(body), { status, headers: { ...API_HEADERS, ...extra } })

// ---- Defensa de la entrada (v0.28.0) ----
// · Cuerpo de la petición pequeño: aquí solo llegan { company_id, year | text, language }. Lo demás se rechaza (413).
// · company_id con formato UUID antes de llamar a Supabase (400): no se gasta ni una consulta con basura.
// · Los errores internos (PostgreSQL, modelo) se escriben en el registro de Cloudflare (console.error),
//   NUNCA en la respuesta: el navegador solo recibe un código (context_denied, ai_failed…).
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
export const isUuid = (v) => typeof v === 'string' && UUID.test(v)

export async function readBody(request, max) {
  if (Number(request.headers.get('Content-Length') ?? 0) > max) return { error: 'too_large' }
  const text = await request.text()
  if (text.length > max) return { error: 'too_large' }
  try { return { body: JSON.parse(text) } } catch { return { error: 'bad_request' } }
}
export const logError = (where, detail) => console.error(`[api] ${where}:`, String(detail ?? '').slice(0, 500))
