import { describe, expect, it } from 'vitest'
import { AREAS, BOTTOM_AREAS, MOBILE_BAR, areaOf, filterEntries, firstScreen, isActive, isAdvanced, newActions, screenOf, searchEntries,
         showGroupTitle, visibleAreas, visibleGroups } from './areas'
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
    expect(biz).toContain('assets')
    // v0.78.0: el personal sale de Gestión empresarial y es un área propia, como Costes o Contabilidad
    expect(biz).not.toContain('payroll')
    expect(visibleAreas(all(true)).map((a) => a.id)).toContain('people')
    const people = visibleGroups('people', all(true)).flatMap((g) => g.items)
    expect(people).toEqual(expect.arrayContaining(['payroll', 'payroll_slip', 'payroll_irpf', 'payroll_termination', 'payroll_agreement', 'payroll_hours', 'personnel']))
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

describe('Barra lateral (v0.70.0, ADR 0081)', () => {
  it('sin accesos directos ↗: cada pantalla sale una sola vez en el menú', () => {
    for (const a of AREAS) for (const g of a.groups) for (const it of g.items) expect(it.to, `${a.id}.${g.id}`).toBeUndefined()
  })
  it('Aprender y Configuración van abajo y existen como áreas', () => {
    for (const id of BOTTOM_AREAS) expect(AREAS.some((a) => a.id === id)).toBe(true)
  })
  it('el título del grupo solo sale si tiene más de un botón (regresión: «Cobros y pagos › Cobros y pagos»)', () => {
    const t = visibleGroups('treasury', all())
    expect(showGroupTitle(t.find((g) => g.id === 'invest'))).toBe(false)   // v1.8.0: «Cobros y pagos» comparte grupo con «Cuenta del cliente»
    expect(showGroupTitle(t.find((g) => g.id === 'collect'))).toBe(true)
    expect(showGroupTitle(t.find((g) => g.id === 'cash'))).toBe(true)
  })
  it('«Ir a…» encuentra las pantallas sin tildes ni mayúsculas, también por el área', () => {
    const entries = searchEntries(visibleAreas(all()), all())
    expect(entries[0]).toEqual({ area: 'home', group: null, item: 'home' })
    expect(entries.some((e) => e.item?.dash)).toBe(false)
    const names = { journal: 'Libro diario', settlement: 'Liquidar IVA', balance: 'Balance', closing: 'Cierre del ejercicio' }
    const text = (e) => `${names[e.item] ?? ''} ${e.area === 'reports' ? 'Informes' : ''}`
    expect(filterEntries(entries, 'DIARIO', text).map((e) => e.item)).toEqual(['journal'])
    expect(filterEntries(entries, 'iva', text).map((e) => e.item)).toEqual(['settlement'])
    expect(filterEntries(entries, 'informes balance', text).map((e) => e.item)).toEqual(['balance'])
    expect(filterEntries(entries, '  ', text)).toHaveLength(entries.length)
  })
  it('«+ Nuevo» solo ofrece lo que se puede abrir (una demo ajena no puede crear asientos)', () => {
    expect(newActions(all().allowed).map((a) => a.id)).toEqual(['entry', 'invoice', 'partner', 'payment'])
    const o = all(); o.allowed.delete('entry')
    expect(newActions(o.allowed).map((a) => a.id)).not.toContain('entry')
  })
  it('la barra del móvil lleva a pantallas que existen', () => {
    for (const b of MOBILE_BAR) expect(b.screen === 'home' || SCREENS.some((s) => s.id === b.screen), b.id).toBe(true)
  })
  it('los textos de la barra lateral en los dos idiomas', () => {
    for (const d of [es, en]) {
      for (const k of ['change', 'search', 'searchPlaceholder', 'searchNone', 'new', 'collapse', 'expand', 'menu', 'bar']) expect(d.side[k], k).toBeTruthy()
      for (const a of newActions(all().allowed)) expect(d.side.newItem[a.id], a.id).toBeTruthy()
      for (const b of MOBILE_BAR) expect(d.side[`bar_${b.id}`], b.id).toBeTruthy()
    }
  })
})
