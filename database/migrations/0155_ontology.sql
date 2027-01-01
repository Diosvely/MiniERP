-- =====================================================================
-- 0155 · v1.21.0 · LA ONTOLOGÍA, COMPLETA: cada concepto con su norma (ADR 0131)
-- ---------------------------------------------------------------------
-- 44 de los 70 conceptos y 20 de las 25 comprobaciones no llegaban a ninguna norma.
--   1. erp.sources: 4 fuentes nuevas (23) y dos datos más: el impuesto (VAT, IGIC o los dos) y la última actualización oficial que se miró.
--   2. erp.concepts: 12 conceptos nuevos (82), otras palabras para buscarlos y dos marcas: sin norma y pendiente de validar.
--   3. erp.concept_sources: qué norma y qué artículo hay detrás de cada concepto.
--   4. erp.audit_checks: 14 comprobaciones con fuente; las otras 6 son controles internos. erp.operations: otras palabras.
--   5. erp.concept_norms: las normas de un concepto, solo las del territorio de la empresa.
-- Lopi no cambia: erp.chat_tool no lee nada de esto. Va después de la 0154. Pruebas: fase 137. Re-ejecutable.
-- Las filas salen de frontend/src (sources.js, glossary.js y ontology.js): los tests de la web vigilan que coincidan.
-- =====================================================================

-- ---------- 1. Fuentes ----------
alter table erp.sources add column if not exists tax text check (tax in ('VAT', 'IGIC'));
alter table erp.sources add column if not exists official_update date;
comment on column erp.sources.tax is 'VAT or IGIC when the source only applies to that tax; null = both territories';
comment on column erp.sources.official_update is 'Last update of the official consolidated text seen when it was checked (BOE only)';

insert into erp.sources (key, issuer, url, checked, title, ref, title_en, ref_en, tax, official_update) values
('aeat303', 'AEAT', 'https://sede.agenciatributaria.gob.es/Sede/todas-gestiones/impuestos-tasas/iva/modelo-303-iva-autoliquidacion_/instrucciones-2026.html', '2026-10-18', 'Modelo 303 · Instrucciones 2026', 'Casillas 01 a 89 y 108 a 124', 'Form 303 · 2026 instructions', 'Boxes 01 to 89 and 108 to 124', 'VAT', null),
('aeat390', 'AEAT', 'https://sede.agenciatributaria.gob.es/static_files/Sede/Procedimiento_ayuda/G412/Instrucciones_modelo_390-2025.pdf', '2026-10-18', 'Modelo 390 · Instrucciones (ejercicio 2025)', 'Liquidación, resultado y volumen de operaciones', 'Form 390 · Instructions (2025)', 'Return, result and turnover', 'VAT', null),
('aeat390manual', 'AEAT', 'https://sede.agenciatributaria.gob.es/static_files/Sede/Biblioteca/Manual/Practicos/IVA/IVA_2025/Imagenes/Cap_9_390_resumen_anual_es_es.pdf', '2026-10-18', 'Manual práctico de IVA 2025 · Capítulo 9: modelo 390', 'Ejemplo resuelto: casillas por tipo', 'VAT practical guide 2025 · Chapter 9: form 390', 'Worked example: boxes by rate', 'VAT', null),
('atc420', 'ATC', 'https://www3.gobiernodecanarias.org/tributos/atc/documents/65729/201004/Instrucciones_modelo_420.pdf/59fbc2b2-7aff-4a68-95ea-4984da563cfc?t=1742821063325', '2026-10-18', 'Modelo 420 · Instrucciones', 'Casillas 01 a 51', 'Form 420 · Instructions', 'Boxes 01 to 51', 'IGIC', null),
('atc425', 'ATC', 'https://www3.gobiernodecanarias.org/tributos/atc/documents/65729/204267/Instrucciones_modelo_425.pdf/cf497b3d-275e-0bb3-4ffc-67fc70b0ade0?t=1742821251705', '2026-10-18', 'Modelo 425 · Instrucciones', 'Casillas 01 a 134', 'Form 425 · Instructions', 'Boxes 01 to 134', 'IGIC', null),
('liva', 'BOE', 'https://www.boe.es/eli/es/l/1992/12/28/37/con', '2027-01-01', 'Ley 37/1992, del Impuesto sobre el Valor Añadido', 'Art. 108: bienes de inversión (desde 3.005,06 €)', 'Law 37/1992 on Value Added Tax', 'Art. 108: capital goods (from €3,005.06)', 'VAT', '2026-11-25'),
('ley20_1991', 'BOE', 'https://www.boe.es/eli/es/l/1991/06/07/20/con', '2026-10-18', 'Ley 20/1991, del Régimen Económico Fiscal de Canarias (IGIC)', 'Art. 40: bienes de inversión (desde 500.000 pesetas = 3.005,06 €)', 'Law 20/1991, Canary Islands tax regime (IGIC)', 'Art. 40: capital goods (from 500,000 pesetas = €3,005.06)', 'IGIC', '2022-12-24'),
('rd1065', 'BOE', 'https://www.boe.es/eli/es/rd/2007/07/27/1065/con', '2026-10-19', 'Real Decreto 1065/2007, de gestión e inspección tributaria', 'Arts. 31 a 35: declaración anual de operaciones con terceros (modelo 347)', 'Royal Decree 1065/2007 on tax management', 'Arts. 31 to 35: annual third-party return (form 347)', null, '2026-10-07'),
('aeat347faq', 'AEAT', 'https://sede.agenciatributaria.gob.es/Sede/todas-gestiones/impuestos-tasas/declaraciones-informativas/modelo-347-decla_____racion-anual-operaciones-personas_/preguntas-frecuentes.html', '2026-10-19', 'Modelo 347 · Preguntas frecuentes', 'Rectificaciones e imputación por trimestres', 'Form 347 · FAQ', 'Corrections and quarterly allocation', null, null),
('riva', 'BOE', 'https://www.boe.es/eli/es/rd/1992/12/29/1624/con', '2027-01-01', 'Real Decreto 1624/1992, Reglamento del IVA', 'Arts. 78 a 81: declaración recapitulativa de operaciones intracomunitarias (modelo 349)', 'Royal Decree 1624/1992, VAT Regulation', 'Arts. 78 to 81: EC sales list (form 349)', 'VAT', '2026-11-25'),
('pgc', 'BOE', 'https://www.boe.es/eli/es/rd/2007/11/16/1514/con', '2026-10-19', 'Real Decreto 1514/2007, Plan General de Contabilidad', 'Marco conceptual (devengo), normas de registro y valoración y cuadro de cuentas', 'Royal Decree 1514/2007, Spanish chart of accounts (PGC)', 'Conceptual framework (accrual), recognition and measurement rules and chart of accounts', null, '2024-12-21'),
('pgcmodelos', 'BOE', 'https://www.boe.es/eli/es/rd/2007/11/16/1514/con', '2026-11-06', 'Real Decreto 1514/2007, Plan General de Contabilidad', 'Tercera parte: modelos normales y abreviados del balance', 'Royal Decree 1514/2007, Spanish chart of accounts (PGC)', 'Part three: full and abridged balance sheet models', null, '2024-12-21'),
('pgcpymes', 'BOE', 'https://www.boe.es/eli/es/rd/2007/11/16/1515/con', '2026-11-06', 'Real Decreto 1515/2007, Plan General de Contabilidad de Pequeñas y Medianas Empresas', 'Tercera parte: modelo de balance de PYMES', 'Royal Decree 1515/2007, chart of accounts for small and medium-sized enterprises', 'Part three: SME balance sheet model', null, '2021-01-30'),
('lis', 'BOE', 'https://www.boe.es/eli/es/l/2014/11/27/27/con', '2027-01-01', 'Ley 27/2014, del Impuesto sobre Sociedades', 'Arts. 10 a 15 (base imponible, amortizaciones, deterioros, provisiones y gastos no deducibles), 26 (bases negativas), 29 y DT 44.ª (tipos) y 101 y 104 (reducida dimensión)', 'Law 27/2014 on Corporate Income Tax', 'Arts. 10 to 15 (taxable base, depreciation, impairments, provisions and non-deductible expenses), 26 (tax losses), 29 and DT 44.ª (rates) and 101 and 104 (reduced size)', null, '2026-11-21'),
('lsc', 'BOE', 'https://www.boe.es/eli/es/rdlg/2010/07/02/1/con', '2026-10-21', 'Real Decreto Legislativo 1/2010, Ley de Sociedades de Capital', 'Arts. 4 (capital mínimo; SL de menos de 3.000 €, Ley 18/2022), 78 y 79 (desembolso), 273, 274 y 277 (reparto, reserva legal y dividendo a cuenta), 295 a 304 (aumento) y 317 a 322 (reducción por pérdidas)', 'Royal Legislative Decree 1/2010, Spanish Companies Act (LSC)', 'Arts. 4 (minimum capital; SL under €3,000, Law 18/2022), 78 and 79 (payment), 273, 274 and 277 (distribution, legal reserve and interim dividend), 295 to 304 (increase) and 317 to 322 (reduction for losses)', null, '2025-01-03'),
('lirpf', 'BOE', 'https://www.boe.es/eli/es/l/2006/11/28/35/con', '2027-01-01', 'Ley 35/2006, del Impuesto sobre la Renta de las Personas Físicas', 'Arts. 99 a 101: retenciones e ingresos a cuenta', 'Law 35/2006 on Personal Income Tax', 'Arts. 99 to 101: withholdings and payments on account', null, '2026-11-25'),
('rirpf', 'BOE', 'https://www.boe.es/eli/es/rd/2007/03/30/439/con', '2027-01-01', 'Real Decreto 439/2007, Reglamento del IRPF', 'Arts. 80 a 101: retenciones del trabajo (art. 82) y de profesionales (art. 95, 15 %)', 'Royal Decree 439/2007, Personal Income Tax Regulation', 'Arts. 80 to 101: payroll (art. 82) and professional (art. 95, 15 %) withholdings', null, '2026-11-25'),
('lgss', 'BOE', 'https://www.boe.es/eli/es/rdlg/2015/10/30/8/con', '2027-01-01', 'Real Decreto Legislativo 8/2015, Ley General de la Seguridad Social', 'Art. 147: base de cotización (con la prorrata de las pagas extra)', 'Royal Legislative Decree 8/2015, General Social Security Law', 'Art. 147: contribution base (with prorated extra payments)', null, '2026-11-25'),
('cotizacion2026', 'BOE', 'https://www.boe.es/diario_boe/txt.php?id=BOE-A-2026-7296', '2026-10-18', 'Orden PJC/297/2026, de cotización a la Seguridad Social para 2026', 'Tipos de cotización, base máxima (5.101,20 €) y cotización de solidaridad', 'Order PJC/297/2026 on Social Security contributions for 2026', 'Contribution rates, maximum base (€5,101.20) and solidarity contribution', null, null),
('ccom', 'BOE', 'https://www.boe.es/eli/es/rd/1885/08/22/(1)/con', '2027-01-01', 'Código de Comercio', 'Arts. 25 a 28 (libros de contabilidad) y 34 a 36 (cuentas anuales)', 'Spanish Commercial Code', 'Arts. 25 to 28 (accounting books) and 34 to 36 (annual accounts)', null, '2023-05-09'),
('ley4_2012', 'BOE', 'https://www.boe.es/eli/es-cn/l/2012/06/25/4/con', '2027-01-01', 'Ley 4/2012 de Canarias, de medidas administrativas y fiscales', 'Arts. 51 a 61: tipos de gravamen del IGIC', 'Law 4/2012 of the Canary Islands on administrative and tax measures', 'Arts. 51 to 61: IGIC rates', 'IGIC', '2024-12-30'),
('ley19_1994', 'BOE', 'https://www.boe.es/eli/es/l/1994/07/06/19/con', '2027-01-01', 'Ley 19/1994, de modificación del Régimen Económico y Fiscal de Canarias', 'Art. 27: Reserva para inversiones en Canarias', 'Law 19/1994 amending the Canary Islands economic and tax regime', 'Art. 27: Canary Islands investment reserve', null, '2025-07-29'),
('et', 'BOE', 'https://www.boe.es/eli/es/rdlg/2015/10/23/2/con', '2027-01-01', 'Real Decreto Legislativo 2/2015, Estatuto de los Trabajadores', 'Art. 16: contrato fijo-discontinuo', 'Royal Legislative Decree 2/2015, Workers'' Statute', 'Art. 16: permanent seasonal contract', null, '2026-11-25')
on conflict (key) do update set issuer = excluded.issuer, url = excluded.url, checked = excluded.checked, title = excluded.title, ref = excluded.ref, title_en = excluded.title_en, ref_en = excluded.ref_en, tax = excluded.tax, official_update = excluded.official_update;

-- ---------- 2. Conceptos ----------
alter table erp.concepts add column if not exists aliases text[] not null default '{}';
alter table erp.concepts add column if not exists no_norm boolean not null default false;
alter table erp.concepts add column if not exists pending boolean not null default false;
comment on column erp.concepts.aliases is 'Other words people use for it (lower case, no accents)';
comment on column erp.concepts.no_norm is 'Accounting or management technique, industry standard or specific to this ERP: no law defines it';
comment on column erp.concepts.pending is 'Text not validated yet';

insert into erp.concepts (key, sort, term, definition, example, term_en, definition_en, example_en, bc, sap, pgc) values
('ebitda', 710, 'EBITDA', 'Resultado de explotación antes de restar las amortizaciones. Da una idea de lo que genera el negocio, pero no es caja.', null, 'EBITDA', 'Operating profit before deducting depreciation and amortisation. It gives an idea of what the business generates, but it is not cash.', null, 'Not standard: account schedules', 'Not standard: financial statement version', '{}'),
('margin', 720, 'Margen', 'Lo que queda de una venta al restar su coste, en euros o en porcentaje de la venta.', null, 'Margin', 'What is left of a sale after deducting its cost, in euros or as a percentage of the sale.', null, 'Profit', 'Contribution margin', '{}'),
('budget', 730, 'Presupuesto', 'El plan del año puesto en cifras: cuánto se espera vender, gastar y ganar.', null, 'Budget', 'The plan for the year in figures: how much you expect to sell, spend and earn.', null, 'G/L Budget', 'Plan version', '{}'),
('variance', 740, 'Desviación', 'La diferencia entre lo real y lo presupuestado. Puede venir de la cantidad o del precio.', null, 'Variance', 'The difference between actual and budget. It can come from the quantity or from the price.', null, 'Balance/Budget', 'Plan/actual variance', '{}'),
('breakEven', 750, 'Punto de equilibrio', 'Las ventas con las que ni se gana ni se pierde: costes fijos entre el margen de contribución en porcentaje.', null, 'Break-even point', 'The sales at which you neither earn nor lose money: fixed costs divided by the contribution margin as a percentage.', null, 'Not standard: account schedules', 'Not standard: profitability report', '{}'),
('costSheet', 760, 'Escandallo', 'La receta con precios: cantidad, precio y aprovechamiento de cada ingrediente. Dice cuánto debería costar un plato o un servicio.', null, 'Cost sheet (recipe costing)', 'The recipe with prices: quantity, price and yield of each ingredient. It tells you how much a dish or a service should cost.', null, 'Production BOM', 'Bill of material and cost estimate', '{}'),
('usali', 770, 'USALI', 'Formato del sector hotelero para presentar los resultados por departamentos y comparar hoteles.', null, 'USALI', 'The hotel industry format for presenting results by department and comparing hotels.', null, 'Not standard: account schedules', 'Not standard: financial statement version', '{}'),
('adrRevpar', 780, 'ADR y RevPAR', 'ADR: ingresos de habitaciones entre noches vendidas. RevPAR: los mismos ingresos entre noches disponibles.', null, 'ADR and RevPAR', 'ADR: room revenue divided by nights sold. RevPAR: the same revenue divided by nights available.', null, 'Not standard: hotel system', 'Not standard: hotel system', '{}'),
('investmentReserve', 790, 'Reserva para inversiones en Canarias (RIC)', 'Beneficio que la empresa reserva para invertir en Canarias y que reduce la base imponible del impuesto, con condiciones y plazos.', null, 'Canary Islands investment reserve (RIC)', 'Profit the company sets aside to invest in the Canary Islands, which reduces the corporate tax base, subject to conditions and deadlines.', null, 'Not standard: equity account', 'Not standard: equity account', '{}'),
('seasonalContract', 800, 'Fijo discontinuo', 'Contrato indefinido para trabajos de temporada: se trabaja y se cobra en los periodos de actividad.', null, 'Permanent seasonal contract', 'An open-ended contract for seasonal work: the employee works and is paid in the periods of activity.', null, 'Not standard: payroll', 'Payroll: employee subgroup', '{}'),
('factoring', 810, 'Factoring', 'Ceder las facturas de clientes a una entidad para cobrarlas antes. Según quién asuma el impago, salen o no del balance.', null, 'Factoring', 'Transferring customer invoices to a financial institution to collect them earlier. Depending on who bears the risk of non-payment, they leave the balance sheet or not.', null, 'Not standard: receivables add-on', 'Sale of receivables', '{432,5209}'),
('foreignCurrency', 820, 'Moneda extranjera', 'Una operación en otra moneda se registra al cambio de su fecha. Al cierre, lo que queda por cobrar o pagar se ajusta al cambio de ese día.', null, 'Foreign currency', 'A transaction in another currency is recorded at the exchange rate of its date. At year end, what is still to be collected or paid is adjusted to that day''s rate.', null, 'Currency exchange rates', 'Foreign currency valuation', '{668,768}')
on conflict (key) do update set sort = excluded.sort, term = excluded.term, definition = excluded.definition, example = excluded.example, term_en = excluded.term_en, definition_en = excluded.definition_en, example_en = excluded.example_en, bc = excluded.bc, sap = excluded.sap, pgc = excluded.pgc;

update erp.concepts set no_norm = key in ('debit', 'credit', 'doubleEntry', 'draft', 'posting', 'reversal', 'subaccount', 'partner', 'ledger', 'inverseBalance', 'ratio', 'workingCapital', 'aging', 'controlledAccount', 'controlMode', 'auditCheck', 'exercise', 'operationCatalog', 'ebitda', 'margin', 'budget', 'variance', 'breakEven', 'costSheet', 'usali', 'adrRevpar')
where key is not null;
update erp.concepts set pending = key in ('ebitda', 'margin', 'budget', 'variance', 'breakEven', 'costSheet', 'usali', 'adrRevpar', 'investmentReserve', 'seasonalContract', 'factoring', 'foreignCurrency')
where key is not null;
update erp.concepts c set aliases = a.aliases from (values
('entry', '{"apunte","asiento contable"}'::text[]),
('closing', '{"cierre de ano","cerrar el ano","year end"}'::text[]),
('pyg', '{"cuenta de resultados","beneficio","perdidas"}'::text[]),
('balance', '{"activo y pasivo"}'::text[]),
('cashflow', '{"tesoreria","cash flow","caja"}'::text[]),
('equity', '{"fondos propios"}'::text[]),
('workingCapital', '{"capital circulante"}'::text[]),
('withholding', '{"retencion","irpf","abogado","notario","asesor","modelo 111"}'::text[]),
('creditMemo', '{"abono","devolucion","nota de credito"}'::text[]),
('openItem', '{"factura pendiente","sin pagar"}'::text[]),
('badDebt', '{"impago","moroso","insolvencia"}'::text[]),
('payroll', '{"sueldo","salario"}'::text[]),
('socialSecurity', '{"seguros sociales","cotizacion"}'::text[]),
('taxForm', '{"modelo 303","modelo 420","hacienda"}'::text[]),
('thirdPartyReturn', '{"347"}'::text[]),
('currentTax', '{"impuesto sobre sociedades","modelo 200"}'::text[]),
('amortizedCost', '{"prestamo","hipoteca"}'::text[]),
('financeLease', '{"leasing"}'::text[]),
('capitalGrant', '{"ayuda publica"}'::text[]),
('budget', '{"plan anual","prevision"}'::text[]),
('variance', '{"real contra presupuesto"}'::text[]),
('breakEven', '{"umbral de rentabilidad","punto muerto"}'::text[]),
('costSheet', '{"receta","coste del plato","food cost"}'::text[]),
('usali', '{"departamentos del hotel"}'::text[]),
('adrRevpar', '{"tarifa media","precio medio por noche","ocupacion"}'::text[]),
('investmentReserve', '{"ric"}'::text[]),
('seasonalContract', '{"temporada","fijo-discontinuo"}'::text[]),
('factoring', '{"anticipo de facturas","ceder facturas"}'::text[]),
('foreignCurrency', '{"divisa","dolares","tipo de cambio"}'::text[])
) a(key, aliases) where c.key = a.key;

-- ---------- 3. La norma de cada concepto ----------
-- ref vacía: el concepto llega a la norma por sus operaciones o comprobaciones, y vale la referencia general de la fuente.
create table if not exists erp.concept_sources (
  concept  text not null references erp.concepts(key) on delete cascade,
  sort     int  not null,
  source   text not null references erp.sources(key),
  ref      text,
  ref_en   text,
  primary key (concept, source),
  check ((ref is null) = (ref_en is null))
);
create index if not exists concept_sources_source on erp.concept_sources (source);
comment on table erp.concept_sources is 'Which official source, and which article, is behind each accounting concept (ADR 0131)';
alter table erp.concept_sources enable row level security;
drop policy if exists read on erp.concept_sources;
create policy read on erp.concept_sources for select to authenticated using (true);
revoke all on erp.concept_sources from anon, public, authenticated;
grant select on erp.concept_sources to authenticated;

delete from erp.concept_sources where concept is not null;
insert into erp.concept_sources (concept, sort, source, ref, ref_en) values
('entry', 1, 'pgc', null, null),
('chart', 1, 'pgc', 'Real Decreto 1514/2007: el plan general', 'Royal Decree 1514/2007: the general chart'),
('chart', 2, 'pgcpymes', 'Real Decreto 1515/2007: el plan de PYMES', 'Royal Decree 1515/2007: the SME chart'),
('fiscalYear', 1, 'lsc', 'Art. 26: el ejercicio social', 'Art. 26: the financial year'),
('closing', 1, 'pgc', null, null),
('journal', 1, 'ccom', 'Arts. 25 y 28.2: el libro Diario', 'Arts. 25 and 28.2: the journal'),
('trialBalance', 1, 'ccom', 'Art. 28.1: balances de comprobación, al menos cada trimestre', 'Art. 28.1: trial balances, at least quarterly'),
('balance', 1, 'ccom', 'Arts. 34 y 35: cuentas anuales y balance', 'Arts. 34 and 35: annual accounts and balance sheet'),
('balance', 2, 'pgcmodelos', 'PGC, tercera parte, 6.ª: balance', 'PGC, part three, 6.ª: balance sheet'),
('pyg', 1, 'ccom', 'Art. 34: cuentas anuales', 'Art. 34: annual accounts'),
('pyg', 2, 'pgcmodelos', 'PGC, tercera parte, 7.ª: cuenta de pérdidas y ganancias', 'PGC, part three, 7.ª: income statement'),
('equity', 1, 'ccom', 'Art. 36: los elementos de las cuentas anuales', 'Art. 36: the elements of the annual accounts'),
('cashflow', 1, 'ccom', 'Art. 34: cuentas anuales', 'Art. 34: annual accounts'),
('cashflow', 2, 'pgcmodelos', 'PGC, tercera parte, 9.ª: estado de flujos de efectivo', 'PGC, part three, 9.ª: statement of cash flows'),
('depreciation', 1, 'pgc', null, null),
('depreciation', 2, 'lis', null, null),
('vat', 1, 'liva', 'Arts. 4, 90 y 91: hecho imponible y tipos', 'Arts. 4, 90 and 91: taxable event and rates'),
('igic', 1, 'ley20_1991', 'Arts. 2 y 4: naturaleza y hecho imponible', 'Arts. 2 and 4: nature and taxable event'),
('igic', 2, 'ley4_2012', 'Arts. 51 a 61: tipos de gravamen', 'Arts. 51 to 61: rates'),
('inputTax', 1, 'aeat303', null, null),
('inputTax', 2, 'atc420', null, null),
('outputTax', 1, 'aeat303', null, null),
('outputTax', 2, 'atc420', null, null),
('taxBase', 1, 'liva', 'Art. 78: base imponible', 'Art. 78: taxable amount'),
('taxBase', 2, 'ley20_1991', 'Art. 22: base imponible', 'Art. 22: taxable amount'),
('invoice', 1, 'liva', 'Art. 164: obligación de facturar', 'Art. 164: duty to issue invoices'),
('invoice', 2, 'pgc', null, null),
('creditMemo', 1, 'liva', 'Art. 80: modificación de la base imponible', 'Art. 80: adjusting the taxable amount'),
('creditMemo', 2, 'pgc', null, null),
('settlement', 1, 'aeat303', null, null),
('settlement', 2, 'atc420', null, null),
('prorata', 1, 'liva', 'Arts. 102 a 104: regla de prorrata', 'Arts. 102 to 104: pro rata rule'),
('prorata', 2, 'ley20_1991', 'Arts. 35 a 39: regla de prorrata', 'Arts. 35 to 39: pro rata rule'),
('reverseCharge', 1, 'liva', 'Art. 84.Uno.2.º: el destinatario como sujeto pasivo', 'Art. 84.Uno.2.º: the customer as the taxable person'),
('reverseCharge', 2, 'ley20_1991', 'Art. 19.1.2.º: el destinatario como sujeto pasivo', 'Art. 19.1.2.º: the customer as the taxable person'),
('surcharge', 1, 'liva', 'Arts. 148, 154 y 156: recargo de equivalencia', 'Arts. 148, 154 and 156: equivalence surcharge'),
('withholding', 1, 'lirpf', null, null),
('withholding', 2, 'rirpf', null, null),
('openItem', 1, 'pgc', null, null),
('fixedAsset', 1, 'pgc', null, null),
('fixedAsset', 2, 'liva', null, null),
('netBookValue', 1, 'pgc', 'PGC, marco conceptual, 6.º, 9: valor contable o en libros', 'PGC, conceptual framework, 6.º, 9: carrying amount'),
('deferral', 1, 'pgc', null, null),
('badDebt', 1, 'pgc', null, null),
('badDebt', 2, 'lis', null, null),
('provision', 1, 'pgc', null, null),
('provision', 2, 'lis', null, null),
('assetImpairment', 1, 'pgc', 'PGC, norma de valoración 2.ª: inmovilizado material', 'PGC, measurement rule 2.ª: property, plant and equipment'),
('inventoryChange', 1, 'pgc', null, null),
('accrual', 1, 'pgc', 'PGC, marco conceptual, 3.º, 2: devengo', 'PGC, conceptual framework, 3.º, 2: accrual'),
('payroll', 1, 'lgss', null, null),
('payroll', 2, 'cotizacion2026', null, null),
('payroll', 3, 'rirpf', null, null),
('socialSecurity', 1, 'lgss', 'Arts. 141 y 147: obligados y base de cotización', 'Arts. 141 and 147: who must contribute and the contribution base'),
('socialSecurity', 2, 'cotizacion2026', 'Tipos y bases de cotización de 2026', '2026 contribution rates and bases'),
('taxForm', 1, 'aeat303', null, null),
('taxForm', 2, 'atc420', null, null),
('thirdPartyReturn', 1, 'rd1065', null, null),
('thirdPartyReturn', 2, 'aeat347faq', null, null),
('taxableBase', 1, 'lis', 'Art. 10: la base imponible', 'Art. 10: the taxable base'),
('temporaryDifference', 1, 'pgc', 'PGC, norma de valoración 13.ª: impuestos sobre beneficios', 'PGC, measurement rule 13.ª: income taxes'),
('currentTax', 1, 'lis', null, null),
('currentTax', 2, 'pgc', null, null),
('deferredTax', 1, 'pgc', 'PGC, norma de valoración 13.ª: impuestos sobre beneficios', 'PGC, measurement rule 13.ª: income taxes'),
('legalReserve', 1, 'lsc', null, null),
('legalReserve', 2, 'pgc', null, null),
('interimDividend', 1, 'lsc', 'Art. 277: cantidades a cuenta de dividendos', 'Art. 277: interim dividends'),
('sharePremium', 1, 'lsc', 'Art. 298: aumento con prima', 'Art. 298: capital increase with a premium'),
('uncalledCapital', 1, 'lsc', null, null),
('uncalledCapital', 2, 'pgc', null, null),
('amortizedCost', 1, 'pgc', null, null),
('effectiveRate', 1, 'pgc', 'PGC, marco conceptual, 6.º: coste amortizado y tipo de interés efectivo', 'PGC, conceptual framework, 6.º: amortised cost and effective interest rate'),
('financeLease', 1, 'pgc', null, null),
('debtMaturity', 1, 'pgcmodelos', 'PGC, tercera parte, 6.ª, 1: qué es corriente y qué no', 'PGC, part three, 6.ª, 1: what is current and what is not'),
('capitalGrant', 1, 'pgc', null, null),
('refundableGrant', 1, 'pgc', 'PGC, norma de valoración 18.ª: subvenciones, donaciones y legados', 'PGC, measurement rule 18.ª: grants, donations and legacies'),
('groupsEightNine', 1, 'pgc', 'PGC, norma de valoración 18.ª: subvenciones, donaciones y legados', 'PGC, measurement rule 18.ª: grants, donations and legacies'),
('groupsEightNine', 2, 'pgcmodelos', 'PGC, tercera parte, 8.ª: ingresos y gastos reconocidos', 'PGC, part three, 8.ª: recognised income and expense'),
('equityStatement', 1, 'ccom', 'Art. 34: cuentas anuales', 'Art. 34: annual accounts'),
('equityStatement', 2, 'pgcmodelos', 'PGC, tercera parte, 8.ª: estado de cambios en el patrimonio neto', 'PGC, part three, 8.ª: statement of changes in equity'),
('investmentReserve', 1, 'ley19_1994', 'Art. 27: Reserva para inversiones en Canarias', 'Art. 27: Canary Islands investment reserve'),
('seasonalContract', 1, 'et', 'Art. 16: contrato fijo-discontinuo', 'Art. 16: permanent seasonal contract'),
('factoring', 1, 'pgc', 'PGC, norma de valoración 9.ª: instrumentos financieros', 'PGC, measurement rule 9.ª: financial instruments'),
('foreignCurrency', 1, 'pgc', 'PGC, norma de valoración 11.ª: moneda extranjera', 'PGC, measurement rule 11.ª: foreign currency');

-- ---------- 4. Comprobaciones y operaciones ----------
alter table erp.audit_checks add column if not exists no_norm boolean not null default false;
comment on column erp.audit_checks.no_norm is 'Internal control: no law requires it';
update erp.audit_checks a set sources = v.sources from (values
('withholdings', '{lirpf,rirpf}'::text[]),
('assets_ledger', '{pgc}'), ('assets_pending', '{pgc}'), ('adjustments_ledger', '{pgc}'), ('accruals_unreversed', '{pgc}'), ('impairments_collected', '{pgc}'),
('provisions_ledger', '{pgc}'), ('provisions_review', '{pgc}'), ('inventory_ledger', '{pgc}'), ('financing_ledger', '{pgc}'), ('grants_ledger', '{pgc}'),
('payroll_ledger', '{lgss}'),
('tax_territory', '{liva,ley20_1991}'),      -- IVA en la Península y Baleares, IGIC en Canarias
('advances_ledger', '{liva,ley20_1991}')     -- el anticipo devenga el impuesto al cobrarlo: arts. 75.Dos LIVA y 18.Dos de la Ley 20/1991
) v(code, sources) where a.code = v.code;
update erp.audit_checks set no_norm = code in ('partners', 'anomalies', 'bank_reconciliation', 'bills_overdue', 'controlled', 'sources_review') where code is not null;

alter table erp.operations add column if not exists aliases text[] not null default '{}';
comment on column erp.operations.aliases is 'Other words people use for it (lower case, no accents)';
update erp.operations o set aliases = a.aliases from (values
('professional_invoice', '{abogado,notario,asesor,gestoria,arquitecto,retencion}'::text[]),
('purchase_invoice', '{"factura de compra",gasto,proveedor}'), ('sale_invoice', '{"factura de venta",ingreso,cliente}'), ('credit_memo', '{abono,devolucion,descuento}'),
('asset_purchase', '{maquina,ordenador,mobiliario,vehiculo}'), ('collection', '{cobrar}'), ('payment', '{pagar}'), ('depreciation', '{amortizar}'),
('accrual', '{"seguro anual","gasto anticipado"}'), ('bad_debt', '{impago,moroso}'), ('payroll', '{sueldo,salario}'),
('tax_settlement', '{"modelo 303","modelo 420",hacienda}'), ('corporate_tax', '{"modelo 200",sociedades}'), ('profit_distribution', '{dividendo}'),
('loan', '{prestamo,hipoteca}'), ('finance_lease', '{leasing}'), ('capital_grant', '{"ayuda publica"}')
) a(key, aliases) where o.key = a.key;

-- ---------- 5. Las normas de un concepto en una empresa ----------
-- Una empresa de Canarias no recibe normas del IVA, y una de fuera no recibe las del IGIC. Sin empresa, todas.
-- Si la empresa no es tuya, RLS no la enseña y solo salen las que valen en los dos territorios.
create or replace function erp.concept_norms(p_concept text, p_company uuid default null)
returns table (source text, issuer text, title text, ref text, title_en text, ref_en text, url text, tax text, checked date, official_update date)
language sql stable set search_path = '' as $$
  select s.key, s.issuer, s.title, coalesce(l.ref, s.ref), s.title_en, coalesce(l.ref_en, s.ref_en), s.url, s.tax, s.checked, s.official_update
  from erp.concept_sources l join erp.sources s on s.key = l.source
  where l.concept = p_concept
    and (p_company is null or s.tax is null or s.tax = erp.company_tax_type(p_company))
  order by l.sort;
$$;
comment on function erp.concept_norms(text, uuid) is 'Official sources behind a concept, limited to the tax territory of the company (v1.21.0, ADR 0131)';
revoke execute on function erp.concept_norms(text, uuid) from anon, public;
grant execute on function erp.concept_norms(text, uuid) to authenticated;
