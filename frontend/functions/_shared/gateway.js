// =====================================================================
// LA SESIÓN DE LA PASARELA (v1.12.0, ADR 0123): con qué usuario de Supabase entra la API de exportación
// ---------------------------------------------------------------------
// Supabase pide el CAPTCHA al entrar con correo y contraseña, y un servidor no puede resolverlo. Al renovar una sesión ya
// abierta no lo pide. Por eso aquí no hay contraseña: Diosvely entra una vez en la web como usuario pasarela, guarda el
// «refresh token» en el almacén KV y esta función renueva la sesión sola (docs/api/GUIA.md).
//   · Binding KV "EXPORT_SESSION", con la clave refresh_token. La función añade access_token (dura una hora).
//   · Un refresh token solo vale una vez: Supabase da otro en cada renovación y se guarda en el acto. Si se perdiera al
//     guardar, el anterior sigue valiendo mientras el nuevo no se use.
//   · Aquí no está service_role: lo máximo que da esta sesión es ser un usuario más, y sin una clave de exportación no lee nada.
// =====================================================================

const MARGIN = 60_000                         // se renueva 60 s antes de caducar
let memory = null                             // { token, until }: dura lo que dure el proceso de Cloudflare
let renewing = null                           // dos peticiones a la vez renuevan una sola vez
export const forgetSession = () => { memory = null; renewing = null }   // para las pruebas

const alive = (s, bad) => Boolean(s?.token) && s.token !== bad && s.until - MARGIN > Date.now()
const stored = async (kv) => { try { return JSON.parse(await kv.get('access_token')) } catch { return null } }

async function renew(env, bad) {
  const kv = env.EXPORT_SESSION
  const saved = await stored(kv)
  if (alive(saved, bad)) return saved
  const refresh = (await kv.get('refresh_token'))?.trim()
  if (!refresh) throw new Error('falta refresh_token en EXPORT_SESSION')
  const r = await fetch(`${env.VITE_SUPABASE_URL}/auth/v1/token?grant_type=refresh_token`, {
    method: 'POST', headers: { apikey: env.VITE_SUPABASE_KEY, 'Content-Type': 'application/json' }, body: JSON.stringify({ refresh_token: refresh }),
  })
  const body = await r.json().catch(() => ({}))
  if (!r.ok || !body.access_token || !body.refresh_token) {
    const other = await stored(kv)            // quizá otra copia de la función acaba de renovarla
    if (alive(other, bad)) return other
    throw new Error(`no se pudo renovar la sesión de la pasarela (${r.status} ${body.error_code ?? ''})`)
  }
  const session = { token: body.access_token, until: Date.now() + Number(body.expires_in ?? 3600) * 1000 }
  await kv.put('refresh_token', body.refresh_token)
  await kv.put('access_token', JSON.stringify(session), { expirationTtl: Math.max(60, Number(body.expires_in ?? 3600)) })
  return session
}

// El token de la pasarela. `bad`: uno que Supabase acaba de rechazar, para no volver a usarlo
export async function gatewayToken(env, bad = null) {
  if (alive(memory, bad)) return memory.token
  renewing ??= renew(env, bad).finally(() => { renewing = null })
  memory = await renewing
  return memory.token
}
