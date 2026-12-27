// =====================================================================
// API DE EXPORTACIÓN v1 · Cloudflare Pages Function  →  GET /api/export/v1/…   (v1.12.0, ADR 0123)
// ---------------------------------------------------------------------
//   /api/export/v1/              qué puede leer esta clave            → erp.export_catalog
//   /api/export/v1/{entidad}     las filas, por páginas               → erp.export_page
//   /api/export/v1/tombstones    lo que ya no existe                  → erp.export_tombstones_page
//   /api/export/v1/control       los totales para comprobar           → erp.export_control
// Solo lectura y solo GET. Doble llave: la sesión de la pasarela (_shared/gateway.js) y la clave de exportación de quien pregunta,
// siempre en la cabecera Authorization y nunca en la dirección. Los permisos los decide la base de datos (0148).
// Sin CORS: la usan servidores, no páginas de otros dominios. Contrato: docs/api/openapi-v1.yaml
// =====================================================================

import { API_HEADERS, isUuid, json, logError } from '../../../_shared/http.js'
import { gatewayToken } from '../../../_shared/gateway.js'

export const STATUS = {
  missing_key: 401, invalid_key: 401, entity_denied: 403, company_denied: 403, not_gateway: 403, unknown_entity: 404,
  bad_params: 400, bad_limit: 400, bad_cursor: 400, method_not_allowed: 405, rate_limited: 429, timeout: 504,
  gateway_unavailable: 503, export_failed: 500,
}
const EXTRA = { 401: { 'WWW-Authenticate': 'Bearer' }, 405: { Allow: 'GET' }, 429: { 'Retry-After': '60' } }
const fail = (code) => json({ error: code }, STATUS[code], EXTRA[STATUS[code]])

const KEY = /^Bearer (merp_[0-9a-f]{8}_[A-Za-z0-9_-]{32})$/
const ENTITY = /^[a-z_]{3,40}$/
const CURSOR = /^[A-Za-z0-9_-]{1,2000}$/
const ISO = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d{1,6})?)?(Z|[+-]\d{2}:\d{2})$/
const isTime = (v) => ISO.test(v) && !Number.isNaN(Date.parse(v))

// Cada parámetro de la dirección: cómo se llama en la base de datos, cuándo vale y qué error da si no
const PARAMS = {
  company_id: { arg: 'p_company', ok: isUuid },
  year: { arg: 'p_year', ok: (v) => /^\d{4}$/.test(v), to: Number },
  limit: { arg: 'p_limit', ok: (v) => /^\d{1,4}$/.test(v) && Number(v) >= 1 && Number(v) <= 5000, to: Number, error: 'bad_limit' },
  cursor: { arg: 'p_cursor', ok: (v) => CURSOR.test(v), error: 'bad_cursor' },
  modified_since: { arg: 'p_modified_since', ok: isTime },
  since: { arg: 'p_since', ok: isTime },
}

// De la dirección a la función de la base de datos: { fn, args } o { error }. No gasta ninguna consulta
export function route(path, query) {
  if (path.length > 1) return { error: 'unknown_entity' }
  const name = path[0] ?? ''
  const [fn, allowed, required, fixed] = name === '' ? ['export_catalog', [], [], {}]
    : name === 'tombstones' ? ['export_tombstones_page', ['since', 'cursor', 'limit'], ['since'], {}]
    : name === 'control' ? ['export_control', ['company_id', 'year'], ['company_id', 'year'], {}]
    : ['export_page', ['company_id', 'year', 'limit', 'cursor', 'modified_since'], [], { p_entity: name }]
  if (name !== '' && !ENTITY.test(name)) return { error: 'unknown_entity' }
  const args = { ...fixed }
  for (const [key, value] of query) {
    const p = PARAMS[key]
    // un parámetro mal escrito o repetido no se ignora: quien pide «modifed_since» recibiría todo sin saberlo
    if (!allowed.includes(key) || p.arg in args) return { error: 'bad_params' }
    if (!p.ok(value)) return { error: p.error ?? 'bad_params' }
    args[p.arg] = p.to ? p.to(value) : value
  }
  if (required.some((k) => !(PARAMS[k].arg in args))) return { error: 'bad_params' }
  return { fn, args }
}

const call = (env, token, fn, args) => fetch(`${env.VITE_SUPABASE_URL}/rest/v1/rpc/${fn}`, {
  method: 'POST',
  headers: { apikey: env.VITE_SUPABASE_KEY, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json', 'Content-Profile': 'erp', 'Accept-Profile': 'erp' },
  body: JSON.stringify(args),
})

const ENVELOPE = '{"api":"mini-erp-export","version":"1","datos_ficticios":true,'

export async function onRequest({ request, env, params }) {
  if (request.method !== 'GET') return fail('method_not_allowed')
  const auth = request.headers.get('Authorization')
  if (!auth) return fail('missing_key')
  const key = KEY.exec(auth)?.[1]
  if (!key) return fail('invalid_key')
  const { fn, args, error } = route([params?.path ?? []].flat().filter(Boolean), new URL(request.url).searchParams)
  if (error) return fail(error)
  if (!env.VITE_SUPABASE_URL || !env.VITE_SUPABASE_KEY || !env.EXPORT_SESSION) {
    logError('export', 'faltan VITE_SUPABASE_URL, VITE_SUPABASE_KEY o el KV EXPORT_SESSION')
    return fail('gateway_unavailable')
  }

  try {
    let token
    try { token = await gatewayToken(env) } catch (e) { logError('export · pasarela', e?.message ?? e); return fail('gateway_unavailable') }
    let r = await call(env, token, fn, { p_key: key, ...args })
    if (r.status === 401) {   // la sesión ya no vale: se renueva una vez
      try { token = await gatewayToken(env, token) } catch (e) { logError('export · pasarela', e?.message ?? e); return fail('gateway_unavailable') }
      r = await call(env, token, fn, { p_key: key, ...args })
    }
    const text = (await r.text()).trim()
    if (!r.ok) {
      logError(fn, `${r.status} ${text}`)
      return fail(/"code"\s*:\s*"57014"/.test(text) ? 'timeout' : 'export_failed')   // 57014: Supabase cortó a los 8 s
    }
    // La base de datos devuelve los errores previstos como {"error": "código"}
    const code = /^\{\s*"error"\s*:\s*"([a-z_]+)"\s*\}$/.exec(text)?.[1]
    if (code) return fail(code in STATUS ? code : 'export_failed')
    if (!text.startsWith('{')) { logError(fn, `respuesta inesperada: ${text}`); return fail('export_failed') }
    // El texto pasa tal cual, sin leerlo ni volver a escribirlo: los importes llegan con sus decimales exactos
    return new Response(ENVELOPE + text.slice(1).trimStart(), { status: 200, headers: API_HEADERS })
  } catch (e) {
    logError(fn, e?.message ?? e)
    return fail('export_failed')
  }
}
