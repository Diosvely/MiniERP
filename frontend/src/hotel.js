// v0.93.0 · HOTEL (ADR 0104): las noches de una estancia, el reparto de un paquete por precios independientes y los
// indicadores del hotel. Las reglas viven en SQL (0132: erp.stay_nights_in, erp.bundle_split_amounts, erp.hotel_kpis);
// aquí están las mismas cuentas como funciones puras, para los formularios (que enseñan el resultado antes de guardar) y
// para Vitest.

import { round2 } from './fx'

const num = (v) => Number(String(v ?? '').replace(',', '.')) || 0
const DAY = 86400000
const toDay = (d) => Math.round(Date.parse(`${String(d).slice(0, 10)}T00:00:00Z`) / DAY)

// Noches de una estancia dentro de un periodo [desde, hasta]: la noche del día d se duerme si entrada <= d < salida
export function nightsIn(checkIn, checkOut, from, to) {
  if (!checkIn || !checkOut || !from || !to) return 0
  return Math.max(0, Math.min(toDay(checkOut), toDay(to) + 1) - Math.max(toDay(checkIn), toDay(from)))
}

// Noches de una estancia entera (0 si la salida no es posterior a la entrada)
export const stayNights = (checkIn, checkOut) => (checkIn && checkOut ? Math.max(0, toDay(checkOut) - toDay(checkIn)) : 0)

// Reparto de un importe por precios de venta independientes: cada parte, su proporción al céntimo; la última, el resto.
// Devuelve null si los precios suman cero (no se puede repartir).
export function bundleSplit(prices, amount) {
  const p = (prices ?? []).map(num)
  const sum = p.reduce((s, x) => s + x, 0)
  if (!p.length || sum <= 0 || p.some((x) => x < 0)) return null
  const total = round2(num(amount))
  const out = p.slice(0, -1).map((x) => round2(total * x / sum))
  return [...out, round2(total - out.reduce((s, x) => s + x, 0))]
}

// Las noches de un mes con la ocupación, repartidas por segmento (la regla del caso, §3.2 del diseño)
export function monthNights(rooms, days, occupancyPct, shareTo, shareOta) {
  const total = Math.round(num(rooms) * num(days) * num(occupancyPct) / 100)
  const to = Math.round(total * num(shareTo))
  const ota = Math.round(total * num(shareOta))
  return { available: num(rooms) * num(days), total, tour_operator: to, online_agency: ota, direct: total - to - ota }
}

// Los indicadores del hotel (null si falta el denominador)
const pct = (a, b) => (num(b) > 0 ? round2(num(a) / num(b) * 100) : null)
const per = (a, b) => (num(b) > 0 ? round2(num(a) / num(b)) : null)
export function hotelKpis({ occupied, available, roomsRevenue, gop, revenue, fbCost, fbRevenue, staff, commissions, roomsCost, undistributed, cleaningHours }) {
  return {
    occupancy: pct(occupied, available), adr: per(roomsRevenue, occupied), revpar: per(roomsRevenue, available),
    goppar: per(gop, available), gop_margin: pct(gop, revenue), fb_cost: pct(fbCost, fbRevenue),
    staff_cost: pct(staff, revenue), commissions: pct(commissions, roomsRevenue),
    // v1.6.0 · todo lo que ingresa el hotel por habitación disponible, y lo que cuesta cada habitación ocupada (ADR 0117)
    trevpar: per(revenue, available), cpor: per(roomsCost, occupied), full_room_cost: per(num(roomsCost) + num(undistributed), occupied), rooms_hour: per(occupied, cleaningHours),
  }
}
