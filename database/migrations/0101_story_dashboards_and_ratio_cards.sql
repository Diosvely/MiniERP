-- =====================================================================
-- 0101 · v0.61.0 · Tableros que cuentan una historia: el «Resumen de dirección» y los Ratios (ADR 0066)
-- ---------------------------------------------------------------------
-- Aprobado por Diosvely (02-12-2026; diseño en el proyecto, diseno-v0.61.0.md). Primera versión de la fase 2 (P-04):
-- la forma de contar del tablero de Power BI de Diosvely, llevada al Mini ERP. No cambia ningún asiento, saldo ni
-- cifra: solo qué se enseña y cómo.
--   MÉTRICAS NUEVAS · PURCH (compras, grupo 60) e INVVAR (variación de existencias, grupo 61), para que la frase
--           resumen separe las compras de la variación de existencias; FINRES (B) resultado financiero) y TAXPL
--           (18. impuesto), para la cascada de las ventas al resultado.
--   BLOQUES NUEVOS · headline (frase resumen), waterfall (cascada), zones (ratios sobre su zona de referencia) y trust
--           («¿Me puedo fiar de la contabilidad?»). El «Resumen de dirección» se ordena por preguntas; la tabla «Salud
--           financiera» la sustituye el bloque zones.
--   RATIOS · erp.ratio_defs gana la pregunta que responde cada ratio, el nombre de sus dos componentes, la operación
--           (÷, −, × 365) y la lectura de un valor por encima o por debajo de su zona. La pantalla Ratios enseña cada
--           ratio como una tarjeta con su fórmula a la vista.
-- Pruebas: fase 85 (lo nuevo) y fase 69 (el Resumen nuevo, con las mismas cifras de siempre).
-- Se puede ejecutar dos veces.
-- =====================================================================

-- ---------- Ratios: la pregunta, los componentes, la operación y la lectura fuera de zona ----------
alter table erp.ratio_defs add column if not exists question     text;
alter table erp.ratio_defs add column if not exists question_en  text;
alter table erp.ratio_defs add column if not exists num_label    text;
alter table erp.ratio_defs add column if not exists num_label_en text;
alter table erp.ratio_defs add column if not exists den_label    text;
alter table erp.ratio_defs add column if not exists den_label_en text;
-- op: '÷' (num / den), '−' (num − den: el fondo de maniobra, con los componentes de parts_of), '×365' (num / den × 365)
--     o null (un importe sin componentes: EBITDA, flujo de explotación)
alter table erp.ratio_defs add column if not exists op           text;
alter table erp.ratio_defs add column if not exists parts_of     text;
alter table erp.ratio_defs add column if not exists read_high    text;
alter table erp.ratio_defs add column if not exists read_high_en text;
alter table erp.ratio_defs add column if not exists read_low     text;
alter table erp.ratio_defs add column if not exists read_low_en  text;
alter table erp.ratio_defs drop constraint if exists ratio_defs_op_check;
alter table erp.ratio_defs add constraint ratio_defs_op_check check (op is null or op in ('÷', '−', '×365'));

update erp.ratio_defs d set question = v.q, question_en = v.qe, num_label = v.n, num_label_en = v.ne,
       den_label = v.d, den_label_en = v.de, op = v.op, parts_of = v.po,
       read_high = v.h, read_high_en = v.he, read_low = v.l, read_low_en = v.le
from (values
 ('WC', '¿Tiene colchón a corto plazo?', 'Is there a short-term cushion?',
  'Activo corriente', 'Current assets', 'Pasivo corriente', 'Current liabilities', '−', 'CR',
  null, null, 'Negativo: lo que vence en un año supera a lo que se cobrará', 'Negative: what falls due within a year exceeds what will be collected'),
 ('CR', '¿Cubre lo que vence a corto?', 'Does it cover what falls due in the short term?',
  'Activo corriente', 'Current assets', 'Pasivo corriente', 'Current liabilities', '÷', null,
  'Muy alta: posible dinero parado', 'Very high: possibly idle money',
  'Baja: puede tener tensiones para pagar a corto', 'Low: it may struggle to pay in the short term'),
 ('QR', '¿Puede pagar sin vender existencias?', 'Can it pay without selling inventory?',
  'Activo corriente − existencias', 'Current assets − inventories', 'Pasivo corriente', 'Current liabilities', '÷', null,
  'Muy alta: mucho activo líquido sin usar', 'Very high: plenty of unused liquid assets',
  'Baja: depende de vender existencias para pagar', 'Low: it needs to sell inventory to pay'),
 ('CASH', '¿Cuánto paga hoy solo con el banco?', 'How much can it pay today with the bank alone?',
  'Efectivo', 'Cash', 'Pasivo corriente', 'Current liabilities', '÷', null,
  'Muy alta: posible dinero ocioso en el banco', 'Very high: possibly idle money in the bank',
  'Baja: poco efectivo para las deudas a corto', 'Low: little cash for short-term debts'),
 ('DEBT', '¿Se financia con lo suyo o con deuda?', 'Is it financed with its own funds or with debt?',
  'Pasivo', 'Liabilities', 'Patrimonio neto y pasivo', 'Equity and liabilities', '÷', null,
  'Alto: mucha deuda, menos autonomía', 'High: a lot of debt, less autonomy',
  'Bajo: poca deuda; podría financiarse más con ella', 'Low: little debt; it could use more of it'),
 ('AUT', '¿Cuánto pone el propietario por cada euro de deuda?', 'How much do the owners put in per euro of debt?',
  'Patrimonio neto', 'Equity', 'Pasivo', 'Liabilities', '÷', null,
  'Alta: muy capitalizada', 'High: heavily capitalised', 'Baja: depende mucho de la deuda', 'Low: heavily reliant on debt'),
 ('SOLV', '¿Cubre el activo todas las deudas?', 'Do the assets cover all debts?',
  'Activo total', 'Total assets', 'Pasivo', 'Liabilities', '÷', null,
  null, null, 'Baja: poca garantía para los acreedores (por debajo de 1, quiebra técnica)',
  'Low: little security for creditors (below 1, technical bankruptcy)'),
 ('DQ', '¿Cuánta deuda vence en menos de un año?', 'How much debt falls due within a year?',
  'Pasivo corriente', 'Current liabilities', 'Pasivo', 'Liabilities', '÷', null,
  'Alta: la mayor parte de la deuda vence a corto', 'High: most of the debt falls due in the short term', null, null),
 ('FINC', '¿Cuánto se lleva la financiación de cada euro vendido?', 'How much does financing take from each euro sold?',
  'Gastos financieros', 'Finance costs', 'Cifra de negocios', 'Revenue', '÷', null,
  'Alto: los intereses pesan mucho sobre las ventas', 'High: interest weighs heavily on sales', null, null),
 ('ROA', '¿Cuánto rinde lo que tiene la empresa?', 'How much do the company''s assets yield?',
  'Resultado de explotación', 'Operating profit', 'Activo total', 'Total assets', '÷', null, null, null, null, null),
 ('ROE', '¿Cuánto gana el propietario?', 'How much do the owners earn?',
  'Resultado del ejercicio', 'Profit for the year', 'Patrimonio neto', 'Equity', '÷', null, null, null, null, null),
 ('OPM', '¿Cuánto deja el negocio por cada euro vendido?', 'How much does the business leave per euro sold?',
  'Resultado de explotación', 'Operating profit', 'Cifra de negocios', 'Revenue', '÷', null, null, null, null, null),
 ('NPM', '¿Cuánto gana por cada euro vendido?', 'How much does it earn per euro sold?',
  'Resultado del ejercicio', 'Profit for the year', 'Cifra de negocios', 'Revenue', '÷', null, null, null, null, null),
 ('ATO', '¿Cuántas veces vende su activo en el año?', 'How many times does it sell its assets in the year?',
  'Cifra de negocios', 'Revenue', 'Activo total', 'Total assets', '÷', null, null, null, null, null),
 ('EBITDA', '¿Cuánto genera el negocio antes de amortizar?', 'How much does the business generate before depreciation?',
  null, null, null, null, null, null, null, null, null, null),
 ('DSO', '¿Cuánto tarda en cobrar?', 'How long does it take to collect?',
  'Clientes', 'Trade receivables', 'Cifra de negocios', 'Revenue', '×365', null,
  'Alto: cobra tarde', 'High: it collects late', null, null),
 ('DPO', '¿Cuánto tarda en pagar?', 'How long does it take to pay?',
  'Proveedores', 'Trade payables', 'Aprovisionamientos', 'Procurements', '×365', null,
  'Alto: paga tarde; cuidado con los proveedores', 'High: it pays late; mind the suppliers', null, null),
 ('DIO', '¿Cuántos días tarda en vender lo que tiene en el almacén?', 'How many days does it take to sell its inventory?',
  'Existencias', 'Inventories', 'Aprovisionamientos', 'Procurements', '×365', null, null, null, null, null),
 ('CFO', '¿Genera caja con su actividad?', 'Does its activity generate cash?',
  null, null, null, null, null, null, null, null, 'Negativo: la actividad consume caja', 'Negative: the activity consumes cash'),
 ('CFQ', '¿El beneficio se convierte en caja?', 'Does profit turn into cash?',
  'Flujo de explotación', 'Operating cash flow', 'Resultado del ejercicio', 'Profit for the year', '÷', null,
  null, null, 'Bajo: el beneficio no llega a la caja', 'Low: profit does not reach the cash'),
 ('CFD', '¿Paga sus deudas a corto con la caja que genera?', 'Does it pay its short-term debts with the cash it generates?',
  'Flujo de explotación', 'Operating cash flow', 'Pasivo corriente', 'Current liabilities', '÷', null, null, null, null, null)
) as v(code, q, qe, n, ne, d, de, op, po, h, he, l, le)
where d.code = v.code;

-- ---------- Tableros: métricas nuevas ----------
insert into erp.dash_metrics (code, sort, label, label_en, unit, kind, statement, line_code, account_prefix, sign, a, b, ratio_code, link, help, help_en) values
 ('PURCH',  700, 'Compras', 'Purchases', 'eur', 'group', null, null, '60', 1, null, null, null, 'pyg',
  'Compras del ejercicio hasta la fecha (grupo 60), en positivo.', 'Purchases of the year to date (group 60), as a positive amount.'),
 ('INVVAR', 710, 'Variación de existencias', 'Change in inventories', 'eur', 'group', null, null, '61', 1, null, null, null, 'pyg',
  'Variación de existencias de mercaderías y materias primas (grupo 61). Positiva: las existencias bajan y es gasto.',
  'Change in inventories of goods and raw materials (group 61). Positive: inventories go down and it is an expense.'),
 ('FINRES', 720, 'Resultado financiero', 'Finance result', 'eur', 'line', 'pyg', 'PB', null, null, null, null, null, 'pyg',
  'B) Resultado financiero de la PyG (13 a 17).', 'B) Finance result of the income statement (13 to 17).'),
 ('TAXPL',  730, 'Impuesto sobre beneficios', 'Income tax', 'eur', 'line', 'pyg', 'P18', null, null, null, null, null, 'pyg',
  '18. Impuesto sobre beneficios de la PyG (negativo si es gasto).', '18. Income tax of the income statement (negative if an expense).')
on conflict (code) do update set sort = excluded.sort, label = excluded.label, label_en = excluded.label_en, unit = excluded.unit,
  kind = excluded.kind, statement = excluded.statement, line_code = excluded.line_code, account_prefix = excluded.account_prefix,
  sign = excluded.sign, a = excluded.a, b = excluded.b, ratio_code = excluded.ratio_code, link = excluded.link,
  help = excluded.help, help_en = excluded.help_en;

-- ---------- Tableros: los bloques nuevos ----------
alter table erp.dash_widgets drop constraint if exists dash_widgets_kind_check;
alter table erp.dash_widgets add constraint dash_widgets_kind_check
  check (kind in ('kpis', 'bars', 'lines', 'table', 'ranking', 'checklist', 'reverse_cards',
                  'headline', 'waterfall', 'zones', 'trust'));

-- El «Resumen de dirección», por preguntas (diseño de Diosvely):
--   headline · la frase resumen (la escribe la web con reglas fijas a partir de estas métricas y de los saldos al revés)
--   waterfall · de las ventas al resultado: el primero es el punto de partida, el último el total; lo que no está en
--               los pasos intermedios sale como «Otras partidas», para que siempre cuadre
--   trust · cuántos saldos al revés y errores, y la alarma de la prueba ácida mayor que la liquidez (existencias < 0)
--   zones · cada ratio sobre su zona de referencia (la de los Ratios)
delete from erp.dash_widgets where dashboard = 'resumen';
insert into erp.dash_widgets (dashboard, sort, kind, size, mode, label, label_en, help, help_en, metrics) values
 ('resumen', 10, 'headline',  'full', 'end',   'En una frase', 'In one sentence', null, null,
  array['SALES', 'RESULT', 'PURCH', 'INVVAR', 'PROC', 'GM_PCT']),
 ('resumen', 20, 'kpis',      'full', 'end',   'Cifras clave', 'Key figures', null, null, array['SALES', 'RESULT', 'CASH', 'WC', 'QR']),
 ('resumen', 30, 'bars',      'full', 'month', '¿Vendemos más que el año pasado, y desde cuándo?',
  'Are we selling more than last year, and since when?',
  'La cifra de negocios de cada mes, frente al mismo mes del año anterior.', 'Revenue of each month, against the same month last year.',
  array['SALES']),
 ('resumen', 40, 'waterfall', 'half', 'end',   '¿Cómo se convierte la venta en resultado?', 'How do sales turn into profit?',
  'De la cifra de negocios al resultado del ejercicio. «Otras partidas» es lo que no está en los pasos anteriores (pulsa para verlo en la PyG).',
  'From revenue to profit for the year. «Other items» is what the previous steps do not include (click to see it in the income statement).',
  array['SALES', 'PROC', 'STAFF', 'OPEX', 'DEPR', 'FINRES', 'TAXPL', 'RESULT']),
 ('resumen', 50, 'trust',     'half', 'end',   '¿Me puedo fiar de la contabilidad?', 'Can I trust the books?', null, null,
  array['CR', 'QR', 'INV']),
 ('resumen', 60, 'zones',     'full', 'end',   '¿Puede pagar y cómo se financia?', 'Can it pay and how is it financed?',
  'Banda clara: la zona de referencia de cada ratio (la de la pantalla Ratios). Es orientativa: depende del sector.',
  'Light band: each ratio''s reference zone (the one in Ratios). It is a guide: it depends on the sector.',
  array['CR', 'QR', 'CASHR', 'DEBT']),
 ('resumen', 70, 'lines',     'half', 'end',   'Resultado acumulado', 'Cumulative profit',
  'El resultado del ejercicio a cada fin de mes, frente al año anterior.', 'Profit of the year at each month end, against last year.',
  array['RESULT']),
 ('resumen', 80, 'lines',     'half', 'end',   'Tesorería a fin de mes', 'Cash at month end',
  'El saldo de las cuentas 57 a cada fin de mes, frente al año anterior.', 'Accounts 57 at each month end, against last year.',
  array['CASH']);

-- ---------- erp.dashboard_data: el signo, la lectura fuera de zona y los saldos al revés de trust y headline ----------
CREATE OR REPLACE FUNCTION erp.dashboard_data(p_company uuid, p_dashboard text, p_year integer, p_to_date date DEFAULT NULL::date, p_drafts boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_prev_sim text := coalesce(nullif(current_setting('erp.simulate', true), ''), 'off');
  d erp.dashboards; fy erp.fiscal_years; fy0 erp.fiscal_years;
  v_to date; v_prev_to date; ends date[]; ends0 date[] := '{}';
  cur jsonb; prev jsonb; s_cur jsonb := '[]'; s_prev jsonb := '[]'; widgets jsonb; e date; i int;
  need_series boolean; vals jsonb;
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into d from erp.dashboards where code = p_dashboard;
  if d.code is null then raise exception 'Unknown dashboard: %', p_dashboard; end if;
  select * into fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if fy.id is null then raise exception 'No fiscal year %', p_year; end if;
  select * into fy0 from erp.fiscal_years where company_id = p_company and year = p_year - 1;
  if p_drafts then perform set_config('erp.simulate', 'on', true); end if;

  v_to := least(coalesce(p_to_date, fy.ending_date), fy.ending_date);
  v_prev_to := (v_to - interval '1 year')::date;            -- la misma fecha del año anterior (29/02 → 28/02)
  -- Las series, solo si el tablero tiene gráficos: cada fin de mes hasta la fecha (este año) y el año anterior entero.
  -- Todas las fechas de un ejercicio se calculan juntas (una pasada por el diario).
  need_series := exists (select 1 from erp.dash_widgets w where w.dashboard = p_dashboard and w.kind in ('bars', 'lines'));
  ends := erp.dash_month_ends(fy.starting_date, fy.ending_date);
  if fy0.id is not null then ends0 := erp.dash_month_ends(fy0.starting_date, fy0.ending_date); end if;
  select jsonb_object_agg(x.at::text, x.v) into vals
  from erp.dash_metric_values(p_company, p_year,
         array[v_to] || case when need_series then array(select e2 from unnest(ends) e2 where e2 <= v_to) else '{}'::date[] end) x;
  cur := vals -> v_to::text;
  if need_series then
    foreach e in array ends loop s_cur := s_cur || jsonb_build_array(vals -> e::text); end loop;   -- después de «hasta»: null
  end if;
  if fy0.id is not null then
    select jsonb_object_agg(x.at::text, x.v) into vals
    from erp.dash_metric_values(p_company, p_year - 1, array[v_prev_to] || case when need_series then ends0 else '{}'::date[] end) x;
    prev := vals -> v_prev_to::text;
    if need_series then
      foreach e in array ends0 loop s_prev := s_prev || jsonb_build_array(vals -> e::text); end loop;
    end if;
  end if;

  -- Cada tarjeta con sus métricas: valor, año anterior, zona de referencia y las series ya preparadas
  --   mode month: lo de cada mes = acumulado del mes − acumulado del mes anterior
  --   mode quarter (0082): lo de cada trimestre, con erp.dash_quarters
  --   kind ranking (0083): las filas de erp.dash_ranking_card; sus métricas, vacías
  --   kind checklist (0084): la lista de control de erp.quality_card
  --   kind reverse_cards (0096): las tarjetas de erp.reverse_cards
  --   kind trust y headline (0101): también las tarjetas de erp.reverse_cards (cuántas y cuántos errores)
  select coalesce(jsonb_agg(jsonb_build_object(
           'sort', w.sort, 'kind', w.kind, 'size', w.size, 'mode', w.mode, 'label', w.label, 'label_en', w.label_en,
           'help', w.help, 'help_en', w.help_en,
           -- 0083: la tarjeta de ranking (los terceros o subgrupos, con el resto y el total)
           'source', w.source, 'top_n', w.top_n,
           'checklist', case when w.kind = 'checklist' then erp.quality_card(p_company, p_year, v_to, p_drafts) end,   -- 0084
           'cards', case when w.kind in ('reverse_cards', 'trust', 'headline') then erp.reverse_cards(p_company, p_year, v_to, p_drafts) end,   -- 0096
           'ranking', case when w.kind = 'ranking' then
                        erp.dash_ranking_card(p_company, p_year, v_to, v_prev_to, fy0.id is not null, w.source, w.top_n,
                                              (cur ->> 'SALES')::numeric, (prev ->> 'SALES')::numeric) end,
           'items', (select coalesce(jsonb_agg(jsonb_build_object(
               'code', m.code, 'label', m.label, 'label_en', m.label_en, 'unit', m.unit, 'link', m.link,
               'help', m.help, 'help_en', m.help_en, 'ref_min', r.ref_min, 'ref_max', r.ref_max,
               -- 0101: el signo (la cascada) y la lectura de un ratio fuera de su zona (el bloque «zones»)
               'sign', m.sign, 'read_high', r.read_high, 'read_high_en', r.read_high_en,
               'read_low', r.read_low, 'read_low_en', r.read_low_en,
               'value', cur -> m.code, 'prev', prev -> m.code,
               'series', case when w.kind in ('bars', 'lines') and w.mode = 'quarter' then
                                erp.dash_quarters(ends, s_cur, cur, v_to, m.code)
                              when w.kind in ('bars', 'lines') then (
                  select jsonb_agg(case when s.v is null or s.v = 'null'::jsonb then null
                                        when w.mode = 'month' then to_jsonb((s.v ->> m.code)::numeric
                                             - case when s.n = 1 then 0 else coalesce((s_cur -> (s.n::int - 2) ->> m.code)::numeric, 0) end)
                                        else s.v -> m.code end order by s.n)
                  from jsonb_array_elements(s_cur) with ordinality s(v, n)) end,
               'series_prev', case when w.kind in ('bars', 'lines') and fy0.id is not null and w.mode = 'quarter' then
                                erp.dash_quarters(ends0, s_prev, null, null, m.code)
                              when w.kind in ('bars', 'lines') and fy0.id is not null then (
                  select jsonb_agg(case when w.mode = 'month' then to_jsonb((s.v ->> m.code)::numeric
                                             - case when s.n = 1 then 0 else coalesce((s_prev -> (s.n::int - 2) ->> m.code)::numeric, 0) end)
                                        else s.v -> m.code end order by s.n)
                  from jsonb_array_elements(s_prev) with ordinality s(v, n)) end)
               order by k.n)
             , '[]') from unnest(w.metrics) with ordinality k(code, n)
             join erp.dash_metrics m on m.code = k.code
             left join erp.ratio_defs r on r.code = m.ratio_code))
         order by w.sort), '[]')
    into widgets
  from erp.dash_widgets w where w.dashboard = p_dashboard;

  perform set_config('erp.simulate', v_prev_sim, true);
  return jsonb_build_object(
    'code', d.code, 'label', d.label, 'label_en', d.label_en, 'description', d.description, 'description_en', d.description_en,
    'area', d.area,                                  -- 0096: tablero o auditoría
    'year', p_year, 'to', v_to, 'prev_to', case when fy0.id is not null then v_prev_to end, 'has_prev', fy0.id is not null,
    'simulation', p_drafts, 'months', to_jsonb(ends), 'months_prev', to_jsonb(ends0), 'widgets', widgets,
    'tax_type', erp.company_tax_type(p_company));   -- 0082: VAT o IGIC, para los títulos
end $function$;

