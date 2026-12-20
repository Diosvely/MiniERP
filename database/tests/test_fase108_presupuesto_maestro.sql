-- =====================================================================
-- PRUEBAS FASE 108 · Costes XI: presupuesto maestro (flexible, tesorería y circulante previsto)
-- (migración 0124 · v0.85.0 · ADR 0096)
-- ---------------------------------------------------------------------
-- Diseño v0.85.0 (17-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» en modo «completo» y su presupuesto
-- 2026 aprobado:
--   1. el flexible de marzo: 21.896,70; estático − flexible 628,80 (volumen 433,54 + mezcla 195,26) y flexible − real
--      215,00; cuadra con erp.budget_vs_actual;
--   2. la tesorería de julio a septiembre: cobros 56.817; pagos 41.423,56 / 29.375,47 / 29.375,47; saldos
--      35.393,44 / 62.834,97 / 90.276,50; IGIC del trimestre 9.744,09 e IRPF 2.304; la amortización no aparece;
--   3. cada línea de caja tiene mes de devengo, cuenta y fecha;
--   4. el circulante previsto a 30-09-2026 (§3.4);
--   5. la necesidad de financiación: con −50.000 de partida, el primer mes es una deuda, no una tesorería negativa;
--   6. las reglas editables rehacen las líneas; borrador sin líneas; la ficha manda;
--   7. RLS: otra empresa no ve el presupuesto de tesorería; el borrado completo deja 0 filas.
-- El calendario de cobros y pagos como función pura lo comprueba Vitest (tests/budgetCash.test.js).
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
-- Un mes del presupuesto de tesorería
create or replace function public.mes(r jsonb, n int) returns jsonb language sql as $$
  select x from jsonb_array_elements(r->'months') x where (x->>'month')::int = n;
$$;
grant execute on function public.mes(jsonb, int) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- El caso, completo ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e), ('M', (select id from erp.cost_months where company_id = e and year = 2026 and month = 3)),
    ('B', (select id from erp.budgets where company_id = e and year = 2026));
  assert (select cash_opening from erp.budgets where company_id = e and year = 2026) = 20000
     and (select cash_opening_date from erp.budgets where company_id = e and year = 2026) = date '2026-07-01',
    'tesorería de partida: 20.000 a 1 de julio';
  assert (select count(*) from erp.budget_cash_rules where company_id = e) = 13, 'las 13 reglas del caso (v0.86.0, AF-116: la verdura aparte)';
end $$;

-- ---------- 1. El presupuesto flexible de marzo (§3.1) ----------
do $$ declare m uuid := (select v from public.ctx where k = 'M'); r jsonb; v jsonb; begin
  r := erp.budget_flexible(m);
  assert (r->>'has_budget')::boolean, 'con presupuesto';
  assert (r#>>'{static,boxes}')::numeric = 850 and (r#>>'{flexible,boxes}')::numeric = 840, 'cajas 850 / 840 reales';
  assert (r#>>'{static,sales}')::numeric = 53100 and (r#>>'{flexible,sales}')::numeric = 52200 and (r#>>'{actual,sales}')::numeric = 52200,
    'ventas 53.100 / 52.200 / 52.200';
  assert (r#>>'{static,variable}')::numeric = 16249.50 and (r#>>'{flexible,variable}')::numeric = 15978.30
     and (r#>>'{actual,variable}')::numeric = 15978.30, 'coste variable estándar 16.249,50 / 15.978,30 / 15.978,30';
  assert (r#>>'{static,margin}')::numeric = 36850.50 and (r#>>'{flexible,margin}')::numeric = 36221.70
     and (r#>>'{actual,margin}')::numeric = 36221.70, 'margen 36.850,50 / 36.221,70 / 36.221,70';
  assert (r#>>'{flexible,variances}')::numeric = 0 and (r#>>'{actual,variances}')::numeric = 215, 'desviaciones de coste — / 215';
  assert (r#>>'{static,fixed}')::numeric = 14325 and (r#>>'{flexible,fixed}')::numeric = 14325 and (r#>>'{actual,fixed}')::numeric = 14325,
    'los fijos no cambian: 14.325';
  assert (r#>>'{static,result}')::numeric = 22525.50, 'estático 22.525,50';
  assert (r#>>'{flexible,result}')::numeric = 21896.70, 'flexible 21.896,70: lo que se debió ganar con las cajas vendidas';
  assert (r#>>'{actual,result}')::numeric = 21681.70, 'real 21.681,70';
  assert (r#>>'{bridge,static_flexible}')::numeric = 628.80, 'estático − flexible 628,80';
  assert (r#>>'{bridge,volume}')::numeric = 433.54 and (r#>>'{bridge,mix}')::numeric = 195.26, 'volumen 433,54 + mezcla 195,26';
  assert (r#>>'{bridge,flexible_actual}')::numeric = 215, 'flexible − real 215,00';
  assert (r#>>'{bridge,costs}')::numeric = 215 and (r#>>'{bridge,fixed}')::numeric = 0 and (r#>>'{bridge,price}')::numeric = 0,
    'costes 215, fijos 0, precio 0';
  assert (r#>>'{bridge,total}')::numeric = 843.80, '628,80 + 215,00 = 843,80';
  assert (r#>>'{bridge,check}')::numeric = 0, 'cuadra (diferencia 0)';
  -- cuadra con el presupuesto frente a real (ADR 0087)
  v := erp.budget_vs_actual(m);
  assert (r#>>'{bridge,static_flexible}')::numeric = -((v#>>'{partition,volume}')::numeric + (v#>>'{partition,mix}')::numeric),
    'estático − flexible = volumen + mezcla de budget_vs_actual';
  assert (r#>>'{bridge,flexible_actual}')::numeric = -((v#>>'{partition,price}')::numeric + (v#>>'{partition,costs}')::numeric
       + (v#>>'{partition,fixed}')::numeric), 'flexible − real = precio + costes + fijos de budget_vs_actual';
  assert (r#>>'{bridge,total}')::numeric = -(v#>>'{partition,total}')::numeric, 'y el total, el mismo';
end $$;

-- ---------- 2. El presupuesto de tesorería (§3.3) ----------
do $$ declare b uuid := (select v from public.ctx where k = 'B'); r jsonb; j jsonb; a jsonb; s jsonb; begin
  r := erp.budget_cash(b, null, null);
  assert r->>'from' = '2026-07-01' and r->>'to' = '2026-09-30', 'por defecto, tres meses desde la tesorería de partida';
  assert (r->>'opening_balance')::numeric = 20000, 'empieza con 20.000';
  j := public.mes(r, 7); a := public.mes(r, 8); s := public.mes(r, 9);
  assert (j->>'collections')::numeric = 56817 and (a->>'collections')::numeric = 56817 and (s->>'collections')::numeric = 56817,
    'cobros 56.817 cada mes (ventas del mes anterior con IGIC)';
  assert (j#>>'{rows,suppliers}')::numeric = 15636.03, 'proveedores de materiales 15.636,03 (a 60 días)';
  assert (j#>>'{rows,utilities}')::numeric = 1061.44, 'suministros 1.061,44';
  assert (j#>>'{rows,services}')::numeric = 771, 'gestoría y seguro 771';
  assert (j#>>'{rows,payroll_net}')::numeric = 8208, 'neto de la nómina 8.208';
  assert (j#>>'{rows,social_security}')::numeric = 3699, 'Seguridad Social del mes anterior 3.699';
  assert (j#>>'{rows,igic}')::numeric = 9744.09, 'IGIC del 2.º trimestre 9.744,09';
  assert (j#>>'{rows,irpf}')::numeric = 2304, 'IRPF del 2.º trimestre 2.304';
  assert (j->>'payments')::numeric = 41423.56, 'pagos de julio 41.423,56';
  assert (a->>'payments')::numeric = 29375.47 and (s->>'payments')::numeric = 29375.47, 'pagos de agosto y septiembre 29.375,47';
  assert a#>'{rows,igic}' is null and a#>'{rows,irpf}' is null, 'agosto, sin impuestos';
  assert (j->>'balance')::numeric = 15393.44 and (a->>'balance')::numeric = 27441.53 and (s->>'balance')::numeric = 27441.53,
    'saldos del mes 15.393,44 / 27.441,53 / 27.441,53';
  assert (j->>'final')::numeric = 35393.44 and (a->>'final')::numeric = 62834.97 and (s->>'final')::numeric = 90276.50,
    'tesorería final 35.393,44 / 62.834,97 / 90.276,50';
  assert (a->>'balance')::numeric - (j->>'balance')::numeric = 12048.09, 'en julio entran 12.048,09 menos que en agosto';
  -- los impuestos, marcados con su trimestre
  assert jsonb_array_length(j->'taxes') = 2 and jsonb_array_length(a->'taxes') = 0, 'julio lleva los dos impuestos; agosto, ninguno';
  assert (select bool_and((x->>'quarter')::int = 2) from jsonb_array_elements(j->'taxes') x), 'del 2.º trimestre';
  -- la amortización no es salida de caja
  assert not exists (select 1 from erp.budget_cash_lines where budget_id = b and account like '68%'), 'la amortización no tiene línea';
  assert not exists (select 1 from erp.budget_cash_lines where budget_id = b and concept ilike '%depre%'), 'ni concepto';
  assert (select bool_and((x->>'amount')::numeric = 900) from jsonb_array_elements(r#>'{non_cash,depreciation}') x), 'se enseña aparte: 900 al mes';
  assert r->'not_included' = '["corporate_tax_installments", "loans"]'::jsonb, 'lo que no incluye: pagos fraccionados del IS y préstamos';
  -- el IGIC del trimestre, desde las líneas: repercutido 11.151 − soportado 1.406,91
  assert (select sum(amount) from erp.budget_cash_lines where budget_id = b and account = '477' and accrual_month between 4 and 6) = 11151,
    'IGIC repercutido del 2.º trimestre 11.151';
  assert (select sum(amount) from erp.budget_cash_lines where budget_id = b and account = '472' and accrual_month between 4 and 6) = 1406.91,
    'IGIC soportado del 2.º trimestre 1.406,91';
  -- la nómina: 640 9.600 · 642 3.075 · SS del trabajador 624 · IRPF 768 · neto 8.208
  assert (select sum(amount) from erp.budget_cash_lines where budget_id = b and accrual_month = 7 and concept in ('payroll_net', 'ss_worker', 'irpf')) = 9600,
    '640 (bruto): 9.600';
  assert (select amount from erp.budget_cash_lines where budget_id = b and accrual_month = 7 and concept = 'ss_employer') = 3075, '642: 3.075';
  assert (select amount from erp.budget_cash_lines where budget_id = b and accrual_month = 7 and concept = 'ss_worker') = 624, 'SS del trabajador 624';
  assert (select amount from erp.budget_cash_lines where budget_id = b and accrual_month = 7 and concept = 'irpf') = 768, 'IRPF 768';
  -- un rango anterior a la tesorería de partida no se puede pedir
  assert public.falla(format('select erp.budget_cash(%L, %L, %L)', b, '2026-06-01', '2026-09-30'), 'starts on'), 'antes del 1 de julio, no';
end $$;

-- ---------- 3. Cada línea de caja: mes de devengo, cuenta y fecha ----------
do $$ declare b uuid := (select v from public.ctx where k = 'B'); begin
  assert (select count(*) from erp.budget_cash_lines where budget_id = b) > 0, 'hay líneas';
  assert not exists (select 1 from erp.budget_cash_lines where budget_id = b
                     and (accrual_month is null or account is null or cash_date is null or kind is null)), 'todas con devengo, cuenta y fecha';
  assert (select count(distinct accrual_month) from erp.budget_cash_lines where budget_id = b) = 12, 'los 12 meses';
  -- fechas: ventas a 30 días, compras a 60, SS el mes siguiente, impuestos el 20 del mes siguiente al trimestre
  assert (select cash_date from erp.budget_cash_lines where budget_id = b and accrual_month = 6 and concept = 'sales' and account = '701') = date '2026-07-15',
    'las ventas de junio se cobran el 15-07';
  assert (select max(cash_date) from erp.budget_cash_lines where budget_id = b and accrual_month = 5 and concept like 'purchases%') = date '2026-07-14',
    'las compras de mayo se pagan el 14-07 (60 días)';
  assert (select cash_date from erp.budget_cash_lines where budget_id = b and accrual_month = 6 and concept = 'ss_employer') = date '2026-07-31',
    'la SS de junio, el 31-07';
  assert (select cash_date from erp.budget_cash_lines where budget_id = b and accrual_month = 5 and concept = 'igic') = date '2026-07-20',
    'el IGIC del 2.º trimestre, el 20-07';
  assert (select cash_date from erp.budget_cash_lines where budget_id = b and accrual_month = 12 and concept = 'irpf') = date '2027-01-20',
    'el IRPF del 4.º trimestre, el 20-01-2027 (AF-53 pendiente)';
  -- la verdura y el aceite, sin IGIC (AF-67); envases y condimentos al 7 %
  -- v0.86.0 · AF-116: la verdura (fresca y perecedera) va en su propia regla, a 30 días; el aceite sigue a 60
  -- v0.87.0 · AF-118: la pimienta picona es seca (no perecedera): pasa a 60 días con el aceite (900 al mes)
  assert (select sum(amount) from erp.budget_cash_lines where budget_id = b and accrual_month = 7 and concept = 'purchases_fresh') = 3100
     and (select cash_date from erp.budget_cash_lines where budget_id = b and accrual_month = 7 and concept = 'purchases_fresh') = date '2026-08-14',
    'verdura 3.100 (sin la pimienta picona), sin IGIC, a 30 días (14-08)';
  assert (select sum(amount) from erp.budget_cash_lines where budget_id = b and accrual_month = 7 and concept = 'purchases_food') = 6750
     and (select cash_date from erp.budget_cash_lines where budget_id = b and accrual_month = 7 and concept = 'purchases_food') = date '2026-09-13',
    'aceite 5.850 + pimienta picona 900, sin IGIC, a 60 días (13-09)';
  assert (select sum(amount) from erp.budget_cash_lines where budget_id = b and accrual_month = 7 and concept like 'purchases%') = 15636.03,
    'compras con IGIC 15.636,03';
end $$;

-- ---------- 4. El circulante previsto a 30-09-2026 (§3.4) ----------
do $$ declare b uuid := (select v from public.ctx where k = 'B'); r jsonb; begin
  r := erp.budget_working_capital(b, '2026-09-30');
  assert (r#>>'{assets,customers}')::numeric = 56817, 'clientes (ventas de septiembre con IGIC) 56.817';
  assert (r#>>'{assets,cash}')::numeric = 90276.50, 'tesorería 90.276,50';
  -- v0.86.0 · AF-116: verdura de septiembre 4.000 + resto de agosto y septiembre 23.272,06 (antes 31.272,06)
  -- v0.87.0 · AF-118: + la pimienta picona de agosto (150 cajas × 1 kg × 6 € = 900), que ahora va a 60 días
  assert (r#>>'{liabilities,suppliers}')::numeric = 28172.06, 'proveedores 28.172,06';
  assert (r#>>'{liabilities,creditors}')::numeric = 1061.44, 'acreedores de suministros 1.061,44';
  assert (r#>>'{liabilities,tax_igic}')::numeric = 9744.09, 'Hacienda, IGIC del 3.er trimestre 9.744,09';
  assert (r#>>'{liabilities,tax_irpf}')::numeric = 2304, 'Hacienda, IRPF del 3.er trimestre 2.304';
  assert (r#>>'{liabilities,social_security}')::numeric = 3699, 'Seguridad Social de septiembre 3.699';
  assert (r#>>'{liabilities,financing_need}')::numeric = 0 and (r#>>'{liabilities,staff}')::numeric = 0, 'sin deuda con el banco ni con la plantilla';
  assert (r->>'total_assets')::numeric = 147093.50 and (r->>'total_liabilities')::numeric = 44980.59, 'totales (AF-116: 4.000 menos de proveedores; AF-118: 900 más)';
  -- en octubre saldrán 12.048,09 de Hacienda
  assert (r#>>'{liabilities,tax_igic}')::numeric + (r#>>'{liabilities,tax_irpf}')::numeric = 12048.09, 'en octubre, 12.048,09 a Hacienda';
end $$;

-- ---------- 5. Necesidad de financiación ----------
do $$ declare b uuid := (select v from public.ctx where k = 'B'); r jsonb; j jsonb; w jsonb; begin
  perform erp.save_budget_cash_opening(jsonb_build_object('budget_id', b, 'date', '2026-07-01', 'amount', -50000));
  r := erp.budget_cash(b, null, null);
  j := public.mes(r, 7);
  assert (j->>'final')::numeric = -34606.56, 'julio: −50.000 + 15.393,44';
  assert (j->>'cash')::numeric = 0 and (j->>'financing_need')::numeric = 34606.56, 'sale como necesidad de financiación, no como tesorería negativa';
  assert (public.mes(r, 9)->>'cash')::numeric = 20276.50 and (public.mes(r, 9)->>'financing_need')::numeric = 0, 'septiembre ya en positivo';
  w := erp.budget_working_capital(b, '2026-07-31');
  assert (w#>>'{assets,cash}')::numeric = 0 and (w#>>'{liabilities,financing_need}')::numeric = 34606.56, 'en el circulante, una deuda';
  -- vuelve el dato del caso
  perform erp.save_budget_cash_opening(jsonb_build_object('budget_id', b, 'date', '2026-07-01', 'amount', 20000));
  assert (public.mes(erp.budget_cash(b, null, null), 9)->>'final')::numeric = 90276.50, 'otra vez 90.276,50';
  assert public.falla(format('select erp.save_budget_cash_opening(%L::jsonb)', jsonb_build_object('budget_id', b, 'date', '2030-01-01', 'amount', 1)),
    'budget year'), 'la fecha de partida, en el año del presupuesto';
end $$;

-- ---------- 6. Reglas editables, borrador y ficha ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); b uuid := (select v from public.ctx where k = 'B'); r jsonb; n int; begin
  -- cobrar a 60 días: las fechas de cobro se mueven un mes
  perform erp.save_budget_cash_rules(jsonb_build_object('company_id', e, 'rules', '[{"concept": "sales", "days": 60}]'::jsonb));
  assert (select cash_date from erp.budget_cash_lines where budget_id = b and accrual_month = 6 and account = '701') = date '2026-08-14',
    'a 60 días, las ventas de junio se cobran el 14-08';
  assert (select count(*) from erp.budget_cash_lines where budget_id = b and accrual_month = 12 and account = '701' and cash_date = date '2027-02-13') = 1,
    'y las de diciembre, en febrero del año siguiente';
  -- el IGIC de las ventas como parámetro (AF-68)
  perform erp.save_budget_cash_rules(jsonb_build_object('company_id', e, 'rules', '[{"concept": "sales", "days": 30, "rate": 0}]'::jsonb));
  assert not exists (select 1 from erp.budget_cash_lines where budget_id = b and account = '477'), 'IGIC de ventas al 0 %: sin repercutido';
  perform erp.save_budget_cash_rules(jsonb_build_object('company_id', e, 'rules', '[{"concept": "sales", "rate": 7}]'::jsonb));
  assert (public.mes(erp.budget_cash(b, null, null), 9)->>'final')::numeric = 90276.50, 'vuelta a los supuestos del caso';
  assert public.falla(format('select erp.save_budget_cash_rules(%L::jsonb)', jsonb_build_object('company_id', e, 'rules',
    '[{"concept": "sales", "rate": 150}]'::jsonb)), 'rate'), 'un tipo de más de 100, no';
  assert public.falla(format('select erp.save_budget_cash_rules(%L::jsonb)', jsonb_build_object('company_id', e, 'rules',
    '[{"concept": "loans"}]'::jsonb)), 'Unknown'), 'un concepto que no existe, no';
  -- en borrador no hay líneas; al aprobar vuelven
  perform erp.set_budget_status(jsonb_build_object('budget_id', b, 'status', 'draft'));
  assert not exists (select 1 from erp.budget_cash_lines where budget_id = b), 'en borrador, sin líneas';
  r := erp.set_budget_status(jsonb_build_object('budget_id', b, 'status', 'approved'));
  select count(*) into n from erp.budget_cash_lines where budget_id = b;
  assert n > 0 and (r->>'cash_lines')::int = n, 'aprobado, con sus líneas: ' || n;
end $$;
-- la ficha manda: si cambia el precio estándar del aceite, cambian las compras
reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); b uuid := (select v from public.ctx where k = 'B'); v1 numeric; v2 numeric; begin
  select sum(amount) into v1 from erp.budget_cash_lines where budget_id = b and accrual_month = 7 and concept = 'purchases_food';
  update erp.cost_standards set std_price = 6 where company_id = e and year = 2026 and concept = 'Aceite';
  select sum(amount) into v2 from erp.budget_cash_lines where budget_id = b and accrual_month = 7 and concept = 'purchases_food';
  assert v2 - v1 = 1170, 'aceite a 6 €/kg: +1.170 € de compras (1.170 kg al mes): ' || (v2 - v1)::text;
  update erp.cost_standards set std_price = 5 where company_id = e and year = 2026 and concept = 'Aceite';
  assert (select sum(amount) from erp.budget_cash_lines where budget_id = b and accrual_month = 7 and concept = 'purchases_food') = v1, 'y vuelve';
end $$;
set role authenticated;

-- ---------- 7. Permisos y borrado ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); b uuid := (select v from public.ctx where k = 'B'); m uuid := (select v from public.ctx where k = 'M'); begin
  assert not exists (select 1 from erp.budget_cash_lines where company_id = e), 'RLS: otra empresa no ve las líneas de caja';
  assert not exists (select 1 from erp.budget_cash_rules where company_id = e), 'ni las reglas';
  assert public.falla(format('select erp.budget_cash(%L)', b), 'not found'), 'ni el presupuesto de tesorería';
  assert public.falla(format('select erp.budget_working_capital(%L)', b), 'not found'), 'ni el circulante previsto';
  assert public.falla(format('select erp.budget_flexible(%L)', m), 'not found'), 'ni el flexible';
  assert public.falla(format('select erp.save_budget_cash_rules(%L::jsonb)', jsonb_build_object('company_id', e, 'rules', '[]'::jsonb)), 'permission'),
    'ni cambia las reglas';
  assert public.falla(format('select erp.save_budget_cash_opening(%L::jsonb)', jsonb_build_object('budget_id', b, 'date', '2026-07-01', 'amount', 0)), 'permission'),
    'ni la tesorería de partida';
  assert public.falla('insert into erp.budget_cash_lines (budget_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
    values (gen_random_uuid(), gen_random_uuid(), 1, ''sales'', ''701'', 1, current_date, ''collection'', ''customers'')', 'permission denied'),
    'sin escritura directa';
  assert public.falla('select erp.budget_cash_build(gen_random_uuid())', 'permission denied'), 'la generación es interna';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); n int; t text; begin
  while erp.purge_company_step(e, 5000) > 0 loop end loop;
  perform erp.purge_company_step(e, 5000);
  foreach t in array array['budgets', 'budget_cash_lines', 'budget_cash_rules'] loop
    execute format('select count(*) from erp.%I where company_id = %L', t, e) into n;
    assert n = 0, 'borrado: ' || t;
  end loop;
  assert not exists (select 1 from erp.companies where id = e), 'la empresa, borrada';
end $$;

\echo 'FASE 108 OK · Costes XI'
