-- =====================================================================
-- PRUEBAS FASE 103 · Costes VI: abril con la nómina real y desviación de mano de obra (migración 0119 · v0.80.0 · ADR 0091)
-- ---------------------------------------------------------------------
-- Diseño v0.80.0 (16-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» en modo «completo»:
--   1. la ficha 2026 ampliada (§2.1): horas y €/h estándar de los centros 01 a 04; las tasas y el estándar por caja no
--      cambian; la mano de obra estándar no puede pasar de los fijos;
--   2. abril en borrador; con marzo abierto, la producción en curso inicial aún es la de febrero (aviso); se cierra marzo;
--   3. abril (§5): actividades, subactividad, coste por producto, cuadre 28.204,33, materiales sin desviación y desviación
--      total 989,82; el cuadre con la financiera;
--   4. una sola fuente de mano de obra (§2.2): la del parte no se suma en un mes con nómina; marzo no cambia;
--   5. la mano de obra (§3.5): tarifa, eficiencia, subactividad de la MO, efecto y el puente del §3.6 al céntimo;
--   6. AF-99: la baja de Luis en mayo no mete la indemnización ni las vacaciones del finiquito en el €/h;
--   7. RLS.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'mano@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', 'ajeno@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', null)
on conflict (user_id) do update set app_role = excluded.app_role, max_companies = excluded.max_companies;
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
-- Un dato de un centro en una lista jsonb
create or replace function public.de(a jsonb, k text, v text, campo text) returns numeric language sql immutable as $$
  select (x->>campo)::numeric from jsonb_array_elements(a) x where x->>k = v;
$$;
grant execute on function public.de(jsonb, text, text, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 1. La ficha 2026 ampliada (§2.1) ----------
do $$ declare r jsonb; e uuid; s jsonb; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e),
    ('M', (select id from erp.cost_months where company_id = e and year = 2026 and month = 3)),
    ('A', (select id from erp.cost_months where company_id = e and year = 2026 and month = 4));
  s := erp.cost_standard_sheet(e, 2026);
  assert public.de(s->'rates', 'center', '01', 'labour_hours') = 0.16 and public.de(s->'rates', 'center', '01', 'labour_rate') = 12.50, '01: 0,16 h/kg a 12,50';
  assert public.de(s->'rates', 'center', '02', 'labour_hours') = 0.08 and public.de(s->'rates', 'center', '02', 'labour_rate') = 14.50, '02: 0,08 h/kg a 14,50';
  assert public.de(s->'rates', 'center', '03', 'labour_hours') = 0.016 and public.de(s->'rates', 'center', '03', 'labour_rate') = 15, '03: 0,016 h/frasco a 15';
  assert public.de(s->'rates', 'center', '04', 'labour_hours') = 0.10 and public.de(s->'rates', 'center', '04', 'labour_rate') = 20, '04: 0,10 h/caja a 20';
  assert public.de(s->'rates', 'center', '05', 'labour_hours') is null, '05: general de fábrica, sin horas';
  -- comprobación a capacidad normal: la mano de obra de la tasa
  assert public.de(s->'rates', 'center', '01', 'labour_std') = 2000 and public.de(s->'rates', 'center', '02', 'labour_std') = 2900
     and public.de(s->'rates', 'center', '03', 'labour_std') = 2400 and public.de(s->'rates', 'center', '04', 'labour_std') = 1700,
    'MO estándar a capacidad normal 2.000 / 2.900 / 2.400 / 1.700';
  -- las tasas y el estándar por caja no cambian
  assert public.de(s->'rates', 'center', '01', 'rate') = 2.2 and public.de(s->'rates', 'center', '02', 'rate') = 1.52
     and public.de(s->'rates', 'center', '03', 'rate') = 0.30 and public.de(s->'rates', 'center', '04', 'rate') = 2.2
     and public.de(s->'rates', 'center', '05', 'rate') = 2.5, 'tasas sin cambio';
  assert round(public.de(s->'products', 'product', 'R', 'per_box') * 400, 2) = 12994
     and round(public.de(s->'products', 'product', 'V', 'per_box') * 300, 2) = 10253
     and round(public.de(s->'products', 'product', 'P', 'per_box') * 100, 2) = 3501, 'estándar por caja sin cambio';
  -- la mano de obra estándar no puede pasar de los fijos del centro; horas y €/h van juntos
  assert public.falla(format('select erp.save_cost_standards(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2027,
    'rates', '[{"center": "01", "fixed_cost": 2000, "variable_rate": 0.2, "labour_hours": 0.2, "labour_rate": 12.5}]'::jsonb)), 'more than the fixed costs'),
    'MO estándar > fijos: no';
  assert public.falla(format('select erp.save_cost_standards(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2027,
    'rates', '[{"center": "01", "fixed_cost": 2000, "variable_rate": 0.2, "labour_hours": 0.16}]'::jsonb)), 'both'),
    'horas sin €/h: no';
  r := erp.save_cost_standards(jsonb_build_object('company_id', e, 'year', 2027,
    'rates', '[{"center": "01", "fixed_cost": 2000, "variable_rate": 0.2, "labour_hours": 0.16, "labour_rate": 12.5}]'::jsonb));
  assert (r->>'rates')::int = 1, 'la ficha 2027 se guarda con horas';
end $$;

-- ---------- 2. Abril en borrador; marzo se cierra antes (los meses van en orden) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); a uuid := (select v from public.ctx where k = 'A'); c jsonb; begin
  assert a is not null and (select status from erp.cost_months where id = a) = 'draft', 'abril, en borrador';
  assert (select status from erp.cost_months where company_id = e and month = 3) = 'draft', 'marzo sigue en borrador';
  assert not exists (select 1 from erp.cost_sales s where s.month_id = a), 'abril sin ventas';
  assert not exists (select 1 from erp.cost_inputs i where i.month_id = a and i.concept = 'labour'), 'el parte de abril no lleva mano de obra';
  c := erp.cost_month_calc(a);
  assert not (c#>>'{month,previous_closed}')::boolean, 'con marzo abierto, abril es provisional';
  assert (c#>>'{totals,wip_opening}')::numeric = 625, 'la producción en curso inicial aún es la de febrero';
  perform erp.close_cost_month((select v from public.ctx where k = 'M'));
end $$;

-- ---------- 3. Abril (§3.3, §3.4 y §5) ----------
do $$ declare a uuid := (select v from public.ctx where k = 'A'); c jsonb; s jsonb; begin
  c := erp.cost_month_calc(a);
  assert (c#>>'{month,previous_closed}')::boolean and (c#>>'{totals,wip_opening}')::numeric = 0, 'marzo cerrado: sin producción en curso inicial';
  s := c->'subactivity';
  assert public.de(s, 'center', '01', 'activity') = 1000 and public.de(s, 'center', '02', 'activity') = 2400
     and public.de(s, 'center', '03', 'activity') = 9600 and public.de(s, 'center', '04', 'activity') = 800
     and public.de(s, 'center', '05', 'activity') = 800, 'actividades 1.000 / 2.400 / 9.600 / 800 / 800';
  assert public.de(s, 'center', '01', 'subactivity') = 0 and public.de(s, 'center', '02', 'subactivity') = 152.75
     and public.de(s, 'center', '03', 'subactivity') = 88.75 and public.de(s, 'center', '04', 'subactivity') = 33.70
     and public.de(s, 'center', '05', 'subactivity') = 191.31, 'subactividad 0 / 152,75 / 88,75 / 33,70 / 191,31';
  assert (c#>>'{totals,subactivity}')::numeric = 466.51, 'subactividad total 466,51';
  assert public.de(s, 'center', '01', 'absorbed') = 3345.47 and public.de(s, 'center', '02', 'absorbed') = 4146.06
     and public.de(s, 'center', '03', 'absorbed') = 2226.08 and public.de(s, 'center', '04', 'absorbed') = 699.24
     and public.de(s, 'center', '05', 'absorbed') = 3060.97, 'conversión al producto del §3.3 (13.477,82)';
  assert public.de(s, 'center', '02', 'rate') = 1.727525 and public.de(s, 'center', '05', 'rate') = 3.826213, 'tasas reales del §3.3';
  -- coste por producto: el diseño redondea al final (13.488,91 · 10.652,82 · 3.596,09); el programa redondea en cada centro
  -- (cada centro pasa céntimos al siguiente): 1 o 2 céntimos de diferencia por producto, el total es el mismo
  assert public.de(c->'products', 'product', 'R', 'cost') = 13488.92 and public.de(c->'products', 'product', 'V', 'cost') = 10652.80
     and public.de(c->'products', 'product', 'P', 'cost') = 3596.10, 'coste de producción por producto';
  assert (c#>>'{totals,finished}')::numeric = 27737.82, 'coste de producción total 27.737,82 (§3.4)';
  assert round(public.de(c->'products', 'product', 'R', 'per_box'), 4) = 33.7223, 'R 33,7223 por caja';
  assert (c#>>'{totals,materials}')::numeric = 14260, 'materiales 14.260';
  -- cuadre: incurrido 28.204,33 = terminado 27.737,82 + subactividad 466,51
  assert (c#>>'{destination,incurred}')::numeric = 28204.33 and (c#>>'{destination,difference}')::numeric = 0, 'cuadre 28.204,33';
  -- materiales sin desviación; desviación total 989,82
  assert (select sum((x->>'price')::numeric + (x->>'quantity')::numeric) from jsonb_array_elements(c#>'{variances,by_center}') x) = 0, 'materiales: desviación 0';
  assert (c#>>'{variances,total}')::numeric = 989.82, 'desviación total 989,82';
  assert not exists (select 1 from jsonb_array_elements(c#>'{variances,standard}') x where (x->>'check')::numeric <> 0), 'real frente a estándar, cuadra';
  -- la analítica cuadra con la financiera: la nómina de abril (640 / 642) es la mano de obra de los centros
  assert (c->>'balanced')::boolean, 'cuadre con el grupo 6: ' || (c->'balance')::text;
  assert (c#>>'{totals,outside}')::numeric = 2661.08, 'no incorporable: Lucía 2.361,08 + gestoría 300';
  assert c#>>'{payroll,source}' = 'payroll', 'la mano de obra sale de la nómina';
end $$;

-- ---------- 4. Una sola fuente de mano de obra (§2.2); marzo no cambia ----------
reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); a uuid := (select v from public.ctx where k = 'A'); begin
  insert into erp.cost_inputs (month_id, company_id, center_id, account, concept, description, amount, behavior)
  select a, e, c.id, '64', 'labour', 'Mano de obra escrita a mano', 999, 'fixed' from erp.cost_centers c where c.company_id = e and c.code = '01';
end $$;
set role authenticated;
do $$ declare a uuid := (select v from public.ctx where k = 'A'); m uuid := (select v from public.ctx where k = 'M'); c jsonb; l jsonb; begin
  c := erp.cost_month_calc(a);
  assert (c#>>'{totals,finished}')::numeric = 27737.82 and (c#>>'{variances,total}')::numeric = 989.82, 'la del parte no se suma';
  assert (c#>>'{payroll,ignored}')::numeric = 999, 'y la pantalla dice cuánto se ignora';
  -- marzo (sin nómina): la mano de obra del parte, sin análisis de horas
  c := erp.cost_month_calc(m);
  assert c#>>'{payroll,source}' = 'parte' and (c#>>'{totals,subactivity}')::numeric = 639, 'marzo, igual: subactividad 639';
  l := erp.labour_variance(m);
  assert l->>'source' = 'parte' and not exists (select 1 from jsonb_array_elements(l->'centers') x where (x->>'analysed')::boolean),
    'marzo: sin horas reales no hay tarifa ni eficiencia';
end $$;
reset role;
delete from erp.cost_inputs where description = 'Mano de obra escrita a mano';
set role authenticated;

-- ---------- 5. La mano de obra de abril (§3.5) y el puente (§3.6) ----------
do $$ declare a uuid := (select v from public.ctx where k = 'A'); l jsonb; c jsonb; t jsonb; k text; begin
  l := erp.labour_variance(a);
  c := l->'centers';
  assert l->>'source' = 'payroll' and (l->>'paid_hours')::boolean, 'abril: nómina, horas pagadas';
  assert public.de(c, 'center', '01', 'actual_hours') = 240 and public.de(c, 'center', '02', 'actual_hours') = 246
     and public.de(c, 'center', '03', 'actual_hours') = 120 and public.de(c, 'center', '04', 'actual_hours') = 40, 'horas reales 240 / 246 / 120 / 40';
  assert public.de(c, 'center', '01', 'std_hours') = 160 and public.de(c, 'center', '02', 'std_hours') = 192
     and public.de(c, 'center', '03', 'std_hours') = 153.6 and public.de(c, 'center', '04', 'std_hours') = 80, 'horas estándar 160 / 192 / 153,6 / 80';
  assert public.de(c, 'center', '01', 'labour') = 3145.47 and public.de(c, 'center', '02', 'labour') = 3418.81
     and public.de(c, 'center', '03', 'labour') = 1718.83 and public.de(c, 'center', '04', 'labour') = 572.94, 'MO de la nómina (§3.2)';
  assert round(public.de(c, 'center', '01', 'actual_rate'), 3) = 13.106 and round(public.de(c, 'center', '02', 'actual_rate'), 3) = 13.898
     and round(public.de(c, 'center', '03', 'actual_rate'), 3) = 14.324 and round(public.de(c, 'center', '04', 'actual_rate'), 3) = 14.324, '€/h real';
  assert public.de(c, 'center', '01', 'rate_variance') = 145.47 and public.de(c, 'center', '02', 'rate_variance') = -148.19
     and public.de(c, 'center', '03', 'rate_variance') = -81.17 and public.de(c, 'center', '04', 'rate_variance') = -227.06, 'tarifa 145,47 / −148,19 / −81,17 / −227,06';
  assert public.de(c, 'center', '01', 'efficiency_variance') = 1000 and public.de(c, 'center', '02', 'efficiency_variance') = 783
     and public.de(c, 'center', '03', 'efficiency_variance') = -504 and public.de(c, 'center', '04', 'efficiency_variance') = -800, 'eficiencia 1.000 / 783 / −504 / −800';
  assert public.de(c, 'center', '01', 'labour_subactivity') = 0 and public.de(c, 'center', '02', 'labour_subactivity') = 136.75
     and public.de(c, 'center', '03', 'labour_subactivity') = 68.75 and public.de(c, 'center', '04', 'labour_subactivity') = 33.70, 'subactividad de la MO 0 / 136,75 / 68,75 / 33,70';
  assert public.de(c, 'center', '01', 'effect') = 1145.47 and public.de(c, 'center', '02', 'effect') = 498.06
     and public.de(c, 'center', '03', 'effect') = -653.92 and public.de(c, 'center', '04', 'effect') = -1060.76, 'efecto en el producto';
  t := l->'totals';
  assert (t->>'rate_variance')::numeric = -310.95 and (t->>'efficiency_variance')::numeric = 479 and (t->>'labour_subactivity')::numeric = 239.20
     and (t->>'effect')::numeric = -71.15, 'totales −310,95 / 479,00 / 239,20 / −71,15';
  assert (t->>'actual_hours')::numeric = 646 and (t->>'std_hours')::numeric = 585.6, 'horas 646 / 585,6';
  -- tarifa + eficiencia = MO real − estándar del trabajo, en cada centro
  foreach k in array array['01', '02', '03', '04'] loop
    assert public.de(c, 'center', k, 'rate_variance') + public.de(c, 'center', k, 'efficiency_variance')
         = public.de(c, 'center', k, 'labour') - public.de(c, 'center', k, 'std_labour'), 'tarifa + eficiencia = MO real − estándar: ' || k;
  end loop;
  -- el puente del §3.6: desviación de conversión = efecto de la MO + desviación de los demás costes, al céntimo
  assert public.de(c, 'center', '01', 'conversion_variance') = 1145.47 and public.de(c, 'center', '02', 'conversion_variance') = 498.06
     and public.de(c, 'center', '03', 'conversion_variance') = -653.92 and public.de(c, 'center', '04', 'conversion_variance') = -1060.76
     and public.de(c, 'center', '05', 'conversion_variance') = 1060.97, 'real al producto − estándar, por centro';
  assert public.de(c, 'center', '01', 'other_variance') = 0 and public.de(c, 'center', '02', 'other_variance') = 0
     and public.de(c, 'center', '03', 'other_variance') = 0 and public.de(c, 'center', '04', 'other_variance') = 0, 'los demás costes, 0';
  assert public.de(c, 'center', '05', 'other_variance') = 1060.97 and public.de(c, 'center', '05', 'effect') is null
     and not (select (x->>'analysed')::boolean from jsonb_array_elements(c) x where x->>'center' = '05'), '05: generales 1.060,97, sin eficiencia';
  assert not exists (select 1 from jsonb_array_elements(c) x where (x->>'check')::numeric <> 0), 'el puente cuadra al céntimo en cada centro';
  assert (t->>'conversion_variance')::numeric = 989.82 and (t->>'other_variance')::numeric = 1060.97, 'total 989,82 = −71,15 + 1.060,97';
  assert (t->>'conversion_variance')::numeric = (erp.cost_month_calc(a)#>>'{variances,total}')::numeric, '= la desviación de producto del §3.4';
end $$;

-- ---------- 6. AF-99: la baja de Luis en mayo (sin costes de mayo) ----------
reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); run uuid; l uuid; x record; s numeric; begin
  l := (select id from erp.employees where company_id = e and name = 'Luis');
  run := (select r.id from erp.payroll_runs r where r.company_id = e and r.kind = 'termination' and r.status = 'posted');
  -- las horas de Luis en mayo (las pagadas, en el centro 01). v0.86.0: el caso ya trae las horas de mayo (las de abril,
  -- para la nómina en borrador del pronóstico), con estas mismas 160 h de Luis en el centro 01
  insert into erp.payroll_hours (company_id, employee_id, period, center_id, normal_hours, extra_hours)
  select e, l, '2026-05-31', c.id, 160, 0 from erp.cost_centers c where c.company_id = e and c.code = '01'
  on conflict (employee_id, period, center_id) do nothing;
  select * into x from erp.payroll_center_cost(run);
  assert x.hours = 160 and x.amount = 2090.67, 'para el coste: 2.114,44 − 537,77 + 689,32 − 175,32 = 2.090,67: ' || x.amount;
  assert x.indemnity = 2243.84 and x.holidays = 713.09, 'aparte: indemnización 2.243,84 y vacaciones con su SS 537,77 + 175,32';
  assert round(x.amount / x.hours, 4) = 13.0667, '€/h de Luis en mayo: 13,0667 (sin la indemnización)';
  -- el zoom de personal lo sigue viendo todo
  select sum(amount) into s from erp.payroll_center_split(run);
  assert s = 5047.60, 'payroll_center_split sigue con todo: 5.047,60';
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
-- un mes de mayo vacío solo para ver qué entra en sus costes
do $$ declare e uuid := (select v from public.ctx where k = 'E'); my uuid; begin
  my := erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 5, 'inputs', '[]'::jsonb, 'flows', '[]'::jsonb));
  insert into public.ctx values ('MY', my);
end $$;
reset role;
do $$ declare my uuid := (select v from public.ctx where k = 'MY'); begin
  -- v0.87.0: el caso ya trae la nómina de mayo contabilizada; en el centro 01 están Luis (2.090,67, 160 h) y Sara (80 h)
  assert (select amount from erp.cost_month_inputs(my) i join erp.cost_centers c on c.id = i.center_id where i.source = 'payroll' and c.code = '01')
         = 2090.67 + 1054.80, 'mayo: a la fábrica, 2.090,67 de Luis + 1.054,80 de Sara';
  assert (select quantity from erp.cost_month_inputs(my) i join erp.cost_centers c on c.id = i.center_id where i.source = 'payroll' and c.code = '01')
         = 160 + 80, 'con sus 160 horas (+ las 80 de Sara)';
  assert (select account || ' ' || amount from erp.cost_month_inputs(my) where source = 'payroll_indemnity') = '641 2243.84', 'la indemnización, no incorporable (641)';
  assert (select amount from erp.cost_month_inputs(my) where source = 'payroll_holidays') = 713.09, 'las vacaciones del finiquito, no incorporables';
  assert (select c.kind from erp.cost_month_inputs(my) i join erp.cost_centers c on c.id = i.center_id where i.source = 'payroll_indemnity') = 'outside', 'en administración';
  delete from erp.cost_months where id = my;
  delete from erp.payroll_hours where period = '2026-05-31';
end $$;

-- ---------- 7. Permisos ----------
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare a uuid := (select v from public.ctx where k = 'A'); begin
  assert public.falla(format('select erp.labour_variance(%L)', a), 'not found'), 'RLS: otra persona no ve la mano de obra';
  assert public.falla(format('select * from erp.cost_month_inputs(%L)', a), 'permission denied'), 'las internas, cerradas';
  assert public.falla(format('select * from erp.payroll_center_cost(%L)', a), 'permission denied'), 'payroll_center_cost, cerrada';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  while erp.purge_company_step(e, 5000) > 0 loop end loop;
  perform erp.purge_company_step(e, 5000);
  assert not exists (select 1 from erp.cost_standard_rates where company_id = e), 'borrado: ficha';
  assert not exists (select 1 from erp.companies where id = e), 'la empresa, borrada';
end $$;

\echo 'FASE 103 OK · Costes VI (mano de obra: tarifa y eficiencia)'
