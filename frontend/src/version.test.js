import { describe, expect, it } from 'vitest'
import pkg from '../package.json'
import { APP_VERSION, versionLabel } from './version'
import { APP_VERSION as FROM_SYNTHETIC } from './synthetic'

// v0.74.0 · la cabecera enseña siempre la versión de package.json
describe('versión visible', () => {
  it('es la de package.json', () => {
    expect(APP_VERSION).toBe(pkg.version)
    expect(FROM_SYNTHETIC).toBe(APP_VERSION)
  })
  it('se escribe con una v delante', () => {
    expect(versionLabel('0.74.0')).toBe('v0.74.0')
  })
})
