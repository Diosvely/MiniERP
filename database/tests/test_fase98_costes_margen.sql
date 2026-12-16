-- =====================================================================
-- PRUEBAS FASE 98 · Costes IV: margen de contribución y punto muerto (migración 0114 · v0.75.0 · ADR 0086)
-- ---------------------------------------------------------------------
-- Diseño v0.75.0 (13-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» en modo «completo» (enero y febrero
-- cerrados, marzo en borrador):
--   1. la clasificación fijo / variable por defecto (AF-77): en fábrica, la 64 fija y el agua y la energía variables;
--      en administración, la gestoría (623) fija; se puede cambiar y volver a la regla, y los meses en borrador se
--      vuelven a marcar;
--   2. marzo: coste variable 18,045 / 19,57 / 21,07; margen 41,955 / 42,43 / 48,93; margen total 36.221,70;
--   3. fijos 14.325; punto muerto 332,20 → 333 cajas y 20.644,12 €; por producto 166,10 / 118,64 / 47,46; margen de
--      seguridad 60,45 %;
--   4. resultado de gestión 21.681,70; diferencia −647,19; la PyG contable 21.034,51 antes y después de cerrar marzo;
--   5. AF-75: un centro con conversión fija directa a los productos y sin comunes cuadra (diferencia 0);
--   6. RLS: otra empresa no ve el margen ni la clasificación; el borrado completo deja 0 filas.
-- Las cifras del simulador (§3.4) las comprueba Vitest (tests/costs4.test.js).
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
create or replace function public.pyg(e uuid, d1 date, d2 date) returns numeric language sql as $$
  select coalesce(sum(l.credit - l.debit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between d1 and d2
    and (g.account_no like '6%' or g.account_no like '7%');
$$;
grant execute on function public.pyg(uuid, date, date) to authenticated;
-- Un dato del margen de un producto
create or replace function public.prod(r jsonb, p text, k text) returns numeric language sql as $$
  select (x->>k)::numeric from jsonb_array_elements(r->'products') x where x->>'product' = p;
$$;
grant execute on function public.prod(jsonb, text, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- El caso, completo: enero y febrero cerrados, marzo en borrador ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e), ('M', (select id from erp.cost_months where company_id = e and year = 2026 and month = 3));
  assert (select status from erp.cost_months where company_id = e and month = 3) = 'draft', 'marzo en borrador';
end $$;

-- ---------- 1. La clasificación fijo / variable (§2.8, AF-77) ----------
reset role;   -- erp.expense_behaviour_of es interna: se prueba sin sesión
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  -- la regla por defecto
  assert erp.expense_behaviour_of(e, 'factory', '64') = 'fixed', 'fábrica: la 64 (mano de obra), fija';
  assert erp.expense_behaviour_of(e, 'factory', '64000001') = 'fixed', 'fábrica: una subcuenta de la 64, fija';
  assert erp.expense_behaviour_of(e, 'factory', '681') = 'fixed' and erp.expense_behaviour_of(e, 'factory', '625') = 'fixed',
    'fábrica: amortización (68) y seguro (625), fijos';
  assert erp.expense_behaviour_of(e, 'factory', '628') = 'variable', 'fábrica: agua y energía (628), variables';
  assert erp.expense_behaviour_of(e, 'factory', '601') = 'variable', 'fábrica: materiales, variables';
  assert erp.expense_behaviour_of(e, 'admin', '623') = 'fixed', 'administración: la gestoría (623), fija';
  assert erp.expense_behaviour_of(e, 'admin', '64') = 'fixed', 'administración: el personal, fijo';
  assert erp.expense_behaviour_of(e, 'admin', '624') = 'variable', 'administración: los portes de venta (624), variables';
end $$;
set role authenticated;

do $$ declare e uuid := (select v from public.ctx where k = 'E'); l jsonb; r jsonb; begin
  -- el parte de marzo, marcado con esa regla (la gestoría ya no sale variable, como en la capa 3)
  assert (select behavior from erp.cost_inputs i join erp.cost_centers c on c.id = i.center_id
          where i.company_id = e and i.month_id = (select v from public.ctx where k = 'M') and c.code = '90' and i.account = '623') = 'fixed',
    'el parte: la gestoría, fija';
  assert (select bool_and(i.behavior = 'variable') from erp.cost_inputs i join erp.cost_centers c on c.id = i.center_id
          where i.company_id = e and c.kind = 'production' and i.account = '628'), 'el parte: agua y energía de fábrica, variables';
  assert (select bool_and(i.behavior = 'fixed') from erp.cost_inputs i join erp.cost_centers c on c.id = i.center_id
          where i.company_id = e and c.kind <> 'outside' and i.account = '64'), 'el parte: la mano de obra de fábrica, fija';
  -- la pantalla: la regla y las cuentas que usan los partes
  l := erp.expense_behaviour_list(e)->'rows';
  assert (select x->>'behavior' from jsonb_array_elements(l) x where x->>'scope' = 'admin' and x->>'prefix' = '623') = 'fixed'
     and (select (x->>'in_use')::boolean from jsonb_array_elements(l) x where x->>'scope' = 'admin' and x->>'prefix' = '623'), 'la lista trae la 623 en uso';
  assert not exists (select 1 from jsonb_array_elements(l) x where (x->>'changed')::boolean), 'nada cambiado todavía';

  -- cambiarla: la gestoría, variable → se vuelve a marcar marzo (en borrador) y no enero (cerrado)
  r := erp.save_expense_behaviour(jsonb_build_object('company_id', e, 'rows', '[{"scope": "admin", "prefix": "623", "behavior": "variable"}]'::jsonb));
  assert (r->>'remarked')::int = 2, 'marzo y abril: un coste vuelto a marcar en cada uno: ' || r::text;   -- v0.80.0: + abril en borrador
  assert (select (x#>>'{totals,fixed}')::numeric from (select erp.cost_margin((select v from public.ctx where k = 'M')) x) z) = 14025,
    'con la gestoría variable, los fijos bajan a 14.025';
  assert (select behavior from erp.cost_inputs i join erp.cost_centers c on c.id = i.center_id join erp.cost_months m on m.id = i.month_id
          where i.company_id = e and m.month = 1 and c.code = '90' and i.account = '623') is distinct from 'variable', 'enero (cerrado) no cambia';
  -- y volver a la regla
  r := erp.save_expense_behaviour(jsonb_build_object('company_id', e, 'rows', '[{"scope": "admin", "prefix": "623", "behavior": "default"}]'::jsonb));
  assert not exists (select 1 from erp.expense_behaviour where company_id = e), 'sin cambios guardados';
  assert (select x->>'behavior' from jsonb_array_elements(erp.expense_behaviour_list(e)->'rows') x
          where x->>'scope' = 'admin' and x->>'prefix' = '623') = 'fixed', 'la gestoría vuelve a ser fija';
  assert public.falla(format('select erp.save_expense_behaviour(%L::jsonb)', jsonb_build_object('company_id', e,
    'rows', '[{"scope": "admin", "prefix": "700", "behavior": "fixed"}]'::jsonb)), 'starts with 6'), 'solo cuentas de gasto';
  assert public.falla(format('select erp.save_expense_behaviour(%L::jsonb)', jsonb_build_object('company_id', e,
    'rows', '[{"scope": "admin", "prefix": "62", "behavior": "mixed"}]'::jsonb)), 'fixed or variable'), 'fijo o variable';
end $$;

-- ---------- 2. Marzo: coste variable y margen por caja (§3.1) ----------
do $$ declare r jsonb := erp.cost_margin((select v from public.ctx where k = 'M')); begin
  assert (r->>'has_standard')::boolean, 'con la ficha 2026';
  assert public.prod(r, 'R', 'variable_cost') = 18.045 and public.prod(r, 'V', 'variable_cost') = 19.57
     and public.prod(r, 'P', 'variable_cost') = 21.07, 'coste variable 18,045 / 19,57 / 21,07: ' || (r->'products')::text;
  assert public.prod(r, 'R', 'margin') = 41.955 and public.prod(r, 'V', 'margin') = 42.43
     and public.prod(r, 'P', 'margin') = 48.93, 'margen por caja 41,955 / 42,43 / 48,93';
  assert round(public.prod(r, 'R', 'ratio'), 1) = 69.9 and round(public.prod(r, 'V', 'ratio'), 1) = 68.4
     and round(public.prod(r, 'P', 'ratio'), 1) = 69.9, 'ratio 69,9 / 68,4 / 69,9 %';
  assert public.prod(r, 'R', 'sold') = 420 and public.prod(r, 'V', 'sold') = 300 and public.prod(r, 'P', 'sold') = 120, 'vendidas 420 / 300 / 120';
  assert public.prod(r, 'R', 'margin_total') = 17621.10 and public.prod(r, 'V', 'margin_total') = 12729.00
     and public.prod(r, 'P', 'margin_total') = 5871.60, 'margen total 17.621,10 / 12.729,00 / 5.871,60';
  assert (r#>>'{totals,margin}')::numeric = 36221.70 and (r#>>'{totals,sales}')::numeric = 52200, 'margen 36.221,70 sobre 52.200';
  assert (r#>>'{totals,ratio}')::numeric = 69.39 and (r#>>'{totals,average_margin}')::numeric = 43.1211, 'ratio 69,39 %, margen medio 43,1211';
  -- el desglose del rojo (§3.1): verdura 3,75 · 0,25 · 8,325 · 0,60 · 3,60 · 0,12 · 0,60 · 0,60 · 0,20
  assert (select sum((l->>'amount')::numeric) from jsonb_array_elements(r->'products') x, jsonb_array_elements(x->'lines') l
          where x->>'product' = 'R' and l->>'center' = '02' and l->>'kind' = 'material') = 8.325, 'R: materiales del CC 02, 8,325';
  assert (select jsonb_object_agg(l->>'center', (l->>'amount')::numeric) from jsonb_array_elements(r->'products') x, jsonb_array_elements(x->'lines') l
          where x->>'product' = 'R' and l->>'kind' = 'variable') = '{"01": 0.25, "02": 0.60, "03": 0.12, "04": 0.20}'::jsonb,
    'R: la parte variable de las tasas 0,25 / 0,60 / 0,12 / 0,20 (el CC 05 no tiene)';
  assert (select (l->>'amount')::numeric from jsonb_array_elements(r->'products') x, jsonb_array_elements(x->'lines') l
          where x->>'product' = 'R' and l->>'concept' = 'Pimiento rojo') = 3.75, 'R: verdura 1,25 × 3,00 = 3,75';
end $$;

-- ---------- 3. Costes fijos, punto muerto y margen de seguridad (§3.2) ----------
do $$ declare r jsonb := erp.cost_margin((select v from public.ctx where k = 'M')); begin
  assert (r#>>'{totals,fixed}')::numeric = 14325 and (r#>>'{totals,fixed_factory}')::numeric = 12025
     and (r#>>'{totals,fixed_admin}')::numeric = 2300, 'fijos 14.325 = fábrica 12.025 + administración 2.300';
  assert (select jsonb_object_agg(x->>'center', (x->>'fixed')::numeric) from jsonb_array_elements(r->'centers') x)
       = '{"01": 2000, "02": 3300, "03": 2900, "04": 1700, "05": 2125, "90": 2300}'::jsonb, 'fijos por centro: ' || (r->'centers')::text;
  assert (r#>>'{totals,subactivity}')::numeric = 639, 'la subactividad (639) ya está dentro de los fijos';
  assert (r#>>'{break_even,exact}')::numeric = 332.20, 'punto muerto 332,20 cajas';
  assert (r#>>'{break_even,boxes}')::numeric = 333, 'redondeado hacia arriba: 333 cajas';
  assert (r#>>'{break_even,euros}')::numeric = 20644.12, 'punto muerto en euros 20.644,12';
  assert (select jsonb_object_agg(x->>'product', (x->>'boxes')::numeric) from jsonb_array_elements(r#>'{break_even,products}') x)
       = '{"R": 166.10, "V": 118.64, "P": 47.46}'::jsonb, 'por producto 166,10 / 118,64 / 47,46';
  assert (r#>>'{break_even,safety_pct}')::numeric = 60.45, 'margen de seguridad 60,45 %';
end $$;

-- ---------- 4. Cuenta de gestión y conciliación con la PyG (§3.3) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m uuid := (select v from public.ctx where k = 'M'); r jsonb; begin
  r := erp.cost_margin(m);
  assert (r#>>'{management,variable_sold}')::numeric = 15978.30, 'coste variable estándar de lo vendido 15.978,30';
  assert (r#>>'{management,margin}')::numeric = 36221.70, '= margen de contribución 36.221,70';
  assert (r#>>'{management,variances}')::numeric = 215, '− desviaciones 215 (las de la v0.74.0)';
  assert (r#>>'{management,fixed}')::numeric = 14325, '− costes fijos 14.325';
  assert (r#>>'{management,result}')::numeric = 21681.70, '= resultado de gestión 21.681,70';
  assert (r#>>'{reconciliation,inventory_change}')::numeric = 1924.49, 'el almacén baja 1.924,49 a coste completo';
  assert (r#>>'{reconciliation,warehouse_variable}')::numeric = 782.30, '782,30 de las cajas (R 20 × 18,045 + P 20 × 21,07)';
  assert (r#>>'{reconciliation,wip_variable}')::numeric = 495, '495,00 de la producción en curso de febrero';
  assert (r#>>'{reconciliation,fixed_prior}')::numeric = 647.19 and (r#>>'{reconciliation,difference}')::numeric = -647.19,
    'diferencia −647,19: fijos y diferencias de enero y febrero';
  assert (r#>>'{reconciliation,accounting}')::numeric = 21034.51, 'PyG contable 21.034,51';
  assert (r#>>'{reconciliation,check}')::numeric = 0, 'la identidad con el libro, sin ajustes';
  -- la identidad del diseño: 52.200 − 29.241 − 1.924,49 = 21.681,70 − (1.924,49 − 782,30 − 495,00) = 21.034,51
  assert public.pyg(e, '2026-03-01', '2026-03-31') - 1924.49 = 21034.51, 'antes del cierre: 52.200 − 29.241 − 1.924,49';
  assert 21681.70 - (1924.49 - 782.30 - 495.00) = 21034.51, 'y la cuenta de gestión menos la diferencia';
  -- al cerrar marzo, el libro da lo mismo y el margen no cambia
  perform erp.close_cost_month(m);
  r := erp.cost_margin(m);
  assert public.pyg(e, '2026-03-01', '2026-03-31') = 21034.51, 'cerrado: la PyG de marzo 21.034,51';
  assert (r#>>'{reconciliation,posted}')::numeric = 21034.51 and (r#>>'{reconciliation,closed}')::boolean, 'el libro, con el cierre';
  assert (r#>>'{management,result}')::numeric = 21681.70 and (r#>>'{reconciliation,check}')::numeric = 0, 'cerrado: mismas cifras';
end $$;

-- ---------- 5. AF-75: conversión fija directa a un producto, en un centro sin costes comunes ----------
-- Un centro de 100 cajas de capacidad que en el mes hace 80 (subactividad del 20 %). Toda su conversión, fija y cargada
-- directamente: 600 a A y 400 a B. Subactividad 1.000 × 20 % = 200, repartida 120 / 80 como los fijos.
do $$ declare e uuid; mm uuid; c jsonb; begin
  insert into erp.companies (name, industry, tax_territory, created_by)
  values ('Conservas Prácticas SL (ficticia)', 'manufacturing', 'canary_islands', auth.uid()) returning id into e;
  insert into public.ctx values ('X', e);
  perform erp.create_fiscal_year(e, 2026);
  perform erp.save_cost_setup(jsonb_build_object('company_id', e,
    'centers', '[{"code": "01", "name": "Envasado", "kind": "production", "sort": 10, "out_unit": "box", "base": "out", "normal_capacity": 100}]'::jsonb,
    'products', '[{"code": "A", "name": "Producto A", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 30},
                  {"code": "B", "name": "Producto B", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 30}]'::jsonb));
  mm := erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 1,
    'inputs', '[
      {"center": "01", "product": "A", "account": "601", "concept": "material", "description": "Envase", "quantity": 40, "unit": "unit", "amount": 400},
      {"center": "01", "product": "B", "account": "601", "concept": "material", "description": "Envase", "quantity": 40, "unit": "unit", "amount": 400},
      {"center": "01", "product": "A", "account": "64", "concept": "labour", "description": "Operario de A", "amount": 600},
      {"center": "01", "product": "B", "account": "64", "concept": "labour", "description": "Operario de B", "amount": 400}]'::jsonb,
    'flows', '[{"center": "01", "product": "A", "qty_in": 40, "qty_out": 40}, {"center": "01", "product": "B", "qty_in": 40, "qty_out": 40}]'::jsonb,
    'sales', '[]'::jsonb));
  assert not exists (select 1 from erp.cost_inputs where month_id = mm and product_id is null), 'sin costes comunes';
  c := erp.cost_month_calc(mm);
  assert (c#>>'{totals,subactivity}')::numeric = 200, 'subactividad 1.000 × (1 − 80 / 100) = 200';
  assert (c#>>'{destination,difference}')::numeric = 0, 'AF-75: el coste cuadra (diferencia 0): ' || (c->'destination')::text;
  assert (c#>>'{destination,finished}')::numeric = 1600, 'terminado 1.800 − 200 = 1.600';
  assert (select jsonb_object_agg(s->>'product', (s->>'conversion')::numeric) from jsonb_array_elements(c->'steps') s)
       = '{"A": 480, "B": 320}'::jsonb, 'la subactividad, en proporción a los fijos directos: 600 − 120 y 400 − 80';
end $$;

-- ---------- 6. Permisos y borrado ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m uuid := (select v from public.ctx where k = 'M'); begin
  assert public.falla(format('select erp.cost_margin(%L)', m), 'not found'), 'RLS: otra empresa no ve el margen';
  assert public.falla(format('select erp.expense_behaviour_list(%L)', e), 'not found'), 'ni la clasificación';
  assert public.falla(format('select erp.save_expense_behaviour(%L::jsonb)', jsonb_build_object('company_id', e,
    'rows', '[{"scope": "admin", "prefix": "623", "behavior": "variable"}]'::jsonb)), 'permission'), 'ni la cambia';
  assert public.falla('insert into erp.expense_behaviour (company_id, scope, prefix, behavior) values (gen_random_uuid(), ''admin'', ''623'', ''fixed'')',
    'permission denied'), 'sin escritura directa';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  perform erp.save_expense_behaviour(jsonb_build_object('company_id', e, 'rows', '[{"scope": "factory", "prefix": "625", "behavior": "variable"}]'::jsonb));
end $$;

reset role;
do $$ declare e uuid; n int; t text; begin
  foreach e in array array[(select v from public.ctx where k = 'E'), (select v from public.ctx where k = 'X')] loop
    while erp.purge_company_step(e, 5000) > 0 loop end loop;
    perform erp.purge_company_step(e, 5000);
    foreach t in array array['cost_centers', 'cost_months', 'cost_inputs', 'cost_standards', 'expense_behaviour'] loop
      execute format('select count(*) from erp.%I where company_id = %L', t, e) into n;
      assert n = 0, 'borrado: ' || t;
    end loop;
    assert not exists (select 1 from erp.companies where id = e), 'la empresa, borrada';
  end loop;
end $$;

\echo 'FASE 98 OK · Costes IV'
