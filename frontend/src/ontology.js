// LA ONTOLOGÍA (v1.21.0, ADR 0131): qué norma hay detrás de cada concepto del glosario y con qué otras palabras se busca.
// La base de datos tiene una copia (erp.concept_sources, y aliases / no_norm / pending en erp.concepts): las migraciones 0155 y 0156 salen de aquí
// con tests/ontologySql.js, y tests/ontology.test.js vigila que coincidan. Si cambias algo, añade una migración.

// Concepto → sus fuentes: [clave de src/sources.js, artículo en español, artículo en inglés].
// Sin artículo: el concepto llega a la norma por sus operaciones y comprobaciones, y vale la referencia general de la fuente.
// «PGC» es el general (RD 1514/2007). El de PYMES numera distinto: impuestos sobre beneficios es su norma 15.ª y provisiones, la 17.ª.
export const CONCEPT_SOURCES = {
  entry: [['pgc']],
  chart: [['pgc', 'Real Decreto 1514/2007: el plan general', 'Royal Decree 1514/2007: the general chart'], ['pgcpymes', 'Real Decreto 1515/2007: el plan de PYMES', 'Royal Decree 1515/2007: the SME chart']],
  fiscalYear: [['lsc', 'Art. 26: el ejercicio social', 'Art. 26: the financial year']],
  closing: [['pgc']],
  journal: [['ccom', 'Arts. 25 y 28.2: el libro Diario', 'Arts. 25 and 28.2: the journal']],
  trialBalance: [['ccom', 'Art. 28.1: balances de comprobación, al menos cada trimestre', 'Art. 28.1: trial balances, at least quarterly']],
  balance: [['ccom', 'Arts. 34 y 35: cuentas anuales y balance', 'Arts. 34 and 35: annual accounts and balance sheet'], ['pgcmodelos', 'PGC, tercera parte, 6.ª: balance', 'PGC, part three, 6.ª: balance sheet']],
  pyg: [['ccom', 'Art. 34: cuentas anuales', 'Art. 34: annual accounts'], ['pgcmodelos', 'PGC, tercera parte, 7.ª: cuenta de pérdidas y ganancias', 'PGC, part three, 7.ª: income statement']],
  equity: [['ccom', 'Art. 36: los elementos de las cuentas anuales', 'Art. 36: the elements of the annual accounts']],
  cashflow: [['ccom', 'Art. 34: cuentas anuales', 'Art. 34: annual accounts'], ['pgcmodelos', 'PGC, tercera parte, 9.ª: estado de flujos de efectivo', 'PGC, part three, 9.ª: statement of cash flows']],
  depreciation: [['pgc'], ['lis']],
  vat: [['liva', 'Arts. 4, 90 y 91: hecho imponible y tipos', 'Arts. 4, 90 and 91: taxable event and rates']],
  igic: [['ley20_1991', 'Arts. 2 y 4: naturaleza y hecho imponible', 'Arts. 2 and 4: nature and taxable event'], ['dl1_2025', 'Arts. 32 a 41: tipos de gravamen', 'Arts. 32 to 41: rates']],
  inputTax: [['aeat303'], ['atc420']],
  outputTax: [['aeat303'], ['atc420']],
  taxBase: [['liva', 'Art. 78: base imponible', 'Art. 78: taxable amount'], ['ley20_1991', 'Art. 22: base imponible', 'Art. 22: taxable amount']],
  invoice: [['liva', 'Art. 164: obligación de facturar', 'Art. 164: duty to issue invoices'], ['rd1619', 'Art. 6: contenido de la factura', 'Art. 6: invoice contents'], ['pgc']],
  creditMemo: [['liva', 'Art. 80: modificación de la base imponible', 'Art. 80: adjusting the taxable amount'], ['rd1619', 'Art. 15: facturas rectificativas', 'Art. 15: corrective invoices'], ['pgc']],
  settlement: [['aeat303'], ['atc420']],
  prorata: [['liva', 'Arts. 102 a 104: regla de prorrata', 'Arts. 102 to 104: pro rata rule'], ['ley20_1991', 'Arts. 35 a 39: regla de prorrata', 'Arts. 35 to 39: pro rata rule']],
  reverseCharge: [['liva', 'Arts. 84.Uno.2.º y 85: el destinatario como sujeto pasivo y las compras a la UE', 'Arts. 84.Uno.2.º and 85: the customer as the taxable person, and EU purchases'], ['ley20_1991', 'Art. 19.1.2.º: el destinatario como sujeto pasivo', 'Art. 19.1.2.º: the customer as the taxable person']],
  surcharge: [['liva', 'Arts. 148, 154 y 156: recargo de equivalencia', 'Arts. 148, 154 and 156: equivalence surcharge']],
  withholding: [['lirpf'], ['rirpf']],
  openItem: [['pgc']],
  fixedAsset: [['pgc'], ['liva']],
  netBookValue: [['pgc', 'PGC, marco conceptual, 6.º, 9: valor contable o en libros', 'PGC, conceptual framework, 6.º, 9: carrying amount']],
  deferral: [['pgc']],
  badDebt: [['pgc'], ['lis']],
  provision: [['pgc'], ['lis']],
  assetImpairment: [['pgc', 'PGC, norma de valoración 2.ª: inmovilizado material', 'PGC, measurement rule 2.ª: property, plant and equipment']],
  inventoryChange: [['pgc']],
  accrual: [['pgc', 'PGC, marco conceptual, 3.º, 2: devengo', 'PGC, conceptual framework, 3.º, 2: accrual']],
  payroll: [['lgss'], ['cotizacion2026'], ['rirpf']],
  socialSecurity: [['lgss', 'Arts. 141 y 147: obligados y base de cotización', 'Arts. 141 and 147: who must contribute and the contribution base'], ['cotizacion2026', 'Tipos y bases de cotización de 2026', '2026 contribution rates and bases']],
  taxForm: [['aeat303'], ['atc420']],
  thirdPartyReturn: [['rd1065'], ['aeat347faq']],
  taxableBase: [['lis', 'Art. 10: la base imponible', 'Art. 10: the taxable base']],
  temporaryDifference: [['pgc', 'PGC, norma de valoración 13.ª: impuestos sobre beneficios', 'PGC, measurement rule 13.ª: income taxes']],
  currentTax: [['lis'], ['pgc']],
  deferredTax: [['pgc', 'PGC, norma de valoración 13.ª: impuestos sobre beneficios', 'PGC, measurement rule 13.ª: income taxes']],
  legalReserve: [['lsc'], ['pgc']],
  interimDividend: [['lsc', 'Art. 277: cantidades a cuenta de dividendos', 'Art. 277: interim dividends']],
  sharePremium: [['lsc', 'Art. 298: aumento con prima', 'Art. 298: capital increase with a premium']],
  uncalledCapital: [['lsc'], ['pgc']],
  amortizedCost: [['pgc']],
  effectiveRate: [['pgc', 'PGC, marco conceptual, 6.º: coste amortizado y tipo de interés efectivo', 'PGC, conceptual framework, 6.º: amortised cost and effective interest rate']],
  financeLease: [['pgc']],
  debtMaturity: [['pgcmodelos', 'PGC, tercera parte, 6.ª, 1: qué es corriente y qué no', 'PGC, part three, 6.ª, 1: what is current and what is not']],
  capitalGrant: [['pgc']],
  refundableGrant: [['pgc', 'PGC, norma de valoración 18.ª: subvenciones, donaciones y legados', 'PGC, measurement rule 18.ª: grants, donations and legacies']],
  groupsEightNine: [['pgc', 'PGC, norma de valoración 18.ª: subvenciones, donaciones y legados', 'PGC, measurement rule 18.ª: grants, donations and legacies'], ['pgcmodelos', 'PGC, tercera parte, 8.ª: ingresos y gastos reconocidos', 'PGC, part three, 8.ª: recognised income and expense']],
  equityStatement: [['ccom', 'Art. 34: cuentas anuales', 'Art. 34: annual accounts'], ['pgcmodelos', 'PGC, tercera parte, 8.ª: estado de cambios en el patrimonio neto', 'PGC, part three, 8.ª: statement of changes in equity'], ['lsc', 'Art. 257.3: cuándo no es obligatorio', 'Art. 257.3: when it is not mandatory']],
  investmentReserve: [['ley19_1994', 'Art. 27: Reserva para inversiones en Canarias', 'Art. 27: Canary Islands investment reserve']],
  seasonalContract: [['et', 'Art. 16: contrato fijo-discontinuo', 'Art. 16: permanent seasonal contract']],
  factoring: [['pgc', 'PGC, norma de valoración 9.ª: instrumentos financieros', 'PGC, measurement rule 9.ª: financial instruments']],
  foreignCurrency: [['pgc', 'PGC, norma de valoración 11.ª: moneda extranjera', 'PGC, measurement rule 11.ª: foreign currency']],
}

// Comprobación del auditor → el artículo de cada una de sus fuentes (las fuentes salen de erp.audit_checks; aquí, solo qué parte se usa)
const nrv = (n, es, en) => ({ pgc: { es: `PGC, norma de valoración ${n}: ${es}`, en: `PGC, measurement rule ${n}: ${en}` } })
const principles = { pgc: { es: 'PGC, marco conceptual, 3.º: principios contables (devengo)', en: 'PGC, conceptual framework, 3.º: accounting principles (accrual)' } }
export const CHECK_REFS = {
  assets_ledger: nrv('2.ª', 'inmovilizado material', 'property, plant and equipment'), assets_pending: nrv('2.ª', 'inmovilizado material', 'property, plant and equipment'),
  adjustments_ledger: principles, accruals_unreversed: principles,
  impairments_collected: nrv('9.ª', 'instrumentos financieros', 'financial instruments'), financing_ledger: nrv('9.ª', 'instrumentos financieros', 'financial instruments'),
  provisions_ledger: nrv('15.ª', 'provisiones y contingencias', 'provisions and contingencies'), provisions_review: nrv('15.ª', 'provisiones y contingencias', 'provisions and contingencies'),
  inventory_ledger: nrv('10.ª', 'existencias', 'inventories'), grants_ledger: nrv('18.ª', 'subvenciones, donaciones y legados', 'grants, donations and legacies'),
  tax_quota: { liva: { es: 'Arts. 78 y 90: base imponible y tipo', en: 'Arts. 78 and 90: taxable amount and rate' }, ley20_1991: { es: 'Art. 22: base imponible', en: 'Art. 22: taxable amount' } },
  tax_territory: { liva: { es: 'Art. 4: hecho imponible', en: 'Art. 4: taxable event' }, ley20_1991: { es: 'Arts. 2 y 4: naturaleza y hecho imponible', en: 'Arts. 2 and 4: nature and taxable event' } },
  advances_ledger: { liva: { es: 'Art. 75.Dos: el anticipo devenga el impuesto al cobrarlo', en: 'Art. 75.Dos: an advance triggers the tax when collected' },
    ley20_1991: { es: 'Art. 18.Dos: el anticipo devenga el impuesto al cobrarlo', en: 'Art. 18.Dos: an advance triggers the tax when collected' } },
}

// Sin norma: técnica contable o de gestión, estándar del sector o algo propio de este ERP
export const NO_NORM = [
  'debit', 'credit', 'doubleEntry', 'draft', 'posting', 'reversal', 'subaccount', 'partner', 'ledger', 'inverseBalance', 'ratio', 'workingCapital', 'aging',
  'controlledAccount', 'controlMode', 'auditCheck', 'exercise', 'operationCatalog',
  'ebitda', 'margin', 'budget', 'variance', 'breakEven', 'costSheet', 'usali', 'adrRevpar',
]

// Textos que Diosvely aún no ha validado (se dice en el Glosario)
export const PENDING = ['ebitda', 'margin', 'budget', 'variance', 'breakEven', 'costSheet', 'usali', 'adrRevpar', 'investmentReserve', 'seasonalContract', 'factoring', 'foreignCurrency']

// Con qué otras palabras se busca un concepto (en minúsculas y sin tildes, como compara el buscador)
export const ALIASES = {
  entry: ['apunte', 'asiento contable'], closing: ['cierre de ano', 'cerrar el ano', 'year end'], pyg: ['cuenta de resultados', 'beneficio', 'perdidas'],
  balance: ['activo y pasivo'], cashflow: ['tesoreria', 'cash flow', 'caja'], equity: ['fondos propios'], workingCapital: ['capital circulante'],
  withholding: ['retencion', 'irpf', 'abogado', 'notario', 'asesor', 'modelo 111'], creditMemo: ['abono', 'devolucion', 'nota de credito'],
  openItem: ['factura pendiente', 'sin pagar'], badDebt: ['impago', 'moroso', 'insolvencia'], payroll: ['sueldo', 'salario'],
  socialSecurity: ['seguros sociales', 'cotizacion'], taxForm: ['modelo 303', 'modelo 420', 'hacienda'], thirdPartyReturn: ['347'],
  currentTax: ['impuesto sobre sociedades', 'modelo 200'], amortizedCost: ['prestamo', 'hipoteca'], financeLease: ['leasing'],
  capitalGrant: ['ayuda publica'], budget: ['plan anual', 'prevision'], variance: ['real contra presupuesto'], breakEven: ['umbral de rentabilidad', 'punto muerto'],
  costSheet: ['receta', 'coste del plato', 'food cost'], usali: ['departamentos del hotel'], adrRevpar: ['tarifa media', 'precio medio por noche', 'ocupacion'],
  investmentReserve: ['ric'], seasonalContract: ['temporada', 'fijo-discontinuo'], factoring: ['anticipo de facturas', 'ceder facturas'], foreignCurrency: ['divisa', 'dolares', 'tipo de cambio'],
}
