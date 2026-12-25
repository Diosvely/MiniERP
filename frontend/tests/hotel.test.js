import { describe, expect, it } from 'vitest'
import { bundleSplit, hotelKpis, monthNights, nightsIn, stayNights } from '../src/hotel'

// Las cifras del caso «Hotel Cardón Azul» (diseño v0.93.0, §3); la fase 116 comprueba las mismas en SQL
describe('las noches del mes', () => {
  it('la estancia del 29-01 al 03-02: 3 noches en enero y 2 en febrero', () => {
    expect(nightsIn('2026-01-29', '2026-02-03', '2026-01-01', '2026-01-31')).toBe(3)
    expect(nightsIn('2026-01-29', '2026-02-03', '2026-02-01', '2026-02-28')).toBe(2)
    expect(stayNights('2026-01-29', '2026-02-03')).toBe(5)
  })
  it('ninguna noche fuera del periodo, y la salida no cuenta', () => {
    expect(nightsIn('2026-03-01', '2026-03-05', '2026-01-01', '2026-01-31')).toBe(0)
    expect(nightsIn('2026-01-01', '2026-02-01', '2026-01-01', '2026-01-31')).toBe(31)
    expect(stayNights('2026-01-10', '2026-01-10')).toBe(0)
    expect(nightsIn('', '2026-01-10', '2026-01-01', '2026-01-31')).toBe(0)
  })
  it('julio con el 82 %: 2.542 noches (1.196 / 897 / 449)', () => {
    expect(monthNights(100, 31, 82, 1240 / 2635, 465 / 2635)).toEqual({ available: 3100, total: 2542, tour_operator: 1196, online_agency: 449, direct: 897 })
    expect(monthNights(100, 31, 85, 1240 / 2635, 465 / 2635)).toEqual({ available: 3100, total: 2635, tour_operator: 1240, online_agency: 465, direct: 930 })
  })
})

describe('el reparto del paquete por precios independientes', () => {
  it('todo incluido de enero: 223.200 → 126.156,52 + 97.043,48', () => {
    expect(bundleSplit([130, 100], 223200)).toEqual([126156.52, 97043.48])
    expect(bundleSplit([130, 100], 180)).toEqual([101.74, 78.26])
  })
  it('alojamiento y desayuno: 130/160', () => {
    expect(bundleSplit([130, 30], 130200)).toEqual([105787.5, 24412.5])
    expect(bundleSplit([130, 30], 420)).toEqual([341.25, 78.75])
  })
  it('un solo redondeo: el resto va a la última parte y el total cuadra', () => {
    expect(bundleSplit([1, 1, 1], 100)).toEqual([33.33, 33.33, 33.34])
    expect(bundleSplit([130], 60450)).toEqual([60450])
  })
  it('precios en cero o negativos: no se puede repartir', () => {
    expect(bundleSplit([0, 0], 100)).toBeNull()
    expect(bundleSplit([], 100)).toBeNull()
    expect(bundleSplit([130, -1], 100)).toBeNull()
  })
})

describe('los indicadores del hotel (enero)', () => {
  it('los ocho de la ficha', () => {
    expect(hotelKpis({ occupied: 2635, available: 3100, roomsRevenue: 292394.02, gop: 166557.21, revenue: 431850,
      fbCost: 41836.79, fbRevenue: 139455.98, staff: 157000, commissions: 10881 })).toMatchObject({
      occupancy: 85, adr: 110.97, revpar: 94.32, goppar: 53.73, gop_margin: 38.57, fb_cost: 30, staff_cost: 36.36, commissions: 3.72 })
  })
  it('julio, con los de la v1.6.0: todo por habitación y lo que cuesta cada noche', () => {
    expect(hotelKpis({ occupied: 2542, available: 3100, revenue: 416594.71, roomsCost: 76776.6, undistributed: 70988, cleaningHours: 1344 })).toMatchObject({ trevpar: 134.39, cpor: 30.2, full_room_cost: 58.13, rooms_hour: 1.89 })
  })
  it('sin noches disponibles, sin indicador', () => {
    expect(hotelKpis({ occupied: 0, available: 0 }).occupancy).toBeNull()
    expect(hotelKpis({ occupied: 0, available: 0 }).adr).toBeNull()
  })
})
