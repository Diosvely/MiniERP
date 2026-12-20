// La clave pública del CAPTCHA de Cloudflare Turnstile (v0.88.0: en su propio módulo, así Turnstile.jsx solo exporta
// el componente). Sin VITE_TURNSTILE_SITE_KEY (desarrollo, o antes de configurarlo) vale '' y no se pinta nada.
export const CAPTCHA_KEY = import.meta.env.VITE_TURNSTILE_SITE_KEY || ''
