// v0.74.0 · La versión de la app (la de package.json, que tests/version.test.js iguala con el CHANGELOG).
// Se enseña siempre en la cabecera, junto al selector de idioma, para saber qué versión se está usando.
import { version } from '../package.json'

export const APP_VERSION = version
export const versionLabel = (v = APP_VERSION) => `v${v}`
