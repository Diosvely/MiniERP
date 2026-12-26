// PANTALLAS de la empresa. Desde la v0.63.0 se llega a ellas por las ÁREAS de arriba y su cinta (src/areas.js, ADR 0072).
//   · Modo BÁSICO (por defecto): en cada área, solo lo del día a día (basic: true).
//   · Modo AUDITOR: todo.
//   (group: el área antigua del menú lateral; ya no se usa para el menú)
// Cada entrada lleva un nombre sencillo y, debajo, el término técnico (nav.<id>.label / nav.<id>.sub en el i18n).
//   basic: true      → sale en el menú Básico
//   basic: 'hidden'  → no sale en el menú Básico, pero es del modo Básico (se llega desde Inicio; sin aviso)
//   write: true      → solo si se puede escribir (no en demos ni para el rol viewer)
export const SCREENS = [
  { id: 'home', group: '', basic: true },
  { id: 'tableros', group: '', basic: 'hidden', menu: false },   // v0.52.0 · desde la barra superior (#/…/tableros/<código>)
  // v0.99.0 · «Cada día es fin de mes»: el flash del día, el parte diario de la fábrica y el calendario (ADR 0110)
  { id: 'today', group: 'menuCosts', basic: true },
  { id: 'production_report', group: 'menuCosts', basic: true },
  { id: 'work_calendar', group: 'menuCosts', basic: true },
  // v1.0.0 · carga y capacidad: quién hay, quién falta y cuánto da la norma (ADR 0111)
  { id: 'workforce', group: 'menuCosts', basic: true },
  { id: 'norms', group: 'menuCosts', basic: true },
  { id: 'entries', group: 'menuAccounting', basic: true },   // v0.47.0 · la pantalla principal: una fila por asiento
  { id: 'entry', group: 'menuAccounting', basic: true, write: true, menu: false },   // v0.47.0 · se abre desde «Asientos» (+ Nuevo)
  { id: 'journal', group: 'menuAccounting', basic: true },
  { id: 'corporate_tax', group: 'menuAccounting' },   // v0.41.0 · antes del cierre
  { id: 'closing', group: 'menuAccounting' },
  { id: 'equity', group: 'menuAccounting' },   // v0.42.0 · el reparto, después del cierre
  { id: 'financing', group: 'menuAccounting' },   // v0.43.0 · préstamos y leasing
  { id: 'grants', group: 'menuAccounting' },   // v0.44.0 · subvenciones
  { id: 'assets', group: 'menuAccounting', basic: 'hidden' },
  { id: 'adjustments', group: 'menuAccounting' },
  { id: 'subsequent', group: 'menuAccounting' },   // v0.98.0 · hechos posteriores al cierre (ADR 0109)
  { id: 'payroll', group: 'menuAccounting' },   // v0.38.0
  { id: 'payroll_agreement', group: 'menuAccounting' },   // v0.77.0 · el convenio por año (ADR 0088)
  { id: 'seasonal', group: 'menuAccounting', basic: true },           // v1.10.0 · fijos discontinuos: la bolsa y los llamamientos (ADR 0121)
  { id: 'payroll_hours', group: 'menuAccounting' },       // v0.77.0 · horas por centro de coste
  { id: 'payroll_slip', group: 'menuAccounting' },        // v0.77.0 · el recibo de salario explicado
  { id: 'payroll_irpf', group: 'menuAccounting' },        // v0.78.0 · el IRPF paso a paso y la regularización (ADR 0089)
  { id: 'payroll_termination', group: 'menuAccounting' }, // v0.79.0 · baja, finiquito e indemnización (ADR 0090)
  { id: 'personnel', group: 'menuAccounting' },           // v0.77.0 · zoom en gastos de personal (PyG → horas)
  { id: 'invoices', group: 'menuInvoices', basic: true },
  { id: 'payments', group: 'menuInvoices', basic: true },
  { id: 'statement', group: 'menuInvoices', basic: true },   // v1.8.0 · cuenta del cliente (ADR 0119)
  // v0.95.0 · contratos largos (avance, certificaciones, pérdidas) y retenciones de garantía (ADR 0106)
  { id: 'contracts', group: 'menuInvoices', basic: true },
  { id: 'retentions', group: 'menuInvoices', basic: true },
  // v0.96.0 · empresas de servicios: cuotas, suplidos, horas y rentabilidad (ADR 0107)
  { id: 'recurring', group: 'menuInvoices', basic: true },
  { id: 'outlays', group: 'menuInvoices', basic: true },
  { id: 'timesheets', group: 'menuInvoices', basic: true },
  { id: 'service_margin', group: 'menuInvoices', basic: true },
  { id: 'treasury', group: 'menuInvoices' },
  { id: 'investments', group: 'menuInvoices' },   // v0.89.0 · inversiones financieras: las tres categorías del plan PYMES (ADR 0100)
  { id: 'settlement', group: 'menuTaxes', basic: true },
  { id: 'forms', group: 'menuTaxes' },   // v0.39.0
  { id: 'withholdings', group: 'menuTaxes' },
  { id: 'prorata', group: 'menuTaxes' },
  { id: 'taxes', group: 'menuTaxes', basic: 'hidden' },
  { id: 'case', group: 'menuReports', basic: true, caseOnly: true },   // v0.46.0 · solo en la empresa de un caso completo
  { id: 'together', group: 'menuReports', basic: true },   // v1.4.0 · los tres informes juntos (ADR 0115)
  { id: 'balance', group: 'menuReports', basic: true },
  { id: 'pyg', group: 'menuReports', basic: true },
  { id: 'cashflow', group: 'menuReports' },
  { id: 'ecpn', group: 'menuReports' },   // v0.44.0 · estado de cambios en el patrimonio neto
  { id: 'ratios', group: 'menuReports' },
  { id: 'horizontal', group: 'menuReports' },
  { id: 'memory', group: 'menuReports' },   // v0.65.1 · la memoria de las cuentas anuales (ADR 0077)   // v0.65.0 · análisis horizontal y vertical (ADR 0076)
  { id: 'reports', group: 'menuReports' },
  { id: 'checks', group: 'menuReports' },
  { id: 'accounts', group: 'menuMasterData' },
  { id: 'partners', group: 'menuMasterData', basic: true },
  { id: 'access', group: 'menuMasterData', owner: true },
  // v0.72.0 · Costes por procesos (ADR 0083): en modo Básico se ve todo
  { id: 'cost_centers', group: 'menuCosts', basic: true },
  { id: 'cost_month', group: 'menuCosts', basic: true },
  { id: 'cost_sheet', group: 'menuCosts', basic: true },
  { id: 'cost_standard', group: 'menuCosts', basic: true },   // v0.74.0 · la ficha de costo (ADR 0085)
  { id: 'cost_margin', group: 'menuCosts', basic: true },     // v0.75.0 · margen y punto muerto (ADR 0086)
  { id: 'cost_budget', group: 'menuCosts', basic: true },     // v0.76.0 · presupuesto anual (ADR 0087)
  { id: 'cost_budget_actual', group: 'menuCosts', basic: true },   // v0.76.0 · presupuesto frente a real (ADR 0087)
  { id: 'stock', group: 'menuCosts', basic: true },   // v0.81.0 · almacén: kárdex, vales, recuento y cierre (ADR 0092)
  { id: 'orders', group: 'menuCosts', basic: true },   // v0.82.0 · costes por pedidos: hoja de costes, tasa y cierre (ADR 0093)
  { id: 'abc', group: 'menuCosts', basic: true },   // v0.83.0 · costes ABC: los indirectos por actividades (ADR 0094)
  { id: 'decisions', group: 'menuCosts', basic: true },   // v0.84.0 · decisiones a corto plazo: cinco simuladores (ADR 0095)
  { id: 'forecast', group: 'menuCosts', basic: true },   // v0.86.0 · previsión de gestión del cierre de mes (ADR 0097)
  // v0.92.0 · comercio: caja diaria, recuento y mermas, margen por familia, ficha del sector (ADR 0103)
  { id: 'retail_cash', group: 'menuCosts', basic: true },
  { id: 'retail_count', group: 'menuCosts', basic: true },
  { id: 'retail_margin', group: 'menuCosts', basic: true },
  { id: 'retail_sector', group: 'menuCosts', basic: true },
  { id: 'retail_behind', group: 'menuCosts', basic: true },
  { id: 'hotel_stays', group: 'menuCosts', basic: true },
  { id: 'hotel_bundles', group: 'menuCosts', basic: true },
  { id: 'hotel_departments', group: 'menuCosts', basic: true },
  { id: 'hotel_usali', group: 'menuCosts', basic: true },   // v1.11.0 · informe USALI (ADR 0122)
  // v1.6.0 · escandallos y «¿Acepto este pedido o reserva?» (ADR 0117)
  { id: 'recipes', group: 'menuCosts', basic: true },
  { id: 'accept_order', group: 'menuCosts', basic: true },
  // v1.7.0 · reservas futuras y cierre del día (ADR 0118)
  { id: 'bookings', group: 'menuCosts', basic: true },
  { id: 'daily_close', group: 'menuCosts', basic: true },
  // v1.8.0 · contratos de cupo (ADR 0119)
  { id: 'allotments', group: 'menuCosts', basic: true },
  // v1.9.0 · reserva para inversiones en Canarias y reserva de reposición (ADR 0120)
  { id: 'ric', group: 'menuTaxes', basic: true },
  { id: 'ffe_reserve', group: 'menuCosts', basic: 'hidden' },
  // v0.94.0 · tienda online: liquidaciones del intermediario y devoluciones (ADR 0105)
  { id: 'online_settlements', group: 'menuCosts', basic: true },
  { id: 'online_returns', group: 'menuCosts', basic: true },
  // Ficha de un asiento: no sale en ningún menú, se llega desde el libro mayor (#/…/asiento/<año>/<nº>)
  { id: 'asiento', group: 'menuAccounting', basic: 'hidden', menu: false },
]
