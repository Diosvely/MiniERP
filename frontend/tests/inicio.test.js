import { describe, expect, it } from 'vitest'
import es from '../src/i18n/es.js'
import en from '../src/i18n/en.js'
import { companyInitials, homeActions } from '../src/inicio.js'

// v0.69.0 · Inicio tras entrar: acciones en tarjetas
describe('inicio: iniciales de la empresa', () => {
  it('quita el paréntesis y la forma jurídica', () => {
    expect(companyInitials('Taller Atlántico SL (ficticia)')).toBe('TA')
    expect(companyInitials('Demo Papelería Norte S.L.')).toBe('DP')
    expect(companyInitials('Asesoría de la Costa SA')).toBe('AC')
    expect(companyInitials('')).toBe('')
    expect(companyInitials(null)).toBe('')
  })
})

describe('inicio: acciones', () => {
  const base = { isGuest: false, isOwner: false, canCreate: true, hasProfile: true, importShow: true, synthetic: true, cases: true }
  it('un registrado ve las 4 acciones de practicar, sin las del propietario', () => {
    expect(homeActions(base).map((a) => a.key)).toEqual(['create', 'synthetic', 'case', 'import'])
  })
  it('el propietario ve además compartir la demo y el uso de la web, al final', () => {
    expect(homeActions({ ...base, isOwner: true }).map((a) => a.key)).toEqual(['create', 'synthetic', 'case', 'import', 'share', 'usage'])
  })
  it('un invitado no ve ninguna acción', () => {
    expect(homeActions({ ...base, isGuest: true, isOwner: true })).toEqual([])
  })
  it('sin hueco para más empresas, «Crear» sigue visible pero avisa del límite y no salen los casos', () => {
    const a = homeActions({ ...base, canCreate: false })
    expect(a.find((x) => x.key === 'create').limit).toBe(true)
    expect(a.some((x) => x.key === 'case')).toBe(false)
  })
  it('sin perfiles sintéticos (falta la migración) no sale la empresa sintética', () => {
    expect(homeActions({ ...base, synthetic: false }).some((x) => x.key === 'synthetic')).toBe(false)
  })
  it('cada acción tiene título y texto en español y en inglés', () => {
    for (const lang of [es, en]) {
      for (const k of ['create', 'synthetic', 'case', 'import', 'share', 'usage']) {
        expect(lang.escritorio[k].title).toBeTruthy()
        expect(lang.escritorio[k].text).toBeTruthy()
      }
    }
  })
})
