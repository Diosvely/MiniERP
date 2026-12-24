import { BookOpenCheck, Building2, CalendarCheck, ChartColumn, Factory, GraduationCap, House, Landmark, ReceiptText, Settings, ShoppingCart, Users, Store } from 'lucide-react'

// v0.70.0 · Lo que comparten la barra lateral y la barra de abajo del móvil (ADR 0081)
export const AREA_ICONS = { home: House, daily: CalendarCheck, accounting: BookOpenCheck, billing: ShoppingCart, treasury: Landmark, taxes: ReceiptText,
                            business: Building2, people: Users, retail: Store, costs: Factory, reports: ChartColumn, learn: GraduationCap, config: Settings }
