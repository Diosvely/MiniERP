import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { STATUS, onRequest, route } from '../functions/api/export/v1/[[path]].js'
import { forgetSession } from '../functions/_shared/gateway.js'
import { API_HEADERS as ai } from '../functions/api/ai.js'
import { API_HEADERS as tutor } from '../functions/api/tutor.js'
import { API_HEADERS as common } from '../functions/_shared/http.js'

// v1.12.0 · la función de Cloudflare de la API de exportación (ADR 0123)
const KEY = `merp_0a1b2c3d_${'x'.repeat(32)}`
const UUID = '11111111-2222-4333-8444-555555555555'
const HOUR = 3_600_000

let kv, env, calls
const store = (data) => ({ data, get: vi.fn(async (k) => data[k] ?? null), put: vi.fn(async (k, v) => { data[k] = v }) })
const reply = (body, status = 200) => new Response(typeof body === 'string' ? body : JSON.stringify(body), { status })
const PAGE = '{"entity" : "fact_apuntes", "count" : 1, "next_cursor" : null, "rows" : [{"debe":40000.00}]}'
// Supabase de mentira: `rpc` contesta a las llamadas y `auth` a las renovaciones de la sesión
function supabase({ rpc = () => reply(PAGE), auth = (n) => reply({ access_token: `t${n}`, refresh_token: `r${n}`, expires_in: 3600 }) } = {}) {
  let renewals = 0
  vi.spyOn(globalThis, 'fetch').mockImplementation(async (url, init) => {
    const u = String(url), isAuth = u.includes('/auth/v1/')
    calls.push({ url: u, auth: isAuth, headers: init.headers, body: JSON.parse(init.body) })
    return isAuth ? auth(++renewals) : rpc(calls.filter((c) => !c.auth).length)
  })
}
const ask = (path = '', { method = 'GET', key = KEY, headers } = {}) => {
  const [p] = path.split('?')
  return onRequest({ request: new Request(`https://x/api/export/v1/${path}`, { method, headers: headers ?? (key ? { Authorization: `Bearer ${key}` } : {}) }), env, params: { path: p ? p.split('/') : undefined } })
}
const errorOf = async (r) => [r.status, await r.json()]

beforeEach(() => {
  forgetSession()
  calls = []
  kv = store({ refresh_token: 'r0' })
  env = { VITE_SUPABASE_URL: 'https://x.supabase.co', VITE_SUPABASE_KEY: 'pub', EXPORT_SESSION: kv }
  vi.spyOn(console, 'error').mockImplementation(() => {})
})
afterEach(() => vi.restoreAllMocks())

describe('antes de llamar a Supabase', () => {
  beforeEach(() => supabase())
  afterEach(() => expect(calls).toHaveLength(0))

  it('solo GET', async () => {
    for (const method of ['POST', 'PUT', 'DELETE', 'PATCH', 'OPTIONS', 'HEAD']) expect((await ask('dim_empresa', { method })).status).toBe(405)
    const r = await ask('', { method: 'POST' })
    expect(r.headers.get('Allow')).toBe('GET')
    expect(await r.json()).toEqual({ error: 'method_not_allowed' })
  })
  it('sin clave, o con una que no tiene la forma', async () => {
    expect(await errorOf(await ask('', { key: null }))).toEqual([401, { error: 'missing_key' }])
    for (const key of ['x', 'merp_x', `${KEY}x`, KEY.toUpperCase()]) expect(await errorOf(await ask('', { key }))).toEqual([401, { error: 'invalid_key' }])
    expect((await ask('', { headers: { Authorization: `Basic ${KEY}` } })).status).toBe(401)
    expect(await errorOf(await ask(`dim_empresa?key=${KEY}`, { key: null }))).toEqual([401, { error: 'missing_key' }])   // en la dirección, nunca
  })
  it('parámetros malos', async () => {
    const bad = {
      'dim_cuenta?company_id=c1': 'bad_params', 'fact_saldos_mes?year=26': 'bad_params', 'fact_saldos_mes?year=dos': 'bad_params',
      'dim_empresa?limit=0': 'bad_limit', 'dim_empresa?limit=5001': 'bad_limit', 'dim_empresa?limit=1.5': 'bad_limit', 'dim_empresa?limit=-1': 'bad_limit',
      'fact_apuntes?modified_since=ayer': 'bad_params', 'fact_apuntes?modified_since=2026-12-27': 'bad_params', 'fact_apuntes?modified_since=2026-13-45T00:00:00Z': 'bad_params',
      'fact_apuntes?cursor=a%20b': 'bad_cursor', tombstones: 'bad_params', 'tombstones?since=x': 'bad_params', control: 'bad_params', [`control?company_id=${UUID}`]: 'bad_params',
      'fact_apuntes?modifed_since=2026-12-27T00:00:00Z': 'bad_params', 'dim_empresa?limit=1&limit=2': 'bad_params', '?limit=5': 'bad_params',   // mal escrito, repetido y donde no toca
    }
    for (const [path, code] of Object.entries(bad)) expect(await errorOf(await ask(path)), path).toEqual([400, { error: code }])
  })
  it('rutas que no existen', async () => {
    for (const path of ['Dim_Empresa', 'x', 'dim-empresa', 'dim_empresa/otra']) expect(await errorOf(await ask(path)), path).toEqual([404, { error: 'unknown_entity' }])
  })
  it('sin configurar', async () => {
    delete env.EXPORT_SESSION
    expect(await errorOf(await ask('dim_empresa'))).toEqual([503, { error: 'gateway_unavailable' }])
  })
})

describe('la llamada', () => {
  it('cada ruta, a su función, con la clave en el cuerpo', async () => {
    supabase()
    const since = '2026-12-27T10:00:00.123456Z'
    await ask('')
    await ask(`fact_apuntes?company_id=${UUID}&year=2026&limit=500&cursor=abc&modified_since=${since}`)
    await ask(`tombstones?since=${since}&limit=10`)
    await ask(`control?company_id=${UUID}&year=2026`)
    const rpc = calls.filter((c) => !c.auth)
    expect(rpc.map((c) => [c.url.split('/rpc/')[1], c.body])).toEqual([
      ['export_catalog', { p_key: KEY }],
      ['export_page', { p_key: KEY, p_entity: 'fact_apuntes', p_company: UUID, p_year: 2026, p_limit: 500, p_cursor: 'abc', p_modified_since: since }],
      ['export_tombstones_page', { p_key: KEY, p_since: since, p_limit: 10 }],
      ['export_control', { p_key: KEY, p_company: UUID, p_year: 2026 }],
    ])
    for (const c of rpc) { expect(c.url).not.toContain('merp_'); expect(c.headers.Authorization).toBe('Bearer t1') }
  })
  it('un desfase horario con +, sin codificar, no se da por bueno', () => {
    expect(route(['fact_apuntes'], new URL('https://x/?modified_since=2026-12-27T10:00:00+00:00').searchParams)).toEqual({ error: 'bad_params' })
    expect(route(['fact_apuntes'], new URL('https://x/?modified_since=2026-12-27T10:00:00%2B00:00').searchParams).error).toBeUndefined()
  })
  it('el sobre, con los decimales tal cual, y las cabeceras', async () => {
    supabase()
    const r = await ask(`fact_apuntes?company_id=${UUID}`)
    const text = await r.text()
    expect(r.status).toBe(200)
    expect(JSON.parse(text)).toMatchObject({ api: 'mini-erp-export', version: '1', datos_ficticios: true, entity: 'fact_apuntes', count: 1, next_cursor: null })
    expect(text).toContain('40000.00')
    for (const x of [r, await ask('', { key: null })]) {
      expect(x.headers.get('Cache-Control')).toBe('no-store')
      expect(x.headers.get('X-Content-Type-Options')).toBe('nosniff')
      expect(x.headers.get('Content-Security-Policy')).toContain("default-src 'none'")
      expect(x.headers.get('Access-Control-Allow-Origin')).toBeNull()
    }
  })
})

describe('los errores', () => {
  it('los de la base de datos, cada uno con su estado', async () => {
    for (const code of ['invalid_key', 'entity_denied', 'company_denied', 'not_gateway', 'unknown_entity', 'bad_params', 'bad_limit', 'bad_cursor', 'rate_limited']) {
      forgetSession(); vi.restoreAllMocks(); supabase({ rpc: () => reply(`{"error" : "${code}"}`) })
      expect(await errorOf(await ask('dim_empresa')), code).toEqual([STATUS[code], { error: code }])
    }
    expect((await ask('dim_empresa')).headers.get('Retry-After')).toBe('60')
  })
  it('el corte de los 8 segundos', async () => {
    supabase({ rpc: () => reply({ code: '57014', message: 'canceling statement due to statement timeout' }, 500) })
    expect(await errorOf(await ask('dim_empresa'))).toEqual([504, { error: 'timeout' }])
  })
  it('uno interno va al registro y no a la respuesta', async () => {
    for (const rpc of [() => reply({ message: 'relation "erp.secreta" does not exist' }, 500), () => reply('<html>secreta</html>'), () => reply({ error: 'secreta' }), () => { throw new Error('secreta') }]) {
      forgetSession(); vi.restoreAllMocks(); vi.spyOn(console, 'error').mockImplementation(() => {}); supabase({ rpc })
      expect(await errorOf(await ask('dim_empresa'))).toEqual([500, { error: 'export_failed' }])
    }
  })
})

describe('la sesión de la pasarela', () => {
  const renewals = () => calls.filter((c) => c.auth)
  it('se renueva sin contraseña, se guarda y se reutiliza', async () => {
    supabase()
    await ask('dim_empresa'); await ask('dim_empresa')
    expect(renewals()).toHaveLength(1)
    expect(renewals()[0].url).toContain('grant_type=refresh_token')
    expect(renewals()[0].body).toEqual({ refresh_token: 'r0' })
    expect(kv.data.refresh_token).toBe('r1')
    forgetSession()                                    // otro proceso de Cloudflare: la lee del almacén
    await ask('dim_empresa')
    expect(renewals()).toHaveLength(1)
  })
  it('dos peticiones a la vez, una sola renovación', async () => {
    supabase()
    await Promise.all([ask('dim_empresa'), ask('dim_fecha'), ask('')])
    expect(renewals()).toHaveLength(1)
  })
  it('a menos de un minuto de caducar, se renueva', async () => {
    supabase()
    kv.data.access_token = JSON.stringify({ token: 'viejo', until: Date.now() + 30_000 })
    await ask('dim_empresa')
    expect(renewals()).toHaveLength(1)
    kv.data.access_token = JSON.stringify({ token: 'bueno', until: Date.now() + HOUR })
    forgetSession()
    await ask('dim_empresa')
    expect(calls.at(-1).headers.Authorization).toBe('Bearer bueno')
  })
  it('con un 401 se renueva una vez y se repite; con dos, se deja', async () => {
    kv.data.access_token = JSON.stringify({ token: 'rechazado', until: Date.now() + HOUR })
    supabase({ rpc: (n) => (n === 1 ? reply({ message: 'JWT expired' }, 401) : reply(PAGE)) })
    expect((await ask('dim_empresa')).status).toBe(200)
    expect(renewals()).toHaveLength(1)
    expect(calls.at(-1).headers.Authorization).toBe('Bearer t1')
    vi.restoreAllMocks(); vi.spyOn(console, 'error').mockImplementation(() => {}); forgetSession(); calls = []
    supabase({ rpc: () => reply({ message: 'JWT expired' }, 401) })
    expect(await errorOf(await ask('dim_empresa'))).toEqual([500, { error: 'export_failed' }])
    expect(calls.filter((c) => !c.auth)).toHaveLength(2)
  })
  it('si no se puede renovar, lo dice sin detalles', async () => {
    supabase({ auth: () => reply({ error_code: 'refresh_token_already_used' }, 400) })
    expect(await errorOf(await ask('dim_empresa'))).toEqual([503, { error: 'gateway_unavailable' }])
    expect(console.error.mock.calls.join()).toContain('refresh_token_already_used')
    delete kv.data.refresh_token
    expect((await ask('dim_empresa')).status).toBe(503)
  })
  it('si otro proceso la acaba de renovar, usa la suya', async () => {
    supabase({ auth: () => { kv.data.access_token = JSON.stringify({ token: 'del otro', until: Date.now() + HOUR }); return reply({}, 400) } })
    expect((await ask('dim_empresa')).status).toBe(200)
    expect(calls.at(-1).headers.Authorization).toBe('Bearer del otro')
  })
})

it('las tres funciones comparten las cabeceras de seguridad', () => {
  expect(ai).toBe(common)
  expect(tutor).toBe(common)
})
