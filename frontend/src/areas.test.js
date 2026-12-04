import { describe, expect, it } from 'vitest'
import { AREAS, areaOf, firstScreen, isActive, isAdvanced, screenOf, visibleAreas, visibleGroups } from './areas'
import { SCREENS } from './screens'
import es from './i18n/es'
import en from './i18n/en'

const all = (isBasic = false) => ({
  allowed: new Set(SCREENS.map((s) => s.id)),
  basic: new Set(SCREENS.filter((s) => s.basic === true).map((s) => s.id)),
  isBasic,
})

describe('Interfaz por áreas (v0.63.0)', () => {
  it('cada pantalla del menú está en una y solo una área (los accesos directos no cuentan)', () => {
    const where = {}
    for (const a of AREAS) for (const g of a.groups) for (const it of g.items) {
      const s = screenOf(it)
      if (s && !it.includes?.('/')) (where[s] ??= []).push(a.id)
    }
    const inMenu = SCREENS.filter((s) => s.menu !== false && s.id !== 'home').map((s) => s.id)
    for (const id of inMenu) expect(where[id], id).toHaveLength(1)
    expect(areaOf('entry')).toBe('accounting')
    expect(areaOf('tableros')).toBe('reports')
    expect(areaOf('treasury')).toBe('treasury')
    expect(areaOf('balance')).toBe('reports')   // L1: el Balance vive en Informes; Cierre solo lo enlaza
  })
  it('regla de tamaño: como mucho 4 grupos por área y 5 botones por grupo', () => {
    for (const a of AREAS) {
      expect(a.groups.length, a.id).toBeLessThanOrEqual(4)
      for (const g of a.groups) expect(g.items.length, `${a.id}.${g.id}`).toBeLessThanOrEqual(5)
    }
  })
  it('el modo Básico no esconde nada: lo del modo Auditor sale marcado (regresión: faltaban Nóminas, Amortizaciones y los tableros)', () => {
    const acc = visibleGroups('accounting', all(true)).flatMap((g) => g.items)
    expect(acc).toContain('entries')
    expect(acc).toContain('adjustments')
    expect(isAdvanced('adjustments', all(true))).toBe(true)
    expect(isAdvanced('entries', all(true))).toBe(false)
    expect(isAdvanced('adjustments', all(false))).toBe(false)
    expect(visibleAreas(all(true)).map((a) => a.id)).toContain('business')
    const biz = visibleGroups('business', all(true)).flatMap((g) => g.items)
    expect(biz).toEqual(expect.arrayContaining(['assets', 'payroll']))
    const rep = visibleGroups('reports', all(true)).flatMap((g) => g.items)
    for (const it of rep.filter((i) => i.dash)) expect(isAdvanced(it, all(true))).toBe(false)
    expect(rep.filter((i) => i.dash)).toHaveLength(2)
    expect(firstScreen('treasury', all())).toBe('payments')
    expect(firstScreen('business', all(true))).toBe('assets')   // sin pantallas básicas: la primera
    expect(firstScreen('accounting', all(true))).toBe('entries')
  })
  it('lo que no está permitido no sale (Accesos sin permiso: Configuración desaparece salvo con acciones de empresa)', () => {
    const o = all(); o.allowed.delete('access')
    expect(visibleAreas(o).map((a) => a.id)).not.toContain('config')
    expect(visibleAreas(o, { companyActions: true }).map((a) => a.id)).toContain('config')
  })
  it('el botón activo, también con la pestaña de Tesorería y con Nuevo asiento', () => {
    expect(isActive('treasury', 'treasury', null)).toBe(true)
    expect(isActive('treasury', 'treasury', 'forecast')).toBe(false)
    expect(isActive('treasury/forecast', 'treasury', 'forecast')).toBe(true)
    expect(isActive('entries', 'entry', null)).toBe(true)
    expect(isActive('reports', 'reports', 'mayor')).toBe(true)
  })
  it('los textos de áreas, grupos y botones en los dos idiomas', () => {
    for (const d of [es, en]) {
      for (const a of AREAS) expect(d.area[a.id], a.id).toBeTruthy()
      for (const a of AREAS) for (const g of a.groups) expect(d.areaGroup[g.id], g.id).toBeTruthy()
      for (const k of ['practice', 'pgc', 'treasury_accounts', 'treasury_forecast', 'treasury_reconcile']) expect(d.areaItem[k]).toBeTruthy()
      expect(d.areaGroup.companyActions).toBeTruthy()
    }
  })
})
