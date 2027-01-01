// BASE DOCUMENTAL (v0.39.0): las fuentes oficiales en las que se apoya cada regla del ERP.
// Cada fuente lleva quién la publica, el enlace oficial, el artículo o apartado que se usa y la fecha en que se comprobó
// (las normas cambian: una fuente sin revisar en más de un año se avisa). Se ven con el botón 📘 de cada pantalla.
// Desde la v1.21.0 (ADR 0131), dos datos más: «updated», la última actualización del texto oficial que se miró (solo en el BOE),
// y «tax», si la fuente es solo del IVA (VAT) o solo del IGIC. Sin «tax», vale en los dos territorios.
// Para los textos legales se usa el enlace ELI del BOE (identificador europeo de legislación, estable) al texto consolidado.
export const SOURCES = {
  aeat303: {
    issuer: 'AEAT', checked: '2027-01-01', tax: 'VAT',
    url: 'https://sede.agenciatributaria.gob.es/Sede/todas-gestiones/impuestos-tasas/iva/modelo-303-iva-autoliquidacion_/instrucciones-2026.html',
    es: { title: 'Modelo 303 · Instrucciones 2026', ref: 'Casillas 01 a 89, 108 a 124, 150 a 158 y 165 a 170' },
    en: { title: 'Form 303 · 2026 instructions', ref: 'Boxes 01 to 89, 108 to 124, 150 to 158 and 165 to 170' },
  },
  aeat390: {
    issuer: 'AEAT', checked: '2026-10-18', tax: 'VAT',
    url: 'https://sede.agenciatributaria.gob.es/static_files/Sede/Procedimiento_ayuda/G412/Instrucciones_modelo_390-2025.pdf',
    es: { title: 'Modelo 390 · Instrucciones (ejercicio 2025)', ref: 'Liquidación, resultado y volumen de operaciones' },
    en: { title: 'Form 390 · Instructions (2025)', ref: 'Return, result and turnover' },
  },
  aeat390manual: {
    issuer: 'AEAT', checked: '2026-10-18', tax: 'VAT',
    url: 'https://sede.agenciatributaria.gob.es/static_files/Sede/Biblioteca/Manual/Practicos/IVA/IVA_2025/Imagenes/Cap_9_390_resumen_anual_es_es.pdf',
    es: { title: 'Manual práctico de IVA 2025 · Capítulo 9: modelo 390', ref: 'Ejemplo resuelto: casillas por tipo' },
    en: { title: 'VAT practical guide 2025 · Chapter 9: form 390', ref: 'Worked example: boxes by rate' },
  },
  atc420: {
    issuer: 'ATC', checked: '2026-10-18', tax: 'IGIC',
    url: 'https://www3.gobiernodecanarias.org/tributos/atc/documents/65729/201004/Instrucciones_modelo_420.pdf/59fbc2b2-7aff-4a68-95ea-4984da563cfc?t=1742821063325',
    es: { title: 'Modelo 420 · Instrucciones', ref: 'Casillas 01 a 51' },
    en: { title: 'Form 420 · Instructions', ref: 'Boxes 01 to 51' },
  },
  atc425: {
    issuer: 'ATC', checked: '2026-10-18', tax: 'IGIC',
    url: 'https://www3.gobiernodecanarias.org/tributos/atc/documents/65729/204267/Instrucciones_modelo_425.pdf/cf497b3d-275e-0bb3-4ffc-67fc70b0ade0?t=1742821251705',
    es: { title: 'Modelo 425 · Instrucciones', ref: 'Casillas 01 a 134' },
    en: { title: 'Form 425 · Instructions', ref: 'Boxes 01 to 134' },
  },
  liva: {
    issuer: 'BOE', checked: '2027-01-01', updated: '2026-11-25', tax: 'VAT',
    url: 'https://www.boe.es/eli/es/l/1992/12/28/37/con',
    es: { title: 'Ley 37/1992, del Impuesto sobre el Valor Añadido', ref: 'Art. 108: bienes de inversión (desde 3.005,06 €)' },
    en: { title: 'Law 37/1992 on Value Added Tax', ref: 'Art. 108: capital goods (from €3,005.06)' },
  },
  ley20_1991: {
    issuer: 'BOE', checked: '2026-10-18', updated: '2022-12-24', tax: 'IGIC',
    url: 'https://www.boe.es/eli/es/l/1991/06/07/20/con',
    es: { title: 'Ley 20/1991, del Régimen Económico Fiscal de Canarias (IGIC)', ref: 'Art. 40: bienes de inversión (desde 500.000 pesetas = 3.005,06 €)' },
    en: { title: 'Law 20/1991, Canary Islands tax regime (IGIC)', ref: 'Art. 40: capital goods (from 500,000 pesetas = €3,005.06)' },
  },
  rd1065: {
    issuer: 'BOE', checked: '2026-10-19', updated: '2026-10-07',
    url: 'https://www.boe.es/eli/es/rd/2007/07/27/1065/con',
    es: { title: 'Real Decreto 1065/2007, de gestión e inspección tributaria', ref: 'Arts. 31 a 35: declaración anual de operaciones con terceros (modelo 347)' },
    en: { title: 'Royal Decree 1065/2007 on tax management', ref: 'Arts. 31 to 35: annual third-party return (form 347)' },
  },
  aeat347faq: {
    issuer: 'AEAT', checked: '2026-10-19',
    url: 'https://sede.agenciatributaria.gob.es/Sede/todas-gestiones/impuestos-tasas/declaraciones-informativas/modelo-347-decla_____racion-anual-operaciones-personas_/preguntas-frecuentes.html',
    es: { title: 'Modelo 347 · Preguntas frecuentes', ref: 'Rectificaciones e imputación por trimestres' },
    en: { title: 'Form 347 · FAQ', ref: 'Corrections and quarterly allocation' },
  },
  riva: {
    issuer: 'BOE', checked: '2027-01-01', updated: '2026-11-25', tax: 'VAT',
    url: 'https://www.boe.es/eli/es/rd/1992/12/29/1624/con',
    es: { title: 'Real Decreto 1624/1992, Reglamento del IVA', ref: 'Arts. 78 a 81: declaración recapitulativa de operaciones intracomunitarias (modelo 349)' },
    en: { title: 'Royal Decree 1624/1992, VAT Regulation', ref: 'Arts. 78 to 81: EC sales list (form 349)' },
  },
  // v0.40.0 · las de los supuestos prácticos
  pgc: {
    issuer: 'BOE', checked: '2026-10-19', updated: '2024-12-21',
    url: 'https://www.boe.es/eli/es/rd/2007/11/16/1514/con',
    es: { title: 'Real Decreto 1514/2007, Plan General de Contabilidad', ref: 'Marco conceptual (devengo), normas de registro y valoración y cuadro de cuentas' },
    en: { title: 'Royal Decree 1514/2007, Spanish chart of accounts (PGC)', ref: 'Conceptual framework (accrual), recognition and measurement rules and chart of accounts' },
  },
  // v0.60.0 · los modelos del Balance (ADR 0062)
  pgcmodelos: {
    issuer: 'BOE', checked: '2026-11-06', updated: '2024-12-21',
    url: 'https://www.boe.es/eli/es/rd/2007/11/16/1514/con',
    es: { title: 'Real Decreto 1514/2007, Plan General de Contabilidad', ref: 'Tercera parte: modelos normales y abreviados del balance' },
    en: { title: 'Royal Decree 1514/2007, Spanish chart of accounts (PGC)', ref: 'Part three: full and abridged balance sheet models' },
  },
  pgcpymes: {
    issuer: 'BOE', checked: '2026-11-06', updated: '2021-01-30',
    url: 'https://www.boe.es/eli/es/rd/2007/11/16/1515/con',
    es: { title: 'Real Decreto 1515/2007, Plan General de Contabilidad de Pequeñas y Medianas Empresas', ref: 'Tercera parte: modelo de balance de PYMES' },
    en: { title: 'Royal Decree 1515/2007, chart of accounts for small and medium-sized enterprises', ref: 'Part three: SME balance sheet model' },
  },
  lis: {
    issuer: 'BOE', checked: '2027-01-01', updated: '2026-11-21',
    url: 'https://www.boe.es/eli/es/l/2014/11/27/27/con',
    es: { title: 'Ley 27/2014, del Impuesto sobre Sociedades', ref: 'Arts. 10 a 15 (base imponible, amortizaciones, deterioros, provisiones y gastos no deducibles), 26 (bases negativas), 29 y DT 44.ª (tipos) y 101 y 104 (reducida dimensión)' },
    en: { title: 'Law 27/2014 on Corporate Income Tax', ref: 'Arts. 10 to 15 (taxable base, depreciation, impairments, provisions and non-deductible expenses), 26 (tax losses), 29 and DT 44.ª (rates) and 101 and 104 (reduced size)' },
  },
  lsc: {
    issuer: 'BOE', checked: '2027-01-01', updated: '2025-01-03',
    url: 'https://www.boe.es/eli/es/rdlg/2010/07/02/1/con',
    es: { title: 'Real Decreto Legislativo 1/2010, Ley de Sociedades de Capital', ref: 'Arts. 4 (capital mínimo; SL de menos de 3.000 €, Ley 18/2022), 78 y 79 (desembolso), 273, 274 y 277 (reparto, reserva legal y dividendo a cuenta), 295 a 304 (aumento) y 317 a 322 (reducción por pérdidas)' },
    en: { title: 'Royal Legislative Decree 1/2010, Spanish Companies Act (LSC)', ref: 'Arts. 4 (minimum capital; SL under €3,000, Law 18/2022), 78 and 79 (payment), 273, 274 and 277 (distribution, legal reserve and interim dividend), 295 to 304 (increase) and 317 to 322 (reduction for losses)' },
  },
  lirpf: {
    issuer: 'BOE', checked: '2027-01-01', updated: '2026-11-25',
    url: 'https://www.boe.es/eli/es/l/2006/11/28/35/con',
    es: { title: 'Ley 35/2006, del Impuesto sobre la Renta de las Personas Físicas', ref: 'Arts. 99 a 101: retenciones e ingresos a cuenta' },
    en: { title: 'Law 35/2006 on Personal Income Tax', ref: 'Arts. 99 to 101: withholdings and payments on account' },
  },
  rirpf: {
    issuer: 'BOE', checked: '2027-01-01', updated: '2026-11-25',
    url: 'https://www.boe.es/eli/es/rd/2007/03/30/439/con',
    es: { title: 'Real Decreto 439/2007, Reglamento del IRPF', ref: 'Arts. 80 a 101: retenciones del trabajo (art. 82) y de profesionales (art. 95, 15 %)' },
    en: { title: 'Royal Decree 439/2007, Personal Income Tax Regulation', ref: 'Arts. 80 to 101: payroll (art. 82) and professional (art. 95, 15 %) withholdings' },
  },
  lgss: {
    issuer: 'BOE', checked: '2027-01-01', updated: '2026-11-25',
    url: 'https://www.boe.es/eli/es/rdlg/2015/10/30/8/con',
    es: { title: 'Real Decreto Legislativo 8/2015, Ley General de la Seguridad Social', ref: 'Art. 147: base de cotización (con la prorrata de las pagas extra)' },
    en: { title: 'Royal Legislative Decree 8/2015, General Social Security Law', ref: 'Art. 147: contribution base (with prorated extra payments)' },
  },
  cotizacion2026: {
    issuer: 'BOE', checked: '2026-10-18',
    url: 'https://www.boe.es/diario_boe/txt.php?id=BOE-A-2026-7296',
    es: { title: 'Orden PJC/297/2026, de cotización a la Seguridad Social para 2026', ref: 'Tipos de cotización, base máxima (5.101,20 €) y cotización de solidaridad' },
    en: { title: 'Order PJC/297/2026 on Social Security contributions for 2026', ref: 'Contribution rates, maximum base (€5,101.20) and solidarity contribution' },
  },
  // v1.21.0 · las de los conceptos (ADR 0131)
  ccom: {
    issuer: 'BOE', checked: '2027-01-01', updated: '2023-05-09',
    url: 'https://www.boe.es/eli/es/rd/1885/08/22/(1)/con',
    es: { title: 'Código de Comercio', ref: 'Arts. 25 a 28 (libros de contabilidad) y 34 a 36 (cuentas anuales)' },
    en: { title: 'Spanish Commercial Code', ref: 'Arts. 25 to 28 (accounting books) and 34 to 36 (annual accounts)' },
  },
  // v1.21.1 (ADR 0132): sustituye a los arts. 50 a 61 de la Ley 4/2012, derogados desde el 21-10-2025. La página de esa ley en el BOE no lo avisa
  dl1_2025: {
    issuer: 'BOE', checked: '2027-01-01', updated: '2026-04-07', tax: 'IGIC',
    url: 'https://www.boe.es/buscar/act.php?id=BOC-j-2025-90249',
    es: { title: 'Decreto Legislativo 1/2025 de Canarias, texto refundido de los tributos propios y del REF', ref: 'Arts. 32 a 41: tipos de gravamen del IGIC' },
    en: { title: 'Legislative Decree 1/2025 of the Canary Islands, consolidated text on its own taxes and the REF', ref: 'Arts. 32 to 41: IGIC rates' },
  },
  rd1619: {
    issuer: 'BOE', checked: '2027-01-01', updated: '2026-03-31',
    url: 'https://www.boe.es/buscar/act.php?id=BOE-A-2012-14696',
    es: { title: 'Real Decreto 1619/2012, Reglamento de facturación', ref: 'Arts. 6 (contenido de la factura) y 15 (rectificativas). Vale también en el IGIC (disposición adicional 2.ª)' },
    en: { title: 'Royal Decree 1619/2012, Invoicing Regulation', ref: 'Arts. 6 (invoice contents) and 15 (corrective invoices). It also applies to IGIC (additional provision 2)' },
  },
  ley19_1994: {
    issuer: 'BOE', checked: '2027-01-01', updated: '2025-07-29',
    url: 'https://www.boe.es/eli/es/l/1994/07/06/19/con',
    es: { title: 'Ley 19/1994, de modificación del Régimen Económico y Fiscal de Canarias', ref: 'Art. 27: Reserva para inversiones en Canarias' },
    en: { title: 'Law 19/1994 amending the Canary Islands economic and tax regime', ref: 'Art. 27: Canary Islands investment reserve' },
  },
  et: {
    issuer: 'BOE', checked: '2027-01-01', updated: '2026-11-25',
    url: 'https://www.boe.es/eli/es/rdlg/2015/10/23/2/con',
    es: { title: 'Real Decreto Legislativo 2/2015, Estatuto de los Trabajadores', ref: 'Art. 16: contrato fijo-discontinuo' },
    en: { title: 'Royal Legislative Decree 2/2015, Workers\' Statute', ref: 'Art. 16: permanent seasonal contract' },
  },
}

// Las fuentes que valen en el territorio de la empresa: en Canarias, las del IGIC; fuera, las del IVA. Sin territorio, todas.
export function sourcesFor(ids, territory) {
  const tax = territory === 'canary_islands' ? 'IGIC' : 'VAT'
  return (ids ?? []).filter((id) => SOURCES[id] && (!territory || !SOURCES[id].tax || SOURCES[id].tax === tax))
}

// Fuentes de cada modelo (las que salen en su botón 📘)
export const FORM_SOURCES = {
  303: ['aeat303', 'liva'], 390: ['aeat390', 'aeat390manual', 'liva'],
  420: ['atc420', 'ley20_1991'], 425: ['atc425', 'ley20_1991'],
  347: ['rd1065', 'aeat347faq'], 349: ['riva'],
}

// ¿Hay que revisarla? (más de un año desde la última comprobación)
export function isStale(source, today) {
  const d = new Date(`${source.checked}T00:00:00Z`)
  d.setUTCFullYear(d.getUTCFullYear() + 1)
  return d.toISOString().slice(0, 10) < today
}
