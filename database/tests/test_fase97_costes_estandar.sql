-- =====================================================================
-- PRUEBAS FASE 97 · Costes III: la ficha de costo, las desviaciones y la subactividad (migración 0113 · v0.74.0 · ADR 0085)
-- ---------------------------------------------------------------------
-- Diseño v0.74.0 (12-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» cargado «hasta el cierre»:
--   1. la ficha de costo 2026: tasas 2,20 / 1,52 / 0,30 / 2,20 / 2,50 y estándar por caja 32,485 / 34,1767 / 35,01;
--   2. enero y febrero no tienen subactividad (las fases 95 y 96 siguen igual); febrero: precio de la verdura del verde
--      120,00 y merma anormal 140,00;
--   3. marzo: subactividad 100 / 198 / 116 / 100 / 125 = 639 (norma 4.ª.2.b), coste por caja R 32,755 y P 35,31, V 10.294;
--      desviaciones: precio del aceite 210 (108 / 72 / 30), cantidad del vinagre 5, conversión 0; real − estándar =
--      desviación en R y P; incurrido 26.941 + en curso inicial 625 = terminado 26.927 + subactividad 639; cuadre 29.241;
--   4. no se cierra marzo con febrero abierto (marzo se calcula con febrero cerrado: de él salen la producción en curso
--      y el almacén iniciales);
--   5. el cierre de marzo: 712 / 350 por 1.299,49 y 710 / 330 por 625; almacén 3.365,20; PyG de marzo 21.034,51;
--   6. la ficha la escribe solo quien puede escribir en la empresa; otro usuario no la lee (RLS); el modo «completo»
--      deja marzo en borrador; el borrado completo deja 0 filas.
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

-- ---------- El caso, hasta el cierre: enero, febrero y marzo en borrador ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'until_closing');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e),
    ('J', (select id from erp.cost_months where company_id = e and year = 2026 and month = 1)),
    ('F', (select id from erp.cost_months where company_id = e and year = 2026 and month = 2)),
    ('M', (select id from erp.cost_months where company_id = e and year = 2026 and month = 3));
  assert (select count(*) from erp.cost_months where company_id = e and status = 'draft') = 4, 'enero, febrero, marzo y abril, en borrador';   -- v0.80.0: + abril
  assert (select jsonb_object_agg(code, normal_capacity) from erp.cost_centers where company_id = e and normal_capacity is not null)
       = '{"01": 1000, "02": 2500, "03": 10000, "04": 850, "05": 850}'::jsonb, 'capacidades normales del §3.1';
  -- fijo o variable (§2.2): mano de obra, amortización, jefe de planta y seguro, fijos; agua, energía y otros, variables
  assert not exists (select 1 from erp.cost_inputs where company_id = e and concept <> 'material' and behavior is null), 'toda la conversión, marcada';
  assert not exists (select 1 from erp.cost_inputs where company_id = e and concept = 'material' and behavior is not null), 'el material, sin marcar';
  assert (select bool_and(behavior = 'fixed') from erp.cost_inputs where company_id = e and (account in ('64', '681', '625'))), 'fijos: 64, 681 y 625';
  assert (select bool_and(behavior = 'variable') from erp.cost_inputs where company_id = e and account = '628'), 'variables: 628';
end $$;

-- ---------- 1. La ficha de costo 2026 (§3.1 y §3.2) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); s jsonb; begin
  s := erp.cost_standard_sheet(e, 2026);
  assert (select jsonb_object_agg(x->>'center', (x->>'rate')::numeric) from jsonb_array_elements(s->'rates') x)
       = '{"01": 2.20, "02": 1.52, "03": 0.30, "04": 2.20, "05": 2.50}'::jsonb, 'tasas estándar a capacidad normal: ' || (s->'rates')::text;
  assert (select (x->>'fixed_rate')::numeric from jsonb_array_elements(s->'rates') x where x->>'center' = '02') = 1.32, 'CC 02: parte fija 3.300 / 2.500 = 1,32';
  assert (select (x->>'per_box')::numeric from jsonb_array_elements(s->'products') x where x->>'product' = 'R') = 32.485, 'R: 32,485 por caja';
  assert (select round((x->>'per_box')::numeric, 4) from jsonb_array_elements(s->'products') x where x->>'product' = 'V') = 34.1767, 'V: 34,1767 por caja';
  assert (select (x->>'per_box')::numeric from jsonb_array_elements(s->'products') x where x->>'product' = 'P') = 35.01, 'P: 35,01 por caja';
  -- por centro (R): 6,50 / 12,885 / 7,20 / 3,40 / 2,50
  assert (select jsonb_object_agg(c->>'center', (c->>'total')::numeric) from jsonb_array_elements(s->'products') x, jsonb_array_elements(x->'centers') c
          where x->>'product' = 'R') = '{"01": 6.50, "02": 12.885, "03": 7.20, "04": 3.40, "05": 2.50}'::jsonb, 'R por centro';
  assert (select (c->>'materials')::numeric from jsonb_array_elements(s->'products') x, jsonb_array_elements(x->'centers') c
          where x->>'product' = 'P' and c->>'center' = '02') = 9.15, 'P: aceite, vinagre y especias 9,15';
  assert (select (l->>'amount')::numeric from jsonb_array_elements(s->'lines') l
          where l->>'product' = 'R' and l->>'center' = '02' and l->>'kind' = 'conversion') = 4.56, '02 · conversión 3 kg × 1,52 = 4,56';
  assert s->'years' = '[2026]'::jsonb, 'una ficha: 2026';
end $$;

-- ---------- 2. Enero y febrero: sin subactividad; las cifras de las capas 1 y 2 ----------
do $$ declare j uuid := (select v from public.ctx where k = 'J'); f uuid := (select v from public.ctx where k = 'F'); c jsonb; begin
  c := erp.cost_month_calc(j);
  assert (c#>>'{totals,subactivity}')::numeric = 0, 'enero: sin subactividad';
  assert (select bool_and((x->>'activity')::numeric >= (x->>'capacity')::numeric) from jsonb_array_elements(c->'subactivity') x), 'enero: actividad ≥ capacidad';
  assert (select jsonb_object_agg(x->>'center', (x->>'activity')::numeric) from jsonb_array_elements(c->'subactivity') x)
       = '{"01": 1100, "02": 2700, "03": 10800, "04": 900, "05": 900}'::jsonb, 'enero: actividades de la tabla 3.1';
  assert (c#>>'{products,1,per_box}')::numeric = 33.85 and (c#>>'{destination,difference}')::numeric = 0, 'enero: V 33,85 como en la fase 95';
  c := erp.cost_month_calc(f);
  assert (c#>>'{totals,subactivity}')::numeric = 0, 'febrero: sin subactividad';
  assert (select jsonb_object_agg(x->>'center', (x->>'activity')::numeric) from jsonb_array_elements(c->'subactivity') x)
       = '{"01": 1100, "02": 2600, "03": 10200, "04": 850, "05": 850}'::jsonb, 'febrero: actividades de la tabla 3.1 (CC 04 y 05, justo en la capacidad)';
  assert (c#>>'{products,1,per_box}')::numeric = 34.10 and (c#>>'{destination,difference}')::numeric = 0, 'febrero: V 34,10 como en la fase 96';
  -- el análisis de febrero (§3.6): precio de la verdura del verde y rendimiento por la merma anormal
  assert (select (x->>'amount')::numeric from jsonb_array_elements(c#>'{variances,lines}') x
          where x->>'product' = 'V' and x->>'center' = '01' and x->>'type' = 'price') = 120, 'febrero: (4,30 − 4,00) × 400 = 120,00';
  assert (select (x->>'amount')::numeric from jsonb_array_elements(c#>'{variances,lines}') x
          where x->>'product' = 'V' and x->>'center' = '01' and x->>'type' = 'yield') = 140, 'febrero: merma anormal 140,00';
  assert (select (x->>'yield')::numeric from jsonb_array_elements(c#>'{variances,by_product}') x where x->>'product' = 'V') = 140, 'V: rendimiento 140';
  assert (select bool_and((x->>'check')::numeric = 0) from jsonb_array_elements(c#>'{variances,standard}') x),
    'febrero: real + en curso + merma anormal = estándar + desviaciones';
end $$;

-- ---------- 3. No se cierra marzo con febrero abierto (y se cierran enero y febrero) ----------
do $$ declare j uuid := (select v from public.ctx where k = 'J'); f uuid := (select v from public.ctx where k = 'F'); m uuid := (select v from public.ctx where k = 'M'); begin
  assert public.falla(format('select erp.close_cost_month(%L)', m), 'earlier costing month is still open'), 'no se cierra marzo con enero y febrero abiertos';
  perform erp.close_cost_month(j);
  assert public.falla(format('select erp.close_cost_month(%L)', m), 'earlier costing month is still open'), 'no se cierra marzo con febrero abierto';
  perform erp.close_cost_month(f);
  assert public.pyg((select v from public.ctx where k = 'E'), '2026-02-01', '2026-02-28') = 22236.44, 'febrero: PyG 22.236,44 como en la fase 96';
end $$;

-- ---------- 4. Marzo (con febrero cerrado): las cifras del §3 ----------
do $$ declare m uuid := (select v from public.ctx where k = 'M'); c jsonb; s jsonb; begin
  c := erp.cost_month_calc(m);
  -- subactividad (§3.4)
  assert (select jsonb_object_agg(x->>'center', (x->>'subactivity')::numeric) from jsonb_array_elements(c->'subactivity') x)
       = '{"01": 100, "02": 198, "03": 116, "04": 100, "05": 125}'::jsonb, 'subactividad 100 / 198 / 116 / 100 / 125: ' || (c->'subactivity')::text;
  assert (c#>>'{totals,subactivity}')::numeric = 639, 'subactividad total 639,00';
  assert (select jsonb_object_agg(x->>'center', (x->>'activity')::numeric) from jsonb_array_elements(c->'subactivity') x)
       = '{"01": 950, "02": 2350, "03": 9600, "04": 800, "05": 800}'::jsonb, 'actividad de marzo (CC 02: 2.300 nuevos + 50 que faltaban)';
  assert (select jsonb_object_agg(x->>'center', (x->>'absorbed')::numeric) from jsonb_array_elements(c->'subactivity') x)
       = '{"01": 2090, "02": 3572, "03": 2880, "04": 1760, "05": 2000}'::jsonb, 'conversión que entra en el coste';
  assert (select bool_and((x->>'rate')::numeric = case x->>'center' when '01' then 2.20 when '02' then 1.52 when '03' then 0.30 when '04' then 2.20 else 2.50 end)
          from jsonb_array_elements(c->'subactivity') x), 'la tasa resultante es la estándar';
  -- coste real (§3.5)
  assert (c#>>'{products,0,per_box}')::numeric = 32.755 and (c#>>'{products,2,per_box}')::numeric = 35.31, 'R 32,755 y P 35,31 por caja';
  assert (c#>>'{products,0,cost}')::numeric = 13102 and (c#>>'{products,1,cost}')::numeric = 10294
     and (c#>>'{products,2,cost}')::numeric = 3531, 'coste de producción 13.102 / 10.294 / 3.531';
  select jsonb_agg((x->>'accumulated')::numeric order by (x->>'step')::int) into s from jsonb_array_elements(c->'steps') x where x->>'product' = 'V';
  assert s = '[2170, 6364, 8524, 9544, 10294]'::jsonb, 'V fase a fase: ' || s::text;
  select x into s from jsonb_array_elements(c->'steps') x where x->>'product' = 'V' and x->>'center' = '02';
  assert (s->>'conversion')::numeric = 1292 and (s->>'materials')::numeric = 2277 and (s->>'open_wip')::numeric = 625,
    'V en el 02: conversión 1.292 (850 kg de trabajo), material 2.277 y en curso de febrero 625';
  select jsonb_agg((x->>'accumulated')::numeric order by (x->>'step')::int) into s from jsonb_array_elements(c->'steps') x where x->>'product' = 'R';
  assert s = '[2600, 7862, 10742, 12102, 13102]'::jsonb, 'R fase a fase: ' || s::text;
  -- dónde ha ido el coste (incurrido 26.941 + en curso inicial 625 = terminado 26.927 + subactividad 639)
  assert (c#>>'{destination,incurred}')::numeric = 26941 and (c#>>'{destination,finished}')::numeric = 26927
     and (c#>>'{destination,subactivity}')::numeric = 639 and (c#>>'{destination,wip_opening}')::numeric = 625
     and (c#>>'{destination,difference}')::numeric = 0, 'incurrido 26.941 + 625 = 26.927 + 639';
  assert (c#>>'{totals,materials}')::numeric + (c#>>'{totals,conversion}')::numeric + (c#>>'{totals,overhead}')::numeric = 26941
     and (c#>>'{totals,materials}')::numeric = 14000, 'material 14.000 + conversión 12.941';
  -- cuadre (§3.7)
  assert (c#>>'{totals,financial}')::numeric = 29241 and (c#>>'{totals,difference}')::numeric = 0 and (c->>'balanced')::boolean, 'cuadre 29.241, diferencia 0';
  assert (select jsonb_object_agg(b->>'account', (b->>'financial')::numeric) from jsonb_array_elements(c->'balance') b)
       = '{"601": 10160, "602": 3840, "64": 12675, "628": 916, "681": 900, "625": 450, "623": 300}'::jsonb, 'el grupo 6 de marzo por cuenta';
  -- desviaciones (§3.6)
  assert (select jsonb_object_agg(x->>'product', (x->>'amount')::numeric) from jsonb_array_elements(c#>'{variances,lines}') x
          where x->>'type' = 'price' and x->>'concept' = 'Aceite') = '{"R": 108, "V": 72, "P": 30}'::jsonb, 'precio del aceite 108 / 72 / 30';
  assert (select sum((x->>'amount')::numeric) from jsonb_array_elements(c#>'{variances,lines}') x where x->>'type' = 'price') = 210, 'precio: 210 en total';
  assert (select jsonb_agg(jsonb_build_array(x->>'product', x->>'concept', (x->>'amount')::numeric)) from jsonb_array_elements(c#>'{variances,lines}') x
          where x->>'type' = 'quantity' and (x->>'amount')::numeric <> 0) = '[["V", "Vinagre", 5.00]]'::jsonb, 'cantidad: solo el vinagre del verde, 5,00';
  assert (select (x->>'std_qty')::numeric from jsonb_array_elements(c#>'{variances,lines}') x
          where x->>'type' = 'quantity' and x->>'product' = 'V' and x->>'concept' = 'Vinagre') = 80, 'norma 0,10 × 800 kg = 80 kg';
  assert (select bool_and((x->>'amount')::numeric = 0) from jsonb_array_elements(c#>'{variances,lines}') x where x->>'type' = 'conversion'), 'conversión: 0 en todos';
  assert (select jsonb_object_agg(x->>'product', (x->>'total')::numeric) from jsonb_array_elements(c#>'{variances,by_product}') x)
       = '{"R": 108, "V": 77, "P": 30}'::jsonb, 'por producto: 108 / 77 / 30';
  assert (select jsonb_object_agg(x->>'center', (x->>'total')::numeric) from jsonb_array_elements(c#>'{variances,by_center}') x)
       = '{"01": 0, "02": 215, "03": 0, "04": 0, "05": 0}'::jsonb, 'por centro: CC 02 215, el resto 0';
  assert (select (x->>'price')::numeric = 210 and (x->>'quantity')::numeric = 5 from jsonb_array_elements(c#>'{variances,by_center}') x
          where x->>'center' = '02'), 'CC 02: precio 210 + cantidad 5';
  assert (c#>>'{variances,total}')::numeric = 215, 'desviación total 215,00';
  -- real − estándar = desviaciones (§3.6, comprobaciones)
  assert (select (x->>'real')::numeric - (x->>'std_cost')::numeric from jsonb_array_elements(c#>'{variances,standard}') x where x->>'product' = 'R') = 108,
    'R: 13.102 − 400 × 32,485 = 108';
  assert (select (x->>'real')::numeric - (x->>'std_cost')::numeric from jsonb_array_elements(c#>'{variances,standard}') x where x->>'product' = 'P') = 30,
    'P: 3.531 − 100 × 35,01 = 30';
  assert (select (x->>'per_box_difference')::numeric from jsonb_array_elements(c#>'{variances,standard}') x where x->>'product' = 'R') = 0.27,
    'el mojo rojo, 0,27 €/caja más que su ficha';
  assert (select (x->>'std_work')::numeric = 9592 and (x->>'opening_wip')::numeric = 625 and (x->>'variance')::numeric = 77
          from jsonb_array_elements(c#>'{variances,standard}') x where x->>'product' = 'V'), 'V: 10.294 − (625 + 9.592) = 77';
  assert (select bool_and((x->>'check')::numeric = 0) from jsonb_array_elements(c#>'{variances,standard}') x), 'marzo: check 0 en los tres';
  assert (c#>>'{month,previous_closed}')::boolean, 'febrero cerrado: la producción en curso y el almacén iniciales ya cuentan';
end $$;

-- ---------- 5. El cierre de marzo (§3.7) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m uuid := (select v from public.ctx where k = 'M'); r jsonb; c jsonb; a uuid; b uuid; begin
  c := erp.cost_month_calc(m);
  assert public.pyg(e, '2026-03-01', '2026-03-31') = 22959, 'antes del cierre: ventas 52.200 − grupo 6 29.241';
  r := erp.close_cost_month(m);
  assert (r->>'amount')::numeric = -1299.49 and (r->>'wip_amount')::numeric = -625, 'variaciones −1.299,49 y −625,00';
  a := (select close_entry_id from erp.cost_months where id = m);
  b := (select wip_entry_id from erp.cost_months where id = m);
  assert public.mov(a, '712') = 1299.49 and public.mov(a, '350') = -1299.49, '712 al Debe y 350 al Haber 1.299,49';
  assert public.mov(b, '710') = 625 and public.mov(b, '330') = -625, '710 al Debe y 330 al Haber 625,00';
  assert (select posting_date from erp.journal_entries where id = a) = '2026-03-31', 'el 31-03-2026';
  assert (select jsonb_object_agg(p.code, v.closing_value) from erp.cost_valuations v join erp.cost_products p on p.id = v.product_id where v.month_id = m)
       = '{"R": 1633.43, "V": 1028.77, "P": 703.00}'::jsonb, 'almacén final R 1.633,43 · V 1.028,77 · P 703,00';
  assert (select sum(closing_value) from erp.cost_valuations where month_id = m) = 3365.20, 'almacén final 3.365,20';
  assert (select jsonb_object_agg(p.code, v.closing_boxes) from erp.cost_valuations v join erp.cost_products p on p.id = v.product_id where v.month_id = m)
       = '{"R": 50, "V": 30, "P": 20}'::jsonb, 'cajas finales 50 / 30 / 20';
  assert not exists (select 1 from erp.cost_wip where month_id = m), 'sin producción en curso a fin de marzo';
  -- la PyG: ventas − grupo 6 − 1.299,49 − 625 = ventas − coste de lo vendido − subactividad − administración
  assert public.pyg(e, '2026-03-01', '2026-03-31') = 21034.51, 'la PyG de marzo da 21.034,51';
  assert round(52200 - (13102 + 10294 + 3531 + 4664.69 - 3365.20) - 639 - 2300, 2) = 21034.51, 'coste de lo vendido 28.226,49';
  assert (select status from erp.case_progress(e) where n = 23) = 'done', 'el paso 23 del caso, hecho';
  -- reabrir marzo anula los dos asientos y se puede cerrar otra vez con las mismas cifras
  perform erp.reopen_cost_month(m);
  assert public.pyg(e, '2026-03-01', '2026-03-31') = 22959, 'reabierto: vuelve a 22.959';
  perform erp.close_cost_month(m);
  assert public.pyg(e, '2026-03-01', '2026-03-31') = 21034.51, 'cerrado otra vez: 21.034,51';
end $$;

-- ---------- 6. Permisos, el modo completo y el borrado ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  -- la ficha se puede cambiar (una vez al año): quien escribe en la empresa
  perform erp.save_cost_standards(jsonb_build_object('company_id', e, 'year', 2027,
    'rates', '[{"center": "05", "fixed_cost": 1000, "variable_rate": 0}]'::jsonb,
    'lines', '[{"product": "R", "center": "05", "kind": "conversion", "unit": "box", "norm": 1}]'::jsonb));
  assert (select (x->>'per_box')::numeric from jsonb_array_elements(erp.cost_standard_sheet(e, 2027)->'products') x) = round(1000 / 850.0, 6), 'ficha 2027';
  assert (select count(*) from erp.cost_standards where company_id = e and year = 2026) = 36, 'la de 2026 no se toca';
  assert public.falla(format('select erp.save_cost_standards(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2027,
    'lines', '[{"product": "R", "center": "02", "kind": "material", "concept": "Aceite", "norm": 1}]'::jsonb)), 'standard price'), 'un material sin precio estándar, no';
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert not exists (select 1 from erp.cost_standards where company_id = e), 'RLS: ficha';
  assert not exists (select 1 from erp.cost_standard_rates where company_id = e), 'RLS: tasas';
  assert public.falla(format('select erp.cost_standard_sheet(%L, 2026)', e), 'not found'), 'no lee la ficha de otro';
  assert public.falla(format('select erp.save_cost_standards(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'rates', '[]'::jsonb)), 'permission'),
    'no escribe la ficha de otro';
  assert public.falla(format('select erp.cost_case_salsas_standards(%L)', e), 'permission'), 'no carga la ficha del caso en lo de otro';
  assert public.falla('insert into erp.cost_standards (company_id, year, product_id, center_id, kind, concept, norm) values (gen_random_uuid(), 2026, gen_random_uuid(), gen_random_uuid(), ''material'', ''x'', 1)',
    'permission denied'), 'sin escritura directa';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('C', e);
  assert (select status from erp.cost_months where company_id = e and month = 3) = 'draft', 'completo: marzo en borrador';
  assert (select count(*) from erp.cost_months where company_id = e and status = 'closed') = 2, 'completo: enero y febrero cerrados';
  assert (select count(*) from erp.case_progress(e) where status = 'done') = 43, 'completo: 43 pasos hechos (falta cerrar marzo; el parte de abril y los vales y el recuento de mayo son analisis)'; -- v0.77.0: + nomina de abril; v0.79.0: + baja de Luis; v0.80.0: + compras, suministros y amortizacion de abril; v0.81.0: + compras de aceite y cierre de almacen de mayo; v0.89.0: + las 4 inversiones de junio a octubre (pasos 38 a 41; el 42, el cierre, lo hace quien estudia); v0.90.0: + el inmovilizado del segundo semestre (pasos 43 a 47; el 48 y el 49, del cierre, los hace quien estudia); v0.91.0: + la moneda extranjera (pasos 50 a 54; el 55, del cierre, lo hace quien estudia)
  perform erp.close_cost_month((select id from erp.cost_months where company_id = e and month = 3));
  assert public.pyg(e, '2026-03-01', '2026-03-31') = 21034.51, 'completo: cerrar marzo da 21.034,51';
end $$;

reset role;
do $$ declare e uuid; n int; t text; begin
  foreach e in array array[(select v from public.ctx where k = 'E'), (select v from public.ctx where k = 'C')] loop
    while erp.purge_company_step(e, 5000) > 0 loop end loop;
    perform erp.purge_company_step(e, 5000);
    foreach t in array array['cost_centers', 'cost_products', 'cost_months', 'cost_inputs', 'cost_flows', 'cost_sales', 'cost_valuations',
                             'cost_wip', 'cost_standards', 'cost_standard_rates'] loop
      execute format('select count(*) from erp.%I where company_id = %L', t, e) into n;
      assert n = 0, 'borrado: ' || t;
    end loop;
    assert not exists (select 1 from erp.companies where id = e), 'la empresa, borrada';
  end loop;
end $$;

\echo 'FASE 97 OK · Costes III'
