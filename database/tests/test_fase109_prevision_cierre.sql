-- =====================================================================
-- PRUEBAS FASE 109 · Pronóstico I: previsión del cierre de mes (real + comprometido + estimado)
-- (migración 0125 · v0.86.0 · ADR 0097)
-- ---------------------------------------------------------------------
-- Diseño v0.86.0 (20-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» en modo «completo» y la fecha de
-- corte 15-05-2026:
--   1. el estimado por ritmo: R 104 · V 54 · P 8; total del mes 806 cajas;
--   2. la previsión: ventas 24.120 / 15.580 / 10.148 = 49.848; coste variable 7.379,55 / 4.769,50 / 3.102,02 =
--      15.251,07; fijos 7.581,97 + 8.087,44 = 15.669,41; finiquito 2.956,93; resultado 15.970,59;
--   3. frente al presupuesto: −2.253,57 / −1.344,41 / −2.956,93 = −6.554,91;
--   4. sin asientos: el número de asientos no cambia y la nómina en borrador no se contabiliza;
--   5. la foto se guarda con todas sus líneas y su tipo; una segunda foto con otra fecha de corte no cambia la primera;
--   6. el estimado nunca es negativo; el zoom baja a facturas, pedidos, nómina y amortización;
--   7. RLS: otra empresa no ve la previsión; el borrado completo deja 0 filas.
-- El reparto real, comprometido y estimado como función pura lo comprueba Vitest (tests/forecast.test.js).
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'fabrica@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', 'ajeno@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'member', 5)
on conflict (user_id) do update set max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
create table public.num (k text primary key, v numeric);
grant all on public.num to authenticated;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin
  execute sql;
  return false;
exception when others then
  if sqlerrm ilike '%' || texto || '%' then return true; end if;
  raise notice 'error inesperado: %', sqlerrm;
  return false;
end $$;
grant execute on function public.falla(text, text) to authenticated;
-- Un producto de la previsión
create or replace function public.prod(r jsonb, c text) returns jsonb language sql as $$
  select x from jsonb_array_elements(r->'products') x where x->>'product' = c;
$$;
grant execute on function public.prod(jsonb, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- El caso, completo ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e);
  insert into public.num values ('entries', (select count(*) from erp.journal_entries where company_id = e)),
    ('runs', (select count(*) from erp.payroll_runs where company_id = e)),
    ('slips', (select count(*) from erp.payslips where company_id = e));
  assert (select count(*) from erp.customer_orders where company_id = e) = 3, 'tres líneas de pedidos confirmados';
  assert (select count(*) from erp.fixed_contracts where company_id = e) = 2, 'seguro y gestoría';
  -- v0.87.0: el caso ya trae también las ventas del 16 al 31 de mayo (el cierre real); se cuentan las del 1 al 15
  assert (select sum(il.quantity) from erp.invoice_lines il join erp.invoices i on i.id = il.invoice_id
          where il.company_id = e and il.product_id is not null and i.invoice_date <= '2026-05-15') = 390,
    'facturadas del 1 al 15 de mayo: 390 cajas';
  assert exists (select 1 from erp.case_entries where company_id = e and n = 34), 'paso 34: las ventas de mayo';
  assert (erp.forecast_snapshots(e)->>'default_cutoff')::date = date '2026-05-15', 'la fecha de corte del caso: 15-05-2026';
end $$;

-- ---------- 1 y 2. El estimado y la previsión de mayo (§3.2 y §3.3) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; begin
  r := erp.forecast_month(e, '2026-05-15');
  assert (r#>>'{days,elapsed}')::int = 15 and (r#>>'{days,left}')::int = 16 and (r#>>'{days,total}')::int = 31, 'días 15 / 16 / 31';
  assert (public.prod(r, 'R')->>'actual_boxes')::numeric = 210 and (public.prod(r, 'V')->>'actual_boxes')::numeric = 135
     and (public.prod(r, 'P')->>'actual_boxes')::numeric = 45, 'real R 210 · V 135 · P 45';
  assert (public.prod(r, 'R')->>'pace_boxes')::numeric = 224 and (public.prod(r, 'V')->>'pace_boxes')::numeric = 144
     and (public.prod(r, 'P')->>'pace_boxes')::numeric = 48, 'ritmo 224 / 144 / 48';
  assert (public.prod(r, 'R')->>'committed_boxes')::numeric = 120 and (public.prod(r, 'V')->>'committed_boxes')::numeric = 90
     and (public.prod(r, 'P')->>'committed_boxes')::numeric = 40, 'confirmados 120 / 90 / 40';
  assert (public.prod(r, 'R')->>'estimated_boxes')::numeric = 104 and (public.prod(r, 'V')->>'estimated_boxes')::numeric = 54
     and (public.prod(r, 'P')->>'estimated_boxes')::numeric = 8, 'estimado R 104 · V 54 · P 8';
  assert (public.prod(r, 'R')->>'total_boxes')::numeric = 434 and (public.prod(r, 'V')->>'total_boxes')::numeric = 279
     and (public.prod(r, 'P')->>'total_boxes')::numeric = 93, 'total por producto 434 / 279 / 93';
  assert (r#>>'{boxes,total}')::numeric = 806 and (r#>>'{boxes,budget}')::numeric = 850, 'total del mes 806 cajas (850 presupuestadas)';

  assert (r#>>'{rows,sales,actual}')::numeric = 24120 and (r#>>'{rows,sales,committed}')::numeric = 15580
     and (r#>>'{rows,sales,estimated}')::numeric = 10148 and (r#>>'{rows,sales,total}')::numeric = 49848
     and (r#>>'{rows,sales,budget}')::numeric = 53100, 'ventas 24.120 / 15.580 / 10.148 = 49.848 (presupuesto 53.100)';
  assert (r#>>'{rows,variable,actual}')::numeric = 7379.55 and (r#>>'{rows,variable,committed}')::numeric = 4769.50
     and (r#>>'{rows,variable,estimated}')::numeric = 3102.02 and (r#>>'{rows,variable,total}')::numeric = 15251.07
     and (r#>>'{rows,variable,budget}')::numeric = 16249.50, 'coste variable 7.379,55 / 4.769,50 / 3.102,02 = 15.251,07';
  assert (r#>>'{rows,margin,actual}')::numeric = 16740.45 and (r#>>'{rows,margin,committed}')::numeric = 10810.50
     and (r#>>'{rows,margin,estimated}')::numeric = 7045.98 and (r#>>'{rows,margin,total}')::numeric = 34596.93
     and (r#>>'{rows,margin,budget}')::numeric = 36850.50, 'margen 16.740,45 / 10.810,50 / 7.045,98 = 34.596,93';
  assert (r#>>'{rows,selling_variable,total}')::numeric = 0, 'sin costes variables de venta contabilizados en mayo';
  assert (r#>>'{rows,fixed,actual}')::numeric = 7581.97 and (r#>>'{rows,fixed,committed}')::numeric = 8087.44
     and (r#>>'{rows,fixed,estimated}')::numeric = 0 and (r#>>'{rows,fixed,total}')::numeric = 15669.41
     and (r#>>'{rows,fixed,budget}')::numeric = 14325, 'fijos 7.581,97 devengados + 8.087,44 = 15.669,41 (presupuesto 14.325)';
  assert (r#>>'{rows,extraordinary,actual}')::numeric = 0 and (r#>>'{rows,extraordinary,committed}')::numeric = 2956.93,
    'finiquito de Luis 2.956,93, comprometido (es el 31-05)';
  assert (r#>>'{rows,result,total}')::numeric = 15970.59 and (r#>>'{rows,result,budget}')::numeric = 22525.50,
    'resultado previsto 15.970,59 frente a 22.525,50';
  assert (r->>'estimated_share')::numeric = 20.4, 'solo el 20,4 % de las ventas es estimación';

  -- los fijos, línea a línea: nómina en borrador 14.019,41, amortización 900, seguro 450, gestoría 300
  assert (select sum((l->>'amount')::numeric) from jsonb_array_elements(r->'lines') l where l->>'source' = 'payroll') = 14019.41,
    'la nómina de mayo calculada: 14.019,41';
  assert (select sum((l->>'amount')::numeric) from jsonb_array_elements(r->'lines') l where l->>'source' = 'assets') = 900,
    'la amortización del cuadro: 900';
  assert (select sum((l->>'amount')::numeric) from jsonb_array_elements(r->'lines') l where l->>'source' = 'contracts') = 750,
    'seguro 450 + gestoría 300';
  assert (select sum((l->>'amount')::numeric) from jsonb_array_elements(r->'lines') l where l->>'concept' like 'Vacaciones%') = 537.77
     and (select sum((l->>'amount')::numeric) from jsonb_array_elements(r->'lines') l where l->>'concept' like 'Seguridad Social de las%') = 175.32
     and (select sum((l->>'amount')::numeric) from jsonb_array_elements(r->'lines') l where l->>'concept' like 'Indemnización%') = 2243.84,
    'finiquito: vacaciones 537,77 + Seguridad Social 175,32 + indemnización 2.243,84';
  -- cada importe dice de cuál de los tres tipos es
  assert not exists (select 1 from jsonb_array_elements(r->'lines') l where l->>'kind' not in ('actual', 'committed', 'estimated')),
    'cada línea con su tipo';
  assert (select sum((l->>'amount')::numeric * case when l->>'section' = 'sales' then 1 else -1 end) from jsonb_array_elements(r->'lines') l)
         = 15970.59, 'las líneas suman el resultado';

  -- 3. Frente al presupuesto (§3.4)
  assert (r#>>'{vs_budget,margin}')::numeric = -2253.57, 'margen: −2.253,57';
  assert (r#>>'{vs_budget,volume}')::numeric + (r#>>'{vs_budget,mix}')::numeric + (r#>>'{vs_budget,price}')::numeric
         + (r#>>'{vs_budget,selling}')::numeric = -2253.57, 'volumen + mezcla + precio + costes de venta = margen';
  assert (r#>>'{vs_budget,price}')::numeric = 0, 'a precio de presupuesto';
  assert (r#>>'{vs_budget,fixed}')::numeric = -1344.41, 'fijos: −1.344,41 (la nómina real cuesta más)';
  assert (r#>>'{vs_budget,extraordinary}')::numeric = -2956.93, 'finiquito de Luis −2.956,93';
  assert (r#>>'{vs_budget,total}')::numeric = -6554.91, 'total −6.554,91 = 15.970,59 − 22.525,50';
end $$;

-- ---------- 4. La nómina en borrador, sin contabilizar ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; begin
  r := erp.payroll_preview(e, '2026-05-01');
  assert (r->>'employer_cost')::numeric = 14019.41, 'nómina de mayo en borrador: 14.019,41 (misma plantilla y horas que abril)';
  assert jsonb_array_length(r->'employees') = 6 and (r->>'posted')::boolean and r->>'status' = 'draft', '6 personas, en borrador (v0.87.0: el caso ya contabiliza mayo)';
  assert (select (x->>'leaving')::boolean from jsonb_array_elements(r->'employees') x where x->>'name' = 'Luis'), 'Luis se va este mes';
  assert (select count(*) from erp.payroll_runs where company_id = e) = (select v from public.num where k = 'runs')
     and (select count(*) from erp.payslips where company_id = e) = (select v from public.num where k = 'slips'),
    'el borrador no crea nóminas ni recibos';
end $$;

-- ---------- 5. La foto ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; r2 jsonb; n int; begin
  r := erp.save_forecast(jsonb_build_object('company_id', e, 'cutoff_date', '2026-05-15'));
  insert into public.ctx values ('F1', (r->>'id')::uuid);
  select count(*) into n from erp.forecast_lines where run_id = (r->>'id')::uuid;
  assert n = (r->>'lines')::int and n = jsonb_array_length(erp.forecast_month(e, '2026-05-15')->'lines'), 'la foto, con todas sus líneas: ' || n;
  assert (select result from erp.forecast_runs where id = (r->>'id')::uuid) = 15970.59
     and (select budget_result from erp.forecast_runs where id = (r->>'id')::uuid) = 22525.50
     and (select cutoff_date from erp.forecast_runs where id = (r->>'id')::uuid) = date '2026-05-15', 'resultado, presupuesto y fecha de corte';
  assert (select count(distinct kind) from erp.forecast_lines where run_id = (r->>'id')::uuid) = 3, 'los tres tipos';
  assert (select sum(amount) from erp.forecast_lines where run_id = (r->>'id')::uuid and section = 'sales' and kind = 'estimated') = 10148,
    'las ventas estimadas, guardadas como estimadas';
  assert not exists (select 1 from erp.forecast_lines where run_id = (r->>'id')::uuid and (concept is null or kind is null)),
    'cada línea con concepto y tipo';
  -- una segunda foto con otra fecha de corte no cambia la primera
  r2 := erp.save_forecast(jsonb_build_object('company_id', e, 'cutoff_date', '2026-05-20'));
  assert (r2->>'id') <> (r->>'id'), 'otra foto';
  assert (select result from erp.forecast_runs where id = (r->>'id')::uuid) = 15970.59
     and (select count(*) from erp.forecast_lines where run_id = (r->>'id')::uuid) = n, 'la primera foto no cambia';
  assert (select cutoff_date from erp.forecast_runs where id = (r2->>'id')::uuid) = date '2026-05-20', 'la segunda, a 20 de mayo';
  assert jsonb_array_length(erp.forecast_snapshots(e)->'snapshots') = 3, 'dos fotos (más la del caso, v0.87.0)';
  assert (erp.forecast_snapshots(e)->>'default_cutoff')::date = date '2026-05-20', 'propone la fecha de corte de la última foto';
  -- sin asientos
  assert (select count(*) from erp.journal_entries where company_id = e) = (select v from public.num where k = 'entries'),
    'la previsión y las fotos no crean asientos';
end $$;

-- ---------- 6. El estimado nunca es negativo · el zoom · la factura con producto ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; z jsonb; begin
  perform erp.save_customer_order(jsonb_build_object('company_id', e, 'order_no', 'PED-PRUEBA', 'product', 'R', 'boxes', 300,
    'price', 60, 'delivery_date', '2026-05-29'));
  r := erp.forecast_month(e, '2026-05-15');
  assert (public.prod(r, 'R')->>'committed_boxes')::numeric = 420 and (public.prod(r, 'R')->>'estimated_boxes')::numeric = 0,
    'con más confirmados que ritmo, el estimado es 0 (no negativo)';
  perform erp.save_customer_order(jsonb_build_object('company_id', e, 'order_no', 'PED-PRUEBA', 'product', 'R', 'boxes', 300,
    'price', 60, 'delivery_date', '2026-05-29', 'status', 'cancelled'));
  assert (public.prod(erp.forecast_month(e, '2026-05-15'), 'R')->>'estimated_boxes')::numeric = 104, 'cancelado, no cuenta';
  -- el último día del mes no queda nada por estimar
  r := erp.forecast_month(e, '2026-05-31');
  assert (r#>>'{rows,sales,estimated}')::numeric = 0 and (r#>>'{rows,fixed,committed}')::numeric = 0, 'el 31, todo es real';

  z := erp.forecast_zoom(jsonb_build_object('company_id', e, 'cutoff_date', '2026-05-15', 'section', 'sales', 'kind', 'actual', 'product', 'R'));
  assert jsonb_array_length(z->'items') = 2 and (select sum((x->>'amount')::numeric) from jsonb_array_elements(z->'items') x) = 12600,
    'zoom: las dos facturas del mojo rojo, 12.600';
  z := erp.forecast_zoom(jsonb_build_object('company_id', e, 'cutoff_date', '2026-05-15', 'section', 'sales', 'kind', 'committed'));
  assert (select sum((x->>'amount')::numeric) from jsonb_array_elements(z->'items') x) = 15580, 'zoom: los pedidos confirmados, 15.580';
  z := erp.forecast_zoom(jsonb_build_object('company_id', e, 'cutoff_date', '2026-05-15', 'section', 'sales', 'kind', 'estimated', 'product', 'V'));
  assert (z->'items'->0->>'estimated_boxes')::numeric = 54 and (z->'items'->0->>'pace_boxes')::numeric = 144, 'zoom: el ritmo del verde';
  z := erp.forecast_zoom(jsonb_build_object('company_id', e, 'cutoff_date', '2026-05-15', 'section', 'fixed', 'kind', 'committed'));
  assert (z#>>'{items,payroll,employer_cost}')::numeric = 14019.41
     and (select sum((x->>'amount')::numeric) from jsonb_array_elements(z#>'{items,assets}') x) = 900, 'zoom: nómina en borrador y cuadro de amortización';

  -- la factura con producto: solo emitida y con sus cajas
  assert public.falla(format($q$select erp.post_invoice(%L::jsonb)$q$, jsonb_build_object('company_id', e, 'invoice_type', 'sale',
    'document_kind', 'invoice', 'partner_id', (select id from erp.business_partners where company_id = e and name = 'Tienda Gourmet Ficticia SL'),
    'invoice_date', '2026-05-14', 'lines', '[{"account_no": "70100001", "amount": 70, "tax_code": "IGIC7", "product": "P"}]'::jsonb)), 'boxes'),
    'el producto necesita sus cajas';
  assert public.falla(format($q$select erp.post_invoice(%L::jsonb)$q$, jsonb_build_object('company_id', e, 'invoice_type', 'purchase',
    'document_kind', 'invoice', 'partner_id', (select id from erp.business_partners where company_id = e and name = 'Gestoría Ficticia Rivero'),
    'invoice_date', '2026-05-14', 'external_document_no', 'X-1',
    'lines', '[{"account_no": "62300001", "amount": 70, "tax_code": "IGIC7", "product": "P", "quantity": 1}]'::jsonb)), 'issued'),
    'solo las facturas emitidas venden un producto';
end $$;

-- ---------- 7. Permisos y borrado ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert public.falla(format('select erp.forecast_month(%L, %L)', e, '2026-05-15'), 'not found'), 'RLS: otra empresa no ve la previsión';
  assert public.falla(format('select erp.payroll_preview(%L, %L)', e, '2026-05-01'), 'not found'), 'ni la nómina en borrador';
  assert public.falla(format('select erp.forecast_zoom(%L::jsonb)', jsonb_build_object('company_id', e, 'cutoff_date', '2026-05-15',
    'section', 'fixed', 'kind', 'committed')), 'not found'), 'ni el zoom';
  assert jsonb_array_length(erp.forecast_snapshots(e)->'snapshots') = 0, 'ni las fotos';
  assert not exists (select 1 from erp.forecast_runs where company_id = e) and not exists (select 1 from erp.forecast_lines where company_id = e)
     and not exists (select 1 from erp.customer_orders where company_id = e) and not exists (select 1 from erp.fixed_contracts where company_id = e),
    'ni sus tablas';
  assert public.falla(format('select erp.save_forecast(%L::jsonb)', jsonb_build_object('company_id', e, 'cutoff_date', '2026-05-15')), 'permission'),
    'ni guarda fotos';
  assert public.falla(format('select erp.save_customer_order(%L::jsonb)', jsonb_build_object('company_id', e, 'order_no', 'X', 'product', 'R',
    'boxes', 1, 'price', 1, 'delivery_date', '2026-05-20')), 'permission'), 'ni crea pedidos';
  assert public.falla('insert into erp.forecast_runs (company_id, year, month, cutoff_date, result, summary)
    values (gen_random_uuid(), 2026, 5, current_date, 0, ''{}'')', 'permission denied'), 'sin escritura directa';
  assert public.falla('select erp.forecast_case_salsas(gen_random_uuid())', 'permission'), 'el caso, solo el administrador';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); n int; t text; begin
  while erp.purge_company_step(e, 5000) > 0 loop end loop;
  perform erp.purge_company_step(e, 5000);
  foreach t in array array['customer_orders', 'fixed_contracts', 'forecast_runs', 'forecast_lines', 'forecast_settings'] loop
    execute format('select count(*) from erp.%I where company_id = %L', t, e) into n;
    assert n = 0, 'borrado: ' || t;
  end loop;
end $$;

\echo 'FASE 109 OK · Pronóstico I'
