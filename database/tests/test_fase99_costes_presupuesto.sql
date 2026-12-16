-- =====================================================================
-- PRUEBAS FASE 99 · Costes V: presupuesto anual y presupuesto frente a real (migración 0115 · v0.76.0 · ADR 0087)
-- ---------------------------------------------------------------------
-- Diseño v0.76.0 (13-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» en modo «completo» (enero y febrero
-- cerrados, marzo en borrador) y su presupuesto 2026 aprobado:
--   1. el presupuesto: 53.100 / 36.850,50 / 22.525,50 al mes y 637.200 / 442.206 / 270.306 al año, guardado por mes;
--   2. marzo frente a real: precio 0, volumen −433,54, mezcla −195,26 (R +1.036,54 · V +149,75 · P −1.381,55),
--      costes −215, fijos 0; total −843,80 = 21.681,70 − 22.525,50 (diferencia 0);
--   3. el acumulado: los meses abiertos no entran (con marzo en borrador, solo enero y febrero);
--   4. un presupuesto aprobado no se edita sin volverlo a borrador; con un precio distinto sale la desviación de precio;
--      el céntimo del redondeo lo absorbe el último producto de la mezcla y la suma sigue cuadrando;
--   5. crear un presupuesto nuevo (productos de la ficha y fijos del último mes);
--   6. AF-79: el alquiler de fábrica (621), fijo por defecto, y el aviso al cambiar una cuenta de fábrica;
--   7. RLS: otra empresa no lee el presupuesto; el borrado completo deja 0 filas.
-- El «copiar a todos los meses» y los pasos de la cascada los comprueba Vitest (tests/budget.test.js).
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
-- Un dato de un producto del reparto
create or replace function public.prod(r jsonb, p text, k text) returns numeric language sql as $$
  select (x->>k)::numeric from jsonb_array_elements(r->'products') x where x->>'product' = p;
$$;
grant execute on function public.prod(jsonb, text, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- El caso, completo, con su presupuesto 2026 ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e), ('M', (select id from erp.cost_months where company_id = e and year = 2026 and month = 3)),
    ('B', (select id from erp.budgets where company_id = e and year = 2026));
  assert (select status from erp.budgets where company_id = e and year = 2026) = 'approved', 'el presupuesto 2026, aprobado';
end $$;

-- ---------- 1. El presupuesto (§3.1) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); b uuid := (select v from public.ctx where k = 'B'); r jsonb; g jsonb; begin
  -- guardado por mes (no un total anual): 12 meses × 3 productos y 12 × 5 cuentas
  assert (select count(*) from erp.budget_sales where budget_id = b) = 36, 'ventas: 12 meses × 3 productos';
  assert (select count(*) from erp.budget_fixed where budget_id = b) = 60, 'fijos: 12 meses × 5 cuentas';
  r := erp.budget_pyg(b, 3);
  assert (r->>'boxes')::numeric = 850 and (r->>'sales')::numeric = 53100, 'marzo: 850 cajas y ventas 53.100: ' || r::text;
  assert public.prod(r, 'R', 'sales') = 24000 and public.prod(r, 'V', 'sales') = 18600 and public.prod(r, 'P', 'sales') = 10500,
    'ventas 24.000 / 18.600 / 10.500';
  assert public.prod(r, 'R', 'margin_box') = 41.955 and public.prod(r, 'V', 'margin_box') = 42.43 and public.prod(r, 'P', 'margin_box') = 48.93,
    'margen por caja (estándar) 41,955 / 42,43 / 48,93';
  assert public.prod(r, 'R', 'margin') = 16782 and public.prod(r, 'V', 'margin') = 12729 and public.prod(r, 'P', 'margin') = 7339.50,
    'margen 16.782 / 12.729 / 7.339,50';
  assert (r->>'margin')::numeric = 36850.50, 'margen de contribución 36.850,50';
  assert (r->>'fixed')::numeric = 14325, 'fijos 14.325';
  assert (r->>'result')::numeric = 22525.50, 'resultado presupuestado 22.525,50 al mes';
  r := erp.budget_pyg(b, null);
  assert (r->>'boxes')::numeric = 10200 and (r->>'sales')::numeric = 637200, 'año: 10.200 cajas y ventas 637.200';
  assert (r->>'margin')::numeric = 442206 and (r->>'fixed')::numeric = 171900, 'año: margen 442.206 y fijos 171.900';
  assert (r->>'result')::numeric = 270306, 'año: resultado 270.306';
  -- la pantalla: 12 meses iguales y el total
  g := erp.budget_get(e, null);
  assert (g#>>'{budget,status}') = 'approved' and jsonb_array_length(g->'months') = 12, 'la pantalla trae los 12 meses';
  assert (select bool_and((x->>'result')::numeric = 22525.50) from jsonb_array_elements(g->'months') x), 'los 12 meses, 22.525,50';
  assert (g#>>'{year_total,result}')::numeric = 270306, 'y el año';
end $$;

-- ---------- 2. Marzo: presupuesto frente a real (§3.2) ----------
do $$ declare r jsonb := erp.budget_vs_actual((select v from public.ctx where k = 'M')); begin
  assert (r->>'has_budget')::boolean and r#>>'{budget_info,status}' = 'approved', 'con el presupuesto aprobado';
  assert (r#>>'{budget,boxes}')::numeric = 850 and (r#>>'{actual,boxes}')::numeric = 840, 'cajas 850 / 840';
  assert (r#>>'{budget,sales}')::numeric = 53100 and (r#>>'{actual,sales}')::numeric = 52200, 'ventas 53.100 / 52.200';
  assert (r#>>'{budget,margin}')::numeric = 36850.50 and (r#>>'{actual,margin}')::numeric = 36221.70, 'margen 36.850,50 / 36.221,70';
  assert (r#>>'{actual,variances}')::numeric = 215, 'desviaciones de coste 215';
  assert (r#>>'{budget,fixed}')::numeric = 14325 and (r#>>'{actual,fixed}')::numeric = 14325, 'fijos 14.325 / 14.325';
  assert (r#>>'{budget,result}')::numeric = 22525.50 and (r#>>'{actual,result}')::numeric = 21681.70, 'resultado 22.525,50 / 21.681,70';
  assert (r#>>'{budget,average_margin}')::numeric = 43.3535, 'margen medio presupuestado 36.850,50 / 850 = 43,3535';
  assert (r#>>'{partition,price}')::numeric = 0, 'precio 0 (se vendió al precio previsto)';
  assert (r#>>'{partition,volume}')::numeric = -433.54, 'volumen −10 × 43,3535 = −433,54';
  assert (r#>>'{partition,mix}')::numeric = -195.26, 'mezcla −195,26';
  assert public.prod(r, 'R', 'mix') = 1036.54 and public.prod(r, 'V', 'mix') = 149.75 and public.prod(r, 'P', 'mix') = -1381.55,
    'mezcla R +1.036,54 · V +149,75 · P −1.381,55: ' || (r->'products')::text;
  assert public.prod(r, 'R', 'expected_boxes') = 395.29 and public.prod(r, 'V', 'expected_boxes') = 296.47
     and public.prod(r, 'P', 'expected_boxes') = 148.24, 'con el peso presupuestado tocaba 395,29 / 296,47 / 148,24';
  assert (r#>>'{partition,costs}')::numeric = -215, 'costes −215 (aceite 210 + vinagre 5)';
  assert (r#>>'{partition,fixed}')::numeric = 0, 'fijos 0';
  assert (r#>>'{partition,total}')::numeric = -843.80 and (r#>>'{partition,difference}')::numeric = -843.80, 'total −843,80';
  assert (r#>>'{partition,check}')::numeric = 0 and (r#>>'{partition,mix_rounding}')::numeric = 0, 'diferencia 0, sin céntimo que absorber';
  assert (select bool_and((x->>'effect')::numeric = 0) from jsonb_array_elements(r->'fixed_lines') x)
     and jsonb_array_length(r->'fixed_lines') = 5, 'los fijos, cuenta a cuenta, sin diferencia';
end $$;

-- ---------- 3. El acumulado: solo los meses cerrados ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m uuid := (select v from public.ctx where k = 'M'); r jsonb; y jsonb; begin
  r := erp.budget_vs_actual(m);
  y := r->'ytd';
  assert y->'months' = '[1, 2]'::jsonb, 'marzo en borrador no entra en el acumulado: ' || (y->'months')::text;
  assert (y#>>'{budget,result}')::numeric = 45051, 'presupuesto de enero y febrero 2 × 22.525,50';
  assert (y#>>'{actual,result}')::numeric = 18932.15 + 21880.90, 'real de enero y febrero';
  assert (y#>>'{partition,check}')::numeric = 0, 'el acumulado cuadra (diferencia 0)';
  assert (y#>>'{partition,total}')::numeric = (y#>>'{partition,price}')::numeric + (y#>>'{partition,volume}')::numeric
       + (y#>>'{partition,mix}')::numeric + (y#>>'{partition,costs}')::numeric + (y#>>'{partition,fixed}')::numeric, 'la suma de las causas';
  assert (y#>>'{partition,fixed}')::numeric = -425, 'enero tuvo 425 € más de fijos de lo presupuestado';
  -- enero, por su cuenta: solo él en el acumulado
  r := erp.budget_vs_actual((select id from erp.cost_months where company_id = e and month = 1));
  assert r#>'{ytd,months}' = '[1]'::jsonb and (r#>>'{partition,check}')::numeric = 0, 'enero: solo enero';
  -- al cerrar marzo, entra
  perform erp.close_cost_month(m);
  y := erp.budget_vs_actual(m)->'ytd';
  assert y->'months' = '[1, 2, 3]'::jsonb, 'marzo cerrado entra';
  assert (y#>>'{budget,result}')::numeric = 67576.50, 'presupuesto de tres meses 3 × 22.525,50';
  assert (y#>>'{actual,result}')::numeric = 18932.15 + 21880.90 + 21681.70, 'real de tres meses';
  assert (y#>>'{partition,check}')::numeric = 0, 'y sigue cuadrando';
  assert (erp.budget_vs_actual(m)#>>'{partition,total}')::numeric = -843.80, 'el mes, igual cerrado';
end $$;

-- ---------- 4. Aprobado no se edita; desviación de precio; el céntimo de la mezcla ----------
do $$ declare b uuid := (select v from public.ctx where k = 'B'); m uuid := (select v from public.ctx where k = 'M'); r jsonb; s jsonb; begin
  assert public.falla(format('select erp.save_budget(%L::jsonb)', jsonb_build_object('budget_id', b, 'fixed', '[]'::jsonb)), 'approved'),
    'aprobado: no se edita';
  -- volver a borrador, cambiar el precio del verde en marzo (61 €) y aprobar otra vez
  perform erp.set_budget_status(jsonb_build_object('budget_id', b, 'status', 'draft'));
  select jsonb_agg(jsonb_build_object('month', s.month, 'product', p.code, 'boxes', s.boxes,
           'price', case when s.month = 3 and p.code = 'V' then 61 else s.price end))
  into s from erp.budget_sales s join erp.cost_products p on p.id = s.product_id where s.budget_id = b;
  perform erp.save_budget(jsonb_build_object('budget_id', b, 'sales', s));
  perform erp.set_budget_status(jsonb_build_object('budget_id', b, 'status', 'approved'));
  r := erp.budget_vs_actual(m);
  assert (r#>>'{partition,price}')::numeric = 300, 'precio: (62 − 61) × 300 cajas = +300 (favorable)';
  assert public.prod(r, 'V', 'price_effect') = 300, 'del verde';
  assert (r#>>'{budget,result}')::numeric = 22225.50, 'presupuesto de marzo 22.525,50 − 300';
  assert (r#>>'{partition,check}')::numeric = 0 and (r#>>'{partition,total}')::numeric = -543.80, 'total −543,80, diferencia 0';

  -- el céntimo: con R 395, V 295 y P 146 en marzo el redondeo deja 0,01 que absorbe el picón (el último)
  perform erp.set_budget_status(jsonb_build_object('budget_id', b, 'status', 'draft'));
  select jsonb_agg(jsonb_build_object('month', s.month, 'product', p.code, 'price', case when p.code = 'V' then 62 else s.price end,
           'boxes', case when s.month <> 3 then s.boxes when p.code = 'R' then 395 when p.code = 'V' then 295 else 146 end))
  into s from erp.budget_sales s join erp.cost_products p on p.id = s.product_id where s.budget_id = b;
  perform erp.save_budget(jsonb_build_object('budget_id', b, 'sales', s));
  r := erp.budget_vs_actual(m);
  assert (r#>>'{partition,mix_rounding}')::numeric = 0.01, 'el redondeo deja un céntimo: ' || (r->'partition')::text;
  assert public.prod(r, 'P', 'mix_rounding') = 0.01, 'lo absorbe el último producto (el picón)';
  assert (r#>>'{partition,mix}')::numeric = public.prod(r, 'R', 'mix') + public.prod(r, 'V', 'mix') + public.prod(r, 'P', 'mix'),
    'la mezcla es la suma de sus productos';
  assert (r#>>'{partition,check}')::numeric = 0, 'y la suma cuadra con diferencia 0';
  assert r#>>'{budget_info,status}' = 'draft', 'en borrador, se compara igual (la pantalla lo avisa)';
  -- dejarlo como estaba
  select jsonb_agg(jsonb_build_object('month', s.month, 'product', p.code, 'price', s.price,
           'boxes', case when p.code = 'R' then 400 when p.code = 'V' then 300 else 150 end))
  into s from erp.budget_sales s join erp.cost_products p on p.id = s.product_id where s.budget_id = b;
  perform erp.save_budget(jsonb_build_object('budget_id', b, 'sales', s));
  perform erp.set_budget_status(jsonb_build_object('budget_id', b, 'status', 'approved'));
  assert (erp.budget_vs_actual(m)#>>'{partition,total}')::numeric = -843.80, 'otra vez −843,80';
  -- validaciones
  assert public.falla(format('select erp.set_budget_status(%L::jsonb)', jsonb_build_object('budget_id', b, 'status', 'closed')), 'draft or approved'),
    'borrador o aprobado';
end $$;
-- ni siquiera sin pasar por las funciones: el disparador lo impide
reset role;
do $$ declare b uuid := (select v from public.ctx where k = 'B'); begin
  assert public.falla(format('update erp.budget_sales set boxes = 1 where budget_id = %L', b), 'approved'), 'disparador: aprobado no se edita';
  assert public.falla(format('delete from erp.budget_fixed where budget_id = %L', b), 'approved'), 'ni se borran sus líneas';
end $$;
set role authenticated;

-- ---------- 5. Crear un presupuesto nuevo ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); b uuid; r jsonb; begin
  b := erp.create_budget(jsonb_build_object('company_id', e, 'year', 2027));
  assert (select status from erp.budgets where id = b) = 'draft', 'nace en borrador';
  r := erp.budget_pyg(b, 1);
  -- v0.80.0: el último mes es abril, con la mano de obra de la nómina (14.019,41) + 681 900 + 625 450 + 623 300
  assert (r->>'boxes')::numeric = 0 and (r->>'fixed')::numeric = 15669.41, 'sin cajas y con los fijos del último mes (15.669,41): ' || (r->>'fixed');
  assert public.prod(r, 'P', 'price') = 70, 'a su precio de venta';
  assert public.falla(format('select erp.create_budget(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2027)), 'already exists'),
    'uno por año';
  assert public.falla(format('select erp.set_budget_status(%L::jsonb)', jsonb_build_object('budget_id', b, 'status', 'approved')), 'no sales'),
    'sin ventas no se aprueba';
  assert public.falla(format('select erp.save_budget(%L::jsonb)', jsonb_build_object('budget_id', b,
    'sales', '[{"month": 13, "product": "R", "boxes": 1, "price": 1}]'::jsonb)), 'from 1 to 12'), 'meses del 1 al 12';
  assert public.falla(format('select erp.save_budget(%L::jsonb)', jsonb_build_object('budget_id', b,
    'sales', '[{"month": 1, "product": "R", "boxes": -1, "price": 1}]'::jsonb)), 'negative'), 'sin cajas negativas';
  assert jsonb_array_length(erp.budget_get(e, null)->'years') = 2, 'dos años con presupuesto';
end $$;

-- ---------- 6. AF-79: el alquiler de fábrica, fijo; aviso al cambiar una cuenta de fábrica ----------
reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert erp.expense_behaviour_of(e, 'factory', '621') = 'fixed', 'fábrica: el alquiler (621), fijo por defecto';
  assert erp.expense_behaviour_of(e, 'factory', '62100001') = 'fixed', 'y su subcuenta';
  assert erp.expense_behaviour_of(e, 'factory', '628') = 'variable', 'los suministros siguen variables';
end $$;
set role authenticated;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; begin
  r := erp.save_expense_behaviour(jsonb_build_object('company_id', e, 'rows', '[{"scope": "admin", "prefix": "623", "behavior": "variable"}]'::jsonb));
  assert not (r->>'standard_warning')::boolean and (r->>'factory_rows')::int = 0, 'administración: sin aviso';
  r := erp.save_expense_behaviour(jsonb_build_object('company_id', e, 'rows', '[{"scope": "admin", "prefix": "623", "behavior": "default"},
    {"scope": "factory", "prefix": "628", "behavior": "fixed"}]'::jsonb));
  assert (r->>'standard_warning')::boolean and (r->>'factory_rows')::int = 1, 'fábrica: aparece el aviso (la ficha no cambia sola)';
  perform erp.save_expense_behaviour(jsonb_build_object('company_id', e, 'rows', '[{"scope": "factory", "prefix": "628", "behavior": "default"}]'::jsonb));
end $$;

-- ---------- 7. Permisos y borrado ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); b uuid := (select v from public.ctx where k = 'B'); m uuid := (select v from public.ctx where k = 'M'); begin
  assert not exists (select 1 from erp.budgets where company_id = e), 'RLS: otra empresa no ve el presupuesto';
  assert not exists (select 1 from erp.budget_sales where company_id = e) and not exists (select 1 from erp.budget_fixed where company_id = e),
    'ni sus líneas';
  assert public.falla(format('select erp.budget_get(%L)', e), 'not found'), 'ni la pantalla';
  assert public.falla(format('select erp.budget_pyg(%L, 3)', b), 'not found'), 'ni la PyG presupuestada';
  assert public.falla(format('select erp.budget_vs_actual(%L)', m), 'not found'), 'ni el frente a real';
  assert public.falla(format('select erp.set_budget_status(%L::jsonb)', jsonb_build_object('budget_id', b, 'status', 'draft')), 'permission'),
    'ni lo vuelve a borrador';
  assert public.falla(format('select erp.create_budget(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2028)), 'permission'), 'ni crea';
  assert public.falla('insert into erp.budgets (company_id, year) values (gen_random_uuid(), 2026)', 'permission denied'), 'sin escritura directa';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); n int; t text; begin
  while erp.purge_company_step(e, 5000) > 0 loop end loop;
  perform erp.purge_company_step(e, 5000);
  foreach t in array array['budgets', 'budget_sales', 'budget_fixed', 'cost_months', 'cost_products'] loop
    execute format('select count(*) from erp.%I where company_id = %L', t, e) into n;
    assert n = 0, 'borrado: ' || t;
  end loop;
  assert not exists (select 1 from erp.companies where id = e), 'la empresa, borrada';
end $$;

\echo 'FASE 99 OK · Costes V'
