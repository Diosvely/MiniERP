-- =====================================================================
-- PRUEBAS FASE 96 · Costes II: producción en curso, merma anormal y precio medio (migración 0112 · v0.73.0 · ADR 0084)
-- ---------------------------------------------------------------------
-- Diseño v0.73.0 (11-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» cargado «hasta el cierre»:
--   1. AF-67: la verdura y el aceite de enero, con IGIC 0 %; el cierre de enero da lo mismo que en la fase 95;
--   2. febrero: merma anormal del verde 140,00 (20 kg a 7,00), en curso 625,00 (100 kg al 50 %), 800 kg equivalentes,
--      34,10 €/caja (R 32,175 y P 34,75); incurrido 29.110 = 28.345 + 625 + 140; cuadre 31.410 con diferencia 0;
--   3. el orden de los meses: no se cierra febrero con enero abierto; no se reabre enero con febrero cerrado;
--   4. el cierre de febrero: 350 / 712 por 641,44 y 330 / 710 por 625,00; almacén 4.664,69 (V 1.022,44); PyG de
--      febrero 22.236,44; reabrirlo anula los dos asientos;
--   5. un asiento manual a la 330 o a la 710 lo rechaza el control de cuentas;
--   6. otro usuario no lee ni escribe (RLS); el modo «completo» cierra los dos meses; el borrado completo deja 0 filas.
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
create or replace function public.manual(e uuid, a text, b text, x numeric) returns void language plpgsql as $$
declare j uuid;
begin
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2026), '2026-02-28', 'Manual') returning id into j;
  insert into erp.journal_lines (entry_id, line_no, gl_account_id, debit, credit) values
    (j, 1, (select id from erp.gl_accounts where company_id = e and account_no = a), x, 0),
    (j, 2, (select id from erp.gl_accounts where company_id = e and account_no = b), 0, x);
  perform erp.post_entry(j);
  set constraints all immediate;
end $$;
grant execute on function public.manual(uuid, text, text, numeric) to authenticated;
create or replace function public.pyg(e uuid, d1 date, d2 date) returns numeric language sql as $$
  select coalesce(sum(l.credit - l.debit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between d1 and d2
    and (g.account_no like '6%' or g.account_no like '7%');
$$;
grant execute on function public.pyg(uuid, date, date) to authenticated;
-- Lo que mueve un asiento en las cuentas de un prefijo (Debe − Haber)
create or replace function public.mov(j uuid, p text) returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
  where l.entry_id = j and g.account_no like p || '%';
$$;
grant execute on function public.mov(uuid, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- El caso, hasta el cierre: enero y febrero en borrador ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'until_closing');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e),
    ('J', (select id from erp.cost_months where company_id = e and year = 2026 and month = 1)),
    ('F', (select id from erp.cost_months where company_id = e and year = 2026 and month = 2));
  assert (select count(*) from erp.cost_months where company_id = e and status = 'draft' and month <= 2) = 2, 'enero y febrero, en borrador';   -- v0.74.0: marzo también
  assert (select normal_scrap_pct from erp.cost_centers where company_id = e and code = '01') = 10, 'CC 01: merma normal del 10 %';
end $$;

-- ---------- 1. AF-67: IGIC 0 % en la verdura y el aceite; enero sigue como en la fase 95 ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); j uuid := (select v from public.ctx where k = 'J'); c jsonb; begin
  assert (select count(*) from erp.invoice_lines l join erp.invoices i on i.id = l.invoice_id
          where i.company_id = e and i.invoice_type = 'purchase' and l.tax_code = 'IGIC0' and i.invoice_date < '2026-02-01') = 4,
    'enero: tres verduras y el aceite al 0 %';
  assert (select sum(l.amount) from erp.invoice_lines l join erp.invoices i on i.id = l.invoice_id
          where i.company_id = e and l.tax_code = 'IGIC0' and i.invoice_date < '2026-02-01') = 10525, 'enero: 4.300 de verdura + 6.225 de aceite al 0 %';
  assert (select count(*) from erp.invoice_lines l join erp.invoices i on i.id = l.invoice_id
          where i.company_id = e and l.tax_code = 'IGIC0' and i.invoice_date between '2026-02-01' and '2026-02-28') = 4, 'febrero: también al 0 %';   -- v0.74.0: sin marzo
  c := erp.cost_month_calc(j);
  assert (c#>>'{products,0,per_box}')::numeric = 32.175 and (c#>>'{products,1,per_box}')::numeric = 33.85
     and (c#>>'{products,2,per_box}')::numeric = 34.75, 'enero: 32,175 / 33,85 / 34,75';
  assert (c#>>'{totals,production}')::numeric = 29975 and (c#>>'{totals,difference}')::numeric = 0, 'enero: 29.975 y cuadre 0';
  assert (c#>>'{totals,abnormal}')::numeric = 0 and (c#>>'{totals,wip_closing}')::numeric = 0, 'enero: sin merma anormal ni curso';
end $$;

-- ---------- 2. Febrero: las cifras del §4 ----------
do $$ declare f uuid := (select v from public.ctx where k = 'F'); c jsonb; s jsonb; begin
  c := erp.cost_month_calc(f);
  assert (c#>>'{products,0,per_box}')::numeric = 32.175, 'R: 32,175 € por caja';
  assert (c#>>'{products,1,per_box}')::numeric = 34.10,  'V: 34,10 € por caja';
  assert (c#>>'{products,2,per_box}')::numeric = 34.75,  'P: 34,75 € por caja';
  assert (c#>>'{products,0,cost}')::numeric = 12870 and (c#>>'{products,1,cost}')::numeric = 8525
     and (c#>>'{products,2,cost}')::numeric = 6950, 'coste de producción 12.870 / 8.525 / 6.950';
  -- la merma anormal del verde (CC 01): 20 kg a 7,00 = 140,00
  assert (select (x->>'abnormal_qty')::numeric = 20 and (x->>'normal_qty')::numeric = 40 and (x->>'abnormal_unit_cost')::numeric = 7
             and (x->>'abnormal_cost')::numeric = 140
          from jsonb_array_elements(c->'scrap') x where x->>'product' = 'V'), 'V: merma anormal 20 kg × 7,00 = 140,00';
  assert (select sum((x->>'abnormal_cost')::numeric) from jsonb_array_elements(c->'scrap') x) = 140, 'solo el verde tiene merma anormal';
  select x into s from jsonb_array_elements(c->'steps') x where x->>'product' = 'V' and x->>'center' = '01';
  assert (s->>'gross')::numeric = 2520 and (s->>'accumulated')::numeric = 2380, 'V en el 01: 2.520 − 140 = 2.380 al 02';
  -- la producción en curso del verde (CC 02): 100 kg al 50 %
  select x into s from jsonb_array_elements(c->'steps') x where x->>'product' = 'V' and x->>'center' = '02';
  assert (s->>'received')::numeric = 2380 and (s->>'materials')::numeric = 2295, 'V en el 02: recibe 2.380 + 2.295 de material';
  assert (s->>'eq_mat')::numeric = 850 and (s->>'eq_conv')::numeric = 800, '850 kg de material y 800 kg equivalentes de conversión';
  assert (s->>'mat_unit')::numeric = 5.5 and (s->>'conv_unit')::numeric = 1.5, '5,50 €/kg de material y 1,50 €/kg de conversión';
  assert (s->>'conversion')::numeric = 1200, 'conversión del verde 1.200 (800 × 1,50)';
  assert (s->>'wip_value')::numeric = 625 and (s->>'accumulated')::numeric = 5250, 'en curso 625,00 y pasa al 03 5.250';
  assert (select (x->>'value')::numeric from jsonb_array_elements(c->'wip') x where x->>'product' = 'V' and x->>'center' = '02') = 625,
    'la producción en curso: 625,00';
  -- fase a fase
  select jsonb_agg((x->>'accumulated')::numeric order by (x->>'step')::int) into s from jsonb_array_elements(c->'steps') x where x->>'product' = 'R';
  assert s = '[2500, 7630, 10510, 11870, 12870]'::jsonb, 'R fase a fase: ' || s::text;
  select jsonb_agg((x->>'accumulated')::numeric order by (x->>'step')::int) into s from jsonb_array_elements(c->'steps') x where x->>'product' = 'V';
  assert s = '[2380, 5250, 7050, 7900, 8525]'::jsonb, 'V fase a fase: ' || s::text;
  select jsonb_agg((x->>'accumulated')::numeric order by (x->>'step')::int) into s from jsonb_array_elements(c->'steps') x where x->>'product' = 'P';
  assert s = '[1600, 4330, 5770, 6450, 6950]'::jsonb, 'P fase a fase: ' || s::text;
  -- dónde ha ido el coste incurrido (§4.4)
  assert (c#>>'{destination,incurred}')::numeric = 29110 and (c#>>'{destination,finished}')::numeric = 28345
     and (c#>>'{destination,wip}')::numeric = 625 and (c#>>'{destination,abnormal}')::numeric = 140
     and (c#>>'{destination,outside}')::numeric = 2300 and (c#>>'{destination,difference}')::numeric = 0,
    'incurrido 29.110 = 28.345 + 625 + 140; administración 2.300 aparte';
  assert (c#>>'{totals,materials}')::numeric = 15955 and (c#>>'{totals,conversion}')::numeric = 11030
     and (c#>>'{totals,overhead}')::numeric = 2125, 'material 15.955 + conversión 11.030 + generales 2.125';
  -- el cuadre con la financiera (§4.5)
  assert (c#>>'{totals,analytic}')::numeric = 31410 and (c#>>'{totals,financial}')::numeric = 31410
     and (c#>>'{totals,difference}')::numeric = 0 and (c->>'balanced')::boolean, 'cuadre 31.410, diferencia 0';
  assert (select jsonb_object_agg(b->>'account', (b->>'financial')::numeric) from jsonb_array_elements(c->'balance') b)
       = '{"601": 11875, "602": 4080, "64": 12675, "628": 1130, "681": 900, "625": 450, "623": 300}'::jsonb, 'el grupo 6 de febrero por cuenta';
  -- con enero abierto, la existencia inicial aún no está: el almacén sale sin ella
  assert not (c#>>'{month,previous_closed}')::boolean, 'enero abierto: aviso de existencia inicial pendiente';
end $$;

-- ---------- 3. El orden de los meses ----------
do $$ declare j uuid := (select v from public.ctx where k = 'J'); f uuid := (select v from public.ctx where k = 'F'); begin
  assert public.falla(format('select erp.close_cost_month(%L)', f), 'earlier costing month is still open'), 'no se cierra febrero con enero abierto';
  assert (select status from erp.cost_months where id = f) = 'draft', 'febrero sigue en borrador';
  perform erp.close_cost_month(j);
  assert public.pyg((select v from public.ctx where k = 'E'), '2026-01-01', '2026-01-31') = 20608.25, 'enero: PyG 20.608,25 como en la fase 95';
  assert (select close_entry_id from erp.cost_months where id = j) is not null and (select wip_entry_id from erp.cost_months where id = j) is null,
    'enero: solo el 350 / 712 (sin producción en curso)';
end $$;

-- ---------- 4. El cierre de febrero ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); j uuid := (select v from public.ctx where k = 'J');
  f uuid := (select v from public.ctx where k = 'F'); r jsonb; c jsonb; a uuid; b uuid; begin
  c := erp.cost_month_calc(f);
  assert (c#>>'{month,previous_closed}')::boolean, 'enero cerrado: la existencia inicial ya cuenta';
  assert (select (x->>'unit_cost')::numeric from jsonb_array_elements(c->'warehouse') x where x->>'product' = 'V') = 34.081481,
    'V: coste medio 9.202 / 270 (antes de cerrar)';
  assert public.pyg(e, '2026-02-01', '2026-02-28') = 20970, 'antes del cierre: ventas 52.380 − grupo 6 31.410';
  r := erp.close_cost_month(f);
  assert (r->>'amount')::numeric = 641.44 and (r->>'wip_amount')::numeric = 625, 'variaciones 641,44 y 625,00';
  a := (select close_entry_id from erp.cost_months where id = f);
  b := (select wip_entry_id from erp.cost_months where id = f);
  assert public.mov(a, '350') = 641.44 and public.mov(a, '712') = -641.44, '350 al Debe y 712 al Haber 641,44';
  assert public.mov(b, '330') = 625 and public.mov(b, '710') = -625, '330 al Debe y 710 al Haber 625,00';
  assert (select posting_date from erp.journal_entries where id = b) = '2026-02-28' and (select status from erp.journal_entries where id = b) = 'posted',
    'contabilizado el 28-02-2026';
  assert (select jsonb_object_agg(p.code, v.closing_value) from erp.cost_valuations v join erp.cost_products p on p.id = v.product_id where v.month_id = f)
       = '{"R": 2252.25, "V": 1022.44, "P": 1390.00}'::jsonb, 'almacén final R 2.252,25 · V 1.022,44 · P 1.390,00';
  assert (select sum(closing_value) from erp.cost_valuations where month_id = f) = 4664.69, 'almacén final 4.664,69';
  assert (select sum(opening_value) from erp.cost_valuations where month_id = f) = 4023.25, 'almacén inicial 4.023,25 (enero)';
  assert (select value from erp.cost_wip where month_id = f) = 625 and (select qty from erp.cost_wip where month_id = f) = 100,
    'guarda la producción en curso final: 100 kg, 625,00';
  assert public.pyg(e, '2026-02-01', '2026-02-28') = 22236.44, 'la PyG de febrero da 22.236,44';
  assert (select status from erp.case_progress(e) where n = 16) = 'done', 'el paso 16 del caso, hecho';
  assert (select count(*) from erp.case_entries where company_id = e and n = 16) = 2, 'con sus dos asientos';
  -- no se reabre enero con febrero cerrado
  assert public.falla(format('select erp.reopen_cost_month(%L)', j), 'later costing month is closed'), 'no se reabre enero con febrero cerrado';
  -- los asientos no se anulan a mano
  assert public.falla(format('select erp.reverse_entry(%L, %L, %L)', b, '2026-02-28', 'x'), 'costing month'), 'el 330 / 710 no se anula a mano';
end $$;

reset role;
do $$ declare b uuid := (select wip_entry_id from erp.cost_months where id = (select v from public.ctx where k = 'F')); begin
  assert (select erp.entry_source(x) from erp.journal_entries x where x.id = b) = 'costs', 'el 330 / 710 sale con su origen: costes';
  assert not erp.entry_is_manual(b), 'el 330 / 710 no es manual';
end $$;
set role authenticated;

-- ---------- 5. Un asiento manual a la 330 o a la 710: lo rechaza el control de cuentas ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert (select modules from erp.control_rules where account_prefix = '33') = '{inventory,costs}', 'la 33: existencias y costes';
  assert (select modules from erp.control_rules where account_prefix = '710') = '{inventory,costs}', 'la 710: existencias y costes';
  assert public.falla(format('select public.manual(%L, %L, %L, 100)', e, '33000001', '57200001'), 'controlled'), 'manual a la 330: rechazado';
  assert public.falla(format('select public.manual(%L, %L, %L, 100)', e, '57200001', '71000001'), 'controlled'), 'manual a la 710: rechazado';
end $$;

-- ---------- 4b. Reabrir febrero anula sus dos asientos ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); f uuid := (select v from public.ctx where k = 'F'); a uuid; b uuid; begin
  a := (select close_entry_id from erp.cost_months where id = f);
  b := (select wip_entry_id from erp.cost_months where id = f);
  perform erp.reopen_cost_month(f);
  assert (select status from erp.cost_months where id = f) = 'draft', 'febrero vuelve a borrador';
  assert (select reversed_by from erp.journal_entries where id = a) is not null and (select reversed_by from erp.journal_entries where id = b) is not null,
    'los dos asientos, anulados';
  assert (select wip_reverse_entry_id from erp.cost_months where id = f) = (select reversed_by from erp.journal_entries where id = b), 'con su contrario';
  assert public.pyg(e, '2026-02-01', '2026-02-28') = 20970, 'la PyG de febrero vuelve a la de antes del cierre';
  assert not exists (select 1 from erp.cost_wip where month_id = f) and not exists (select 1 from erp.cost_valuations where month_id = f),
    'sin producción en curso ni valoración guardadas';
  assert (select status from erp.case_progress(e) where n = 16) = 'pending', 'el paso 16, pendiente otra vez';
  -- se puede cerrar otra vez, con las mismas cifras
  perform erp.close_cost_month(f);
  assert public.pyg(e, '2026-02-01', '2026-02-28') = 22236.44, 'cerrado otra vez: 22.236,44';
end $$;

-- ---------- 6. Otro usuario no lee ni escribe ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare f uuid := (select v from public.ctx where k = 'F'); e uuid := (select v from public.ctx where k = 'E'); begin
  assert not exists (select 1 from erp.cost_wip where company_id = e), 'RLS: producción en curso';
  assert not exists (select 1 from erp.cost_flows where company_id = e), 'RLS: flujos';
  assert not exists (select 1 from erp.cost_months where company_id = e), 'RLS: meses';
  assert public.falla(format('select erp.cost_month_calc(%L)', f), 'not found'), 'no calcula lo de otro';
  assert public.falla(format('select erp.reopen_cost_month(%L)', f), 'not found'), 'no reabre lo de otro';
  assert public.falla(format('select erp.close_cost_month(%L)', f), 'not found'), 'no cierra lo de otro';
  assert public.falla('insert into erp.cost_wip (month_id, company_id, center_id, product_id, qty, pct, value_material, value_conversion, value) values (gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), 1, 1, 1, 1, 1)',
    'permission denied'), 'sin escritura directa';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 6b. El modo completo: los dos meses cerrados ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('C', e);
  assert (select count(*) from erp.cost_months where company_id = e and status = 'closed') = 2, 'completo: enero y febrero cerrados';
  assert public.pyg(e, '2026-02-01', '2026-02-28') = 22236.44, 'completo: PyG de febrero 22.236,44';
  assert (select count(*) from erp.case_progress(e) where status = 'done' and n <= 16) = 16, 'completo: los 16 pasos hechos';   -- v0.74.0: el caso sigue con marzo
end $$;

-- ---------- 6c. El borrado completo deja 0 filas ----------
reset role;
do $$ declare e uuid; n int; t text; begin
  foreach e in array array[(select v from public.ctx where k = 'E'), (select v from public.ctx where k = 'C')] loop
    while erp.purge_company_step(e, 5000) > 0 loop end loop;
    perform erp.purge_company_step(e, 5000);
    foreach t in array array['cost_centers', 'cost_products', 'cost_months', 'cost_inputs', 'cost_flows', 'cost_sales', 'cost_valuations', 'cost_wip'] loop
      execute format('select count(*) from erp.%I where company_id = %L', t, e) into n;
      assert n = 0, 'borrado: ' || t;
    end loop;
    assert not exists (select 1 from erp.companies where id = e), 'la empresa, borrada';
  end loop;
end $$;

\echo 'FASE 96 OK · Costes II'
