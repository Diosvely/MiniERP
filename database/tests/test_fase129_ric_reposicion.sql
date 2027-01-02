-- =====================================================================
-- PRUEBAS FASE 129 · Reserva para Inversiones en Canarias y reserva de reposición de mobiliario (migración 0145 · v1.9.0)
-- ---------------------------------------------------------------------
--   1. el ejemplo de 600.000: tope 406.451,61; con 300.000, impuesto 75.000, ahorro 75.000 y neto 525.000; los dos asientos;
--   2. el tope por la base (no negativa), lo que no se deja hacer y deshacer la dotación;
--   3. el plan con bienes de verdad: 100 % a 31-12-2028; la mitad como mucho en valores; 50.000 sin invertir → 12.500 y sus intereses;
--   4. la baja anticipada del equipo de cocina (49.000) y su sustitución; la reserva usada antes de tiempo;
--   5. la regularización, solo al confirmarla; y anular su asiento;
--   6. el hotel, cargado como la web: beneficio, tope y dotación del 50 %; cierre, reparto y plan a escala;
--   7. la reserva de reposición: 16.663,79 en julio, sin asientos, y el traspaso entre bancos;
--   8. Salsas, con el año cerrado; una empresa de la Península; 9. permisos; 10. borrar las empresas.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'hotel@test.local'), ('00000000-0000-0000-0000-0000000000b1', 'otro@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'member', 9), ('00000000-0000-0000-0000-0000000000b1', 'member', 9)
on conflict (user_id) do update set max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
create or replace function public.e(k text) returns uuid language sql stable as $$ select c.v from public.ctx c where c.k = $1 $$;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin execute sql; return false;
exception when others then
  if sqlerrm not like '%' || texto || '%' then raise exception 'Error distinto del esperado (%): %', texto, sqlerrm; end if;
  return true;
end $$;
grant execute on function public.falla(text, text) to authenticated;
-- haber − debe de una cuenta en los asientos normales de un día
create or replace function public.dia(e uuid, p text, d date) returns numeric language sql stable as $$
  select coalesce(sum(l.credit - l.debit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date = d and g.account_no like p || '%' $$;
create or replace function public.asientos(e uuid) returns bigint language sql stable as $$ select count(*) from erp.journal_entries j where j.company_id = e $$;
create or replace function public.ric(e uuid, d date, plan boolean default false, skip uuid[] default '{}', tipo numeric default null) returns jsonb language sql stable as $$ select erp.ric_status(e, d, plan, skip, tipo)->'allocations'->0 $$;
create or replace function public.aviso(s jsonb, c text) returns jsonb language sql immutable as $$ select x from jsonb_array_elements(s->'alerts') x where x->>'code' = c $$;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 1. El ejemplo: 600.000 de beneficio, reserva legal cubierta y 100.000 de dividendo ----------
insert into erp.companies (name, industry, tax_territory, legal_form, control_mode, created_by) values ('Ejemplo RIC, S. L. (ficticia)', 'services', 'canary_islands', 'sl', 'guided', auth.uid());
insert into public.ctx select 'E', id from erp.companies where name like 'Ejemplo RIC%';
do $$ declare e uuid := public.e('E'); r uuid; l jsonb; x jsonb; n bigint; c text; begin
  perform erp.create_fiscal_year(e, 2026);
  foreach c in array array['57200001:Banco', '10000001:Capital social', '11200001:Reserva legal', '70500001:Prestación de servicios', '21500001:Mobiliario', '21300001:Maquinaria'] loop perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2)); end loop;
  perform erp.case_entry(e, '2026-01-02', 'Aportación inicial', '[["57200001", 120000, 0], ["10000001", 0, 100000], ["11200001", 0, 20000]]');
  perform erp.case_entry(e, '2026-12-30', 'Servicios del año', '[["57200001", 600000, 0], ["70500001", 0, 600000]]');
  r := erp.corporate_tax_prepare(e, 2026); perform erp.corporate_tax_settings(r, 'general', false);
  l := erp.ric_limit(e, 2026, 100000, 0, null, 300000);
  assert (l->>'limit')::numeric = 406451.61 and l->>'limited_by' = 'profit' and (l->>'rate')::numeric = 25, 'el tope: ' || l::text;
  assert (l#>>'{without,tax}')::numeric = 150000 and (l#>>'{without,net}')::numeric = 450000, 'sin RIC';
  assert (l#>>'{chosen,tax}')::numeric = 75000 and (l#>>'{chosen,saving}')::numeric = 75000 and (l#>>'{chosen,net}')::numeric = 525000 and (l#>>'{chosen,voluntary}')::numeric = 125000 and (l#>>'{chosen,ok}')::boolean, 'con 300.000: ' || (l->'chosen')::text;
  assert erp.ric_limit(e, 2026, 100000)->'limit' = l->'limit', 'la reserva legal está cubierta: la obligatoria es cero';
  assert (erp.ric_limit(e, 2026, 100000, 0, 25)->>'limit')::numeric = 406451.61, 'con el tipo a mano';
  assert (erp.ric_limit(e, 2026, 100000, 0, null, 406451.62)#>>'{chosen,ok}')::boolean is false, 'un céntimo más ya no cabe';
  -- la dotación y el impuesto
  n := public.asientos(e);
  assert public.falla(format('select erp.ric_allocate(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'amount', 406451.62, 'dividend', 100000)), 'above its limit') and public.asientos(e) = n, 'por encima del tope, ni un asiento';
  x := erp.ric_allocate(jsonb_build_object('company_id', e, 'year', 2026, 'amount', 300000, 'dividend', 100000));
  insert into public.ctx values ('A', (x->>'id')::uuid);
  assert (x->>'tax')::numeric = 75000 and (x->>'saving')::numeric = 75000 and (x->>'net_result')::numeric = 525000 and x->>'deadline' = '2029-12-31', 'la dotación: ' || x::text;
  assert public.dia(e, '6300', '2026-12-31') = -75000 and public.dia(e, '4752', '2026-12-31') = 75000 and public.dia(e, '114', '2026-12-31') = 0 and public.asientos(e) = n + 1, 'el asiento del impuesto; la RIC no es un gasto';
  -- en el modelo 200 es un ajuste negativo
  assert (select (a.kind, a.direction, a.amount, a.article) = ('permanent', 'decrease', 300000::numeric, 'Ley 19/1994 art. 27') from erp.corporate_tax_adjustments a where a.company_id = e and a.origin = 'ric'), 'el ajuste de la declaración';
  assert (erp.corporate_tax_calc(e, 2026)->>'taxable_base')::numeric = 300000, 'la base reducida';
  assert (erp.ric_limit(e, 2026, 100000, 0)->>'limit')::numeric = 406451.61, 'con la RIC ya dotada, el tope no cambia';
  assert public.falla(format('select erp.ric_distribute(%L, %L)', public.e('A'), '2027-06-30'), 'Close the year'), 'antes del reparto, el cierre';
  perform erp.close_fiscal_year(e, 2026, true);
  x := erp.equity_distribution_preview(jsonb_build_object('company_id', e, 'date', '2027-06-30'));
  assert (x->>'ric')::numeric = 300000 and (x->>'dividend')::numeric = 100000 and (x->>'voluntary')::numeric = 125000 and (x->>'ok')::boolean, 'Operaciones societarias ya la trae: ' || x::text;
  x := erp.equity_distribution_preview(jsonb_build_object('company_id', e, 'date', '2027-06-30', 'dividend', 200000));
  assert not (x->>'ok')::boolean and x->'warnings' @> '[{"code": "ric_above_limit"}]', 'más dividendo deja la RIC por encima del 90 %';
  assert public.falla(format('select erp.ric_distribute(%L, %L)', public.e('A'), '2028-06-30'), 'during 2027');
  perform erp.ric_distribute(public.e('A'), '2027-06-30');
  assert public.dia(e, '129', '2027-06-30') = -525000 and public.dia(e, '526', '2027-06-30') = 100000 and public.dia(e, '1149', '2027-06-30') = 300000 and public.dia(e, '113', '2027-06-30') = 125000, 'el reparto';
  assert public.falla(format('select erp.ric_distribute(%L, %L)', public.e('A'), '2027-07-30'), 'already distributed') and public.falla(format('select erp.ric_cancel(%L)', public.e('A')), 'already distributed');
end $$;

-- ---------- 2. La base no negativa y deshacer ----------
insert into erp.companies (name, industry, tax_territory, legal_form, control_mode, created_by) values ('Beneficio pequeño, S. L. (ficticia)', 'services', 'canary_islands', 'sl', 'guided', auth.uid());
insert into public.ctx select 'P', id from erp.companies where name like 'Beneficio pequeño%';
do $$ declare e uuid := public.e('P'); r uuid; l jsonb; x jsonb; c text; begin
  perform erp.create_fiscal_year(e, 2026);
  foreach c in array array['57200001:Banco', '10000001:Capital social', '11200001:Reserva legal', '70500001:Prestación de servicios'] loop perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2)); end loop;
  perform erp.case_entry(e, '2026-01-02', 'Aportación inicial', '[["57200001", 12000, 0], ["10000001", 0, 10000], ["11200001", 0, 2000]]');
  perform erp.case_entry(e, '2026-12-30', 'Servicios del año', '[["57200001", 10000, 0], ["70500001", 0, 10000]]');
  r := erp.corporate_tax_prepare(e, 2026); perform erp.corporate_tax_settings(r, 'general', false);
  -- un ajuste que deja la base en 2.000: el 90 % del beneficio daría mucho más, y la base manda
  perform erp.corporate_tax_manual(jsonb_build_object('return_id', r, 'kind', 'permanent', 'direction', 'decrease', 'concept', 'Ingreso exento (ficticio)', 'amount', 8000));
  l := erp.ric_limit(e, 2026);
  assert (l->>'limit')::numeric = 2000 and l->>'limited_by' = 'base' and (l#>>'{at_limit,tax}')::numeric = 0, 'la base queda en cero: ' || l::text;
  x := erp.ric_allocate(jsonb_build_object('company_id', e, 'year', 2026, 'amount', 2000));
  assert (erp.corporate_tax_calc(e, 2026)->>'taxable_base')::numeric = 0 and (x->>'net_result')::numeric = 10000, 'base 0 y sin impuesto';
  assert public.falla(format('select erp.ric_allocate(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'amount', 1)), 'already has its RIC');
  -- si después cambian los ajustes, el impuesto no se vuelve a contabilizar con una RIC que ya no cabe
  perform erp.corporate_tax_cancel(e, 2026);
  assert public.falla(format('select erp.corporate_tax_include(%L, false)', (select a.id from erp.corporate_tax_adjustments a where a.company_id = e and a.origin = 'ric')), 'undoing its allocation');
  perform erp.corporate_tax_manual(jsonb_build_object('return_id', r, 'kind', 'permanent', 'direction', 'decrease', 'concept', 'Otro ingreso exento (ficticio)', 'amount', 500));
  assert public.falla(format('select erp.corporate_tax_post(%L, 2026)', e), 'above its limit');
  perform erp.ric_cancel((x->>'id')::uuid);
  assert not exists (select 1 from erp.ric_allocations where company_id = e) and not exists (select 1 from erp.corporate_tax_adjustments where company_id = e and origin = 'ric') and (erp.corporate_tax_calc(e, 2026)->>'taxable_base')::numeric = 1500, 'deshecha del todo';
  perform erp.corporate_tax_post(e, 2026);
  assert public.falla(format('select erp.ric_allocate(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'amount', 100)), 'already posted');
  -- sin beneficio que se quede en la empresa no hay RIC
  assert (erp.ric_limit(e, 2026, 50000)->>'limit')::numeric = 0 and erp.ric_limit(e, 2026, 50000)->>'limited_by' = 'none';
end $$;

-- ---------- 3. El plan de inversión con bienes de verdad ----------
do $$ declare e uuid := public.e('E'); a uuid := public.e('A'); h uuid; c uuid; s uuid; i_h uuid; i_c uuid; i_s uuid; x jsonb; y int; begin
  for y in 2028..2030 loop perform erp.create_fiscal_year(e, y); end loop;
  select asset_id into h from erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', '40 habitaciones', 'asset_account_no', '21500001', 'start_date', '2027-06-01', 'cost', 180000, 'useful_life_months', 120));
  select asset_id into c from erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', 'Equipo de cocina', 'asset_account_no', '21300001', 'start_date', '2028-01-01', 'cost', 70000, 'useful_life_months', 120));
  select asset_id into s from erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', 'Placas solares', 'asset_account_no', '21300001', 'start_date', '2028-10-01', 'cost', 50000, 'useful_life_months', 240));
  insert into public.ctx values ('cocina', c), ('placas', s);
  assert public.falla(format('select erp.save_ric_investment(%L::jsonb)', jsonb_build_object('allocation_id', a, 'description', 'Cocina', 'kind', 'A', 'amount', 70000, 'in_service_date', '2028-01-01')), 'choose its asset');
  assert public.falla(format('select erp.save_ric_investment(%L::jsonb)', jsonb_build_object('allocation_id', a, 'description', 'Antes de tiempo', 'kind', 'B', 'amount', 70000, 'planned_date', '2026-12-31')), 'from 1 January 2027');
  assert public.falla(format('select erp.save_ric_investment(%L::jsonb)', jsonb_build_object('allocation_id', a, 'description', 'Cocina', 'kind', 'A', 'amount', 70000.01, 'asset_id', c)), 'most it can cover');
  i_h := (erp.save_ric_investment(jsonb_build_object('allocation_id', a, 'description', 'Renovar 40 habitaciones', 'kind', 'A', 'amount', 180000, 'asset_id', h))->>'id')::uuid;
  i_c := (erp.save_ric_investment(jsonb_build_object('allocation_id', a, 'description', 'Equipo nuevo de cocina', 'kind', 'A', 'amount', 70000, 'asset_id', c))->>'id')::uuid;
  i_s := (erp.save_ric_investment(jsonb_build_object('allocation_id', a, 'description', 'Placas solares', 'kind', 'C', 'amount', 50000, 'planned_date', '2028-10-01'))->>'id')::uuid;
  insert into public.ctx values ('i_c', i_c), ('i_s', i_s);
  -- lo planificado solo cuenta si se pide
  x := public.ric(e, '2028-12-31');
  assert (x->>'done')::numeric = 250000 and (x->>'pending')::numeric = 50000 and x->>'light' = 'green', 'falta un año: aún hay tiempo: ' || x::text;
  assert public.aviso(public.ric(e, '2029-01-01'), 'hurry') is not null and public.ric(e, '2029-01-01')->>'light' = 'amber', 'el último año avisa';
  x := public.ric(e, '2028-12-31', true);
  assert (x->>'as_planned')::numeric = 50000 and (x->>'invested_pct')::numeric = 100, 'si se cumple el plan';
  -- la variante: 50.000 sin invertir al acabar el plazo
  x := public.ric(e, '2029-12-31', true, array[i_s]);
  assert (x->>'pending')::numeric = 50000 and x->>'light' = 'red' and x->>'days_left' = '0' and (x#>>'{regularize,amount}')::numeric = 50000 and (x#>>'{regularize,quota}')::numeric = 12500, 'la cuota: ' || x::text;
  assert (x#>>'{regularize,days}')::int = 1096 and (x#>>'{regularize,interest}')::numeric = round(12500 * 0.040625 * 1096 / 365, 2) and (x#>>'{regularize,interest}')::numeric = 1524.83, 'los intereses al 4,0625 %: ' || (x->'regularize')::text;
  assert (public.ric(e, '2029-12-31', true, array[i_s], 5)#>>'{regularize,interest}')::numeric = round(12500 * 0.05 * 1096 / 365, 2), 'y al 5 %';
  assert (select sum((l->>'debit')::numeric - (l->>'credit')::numeric) from jsonb_array_elements(x#>'{regularize,lines}') l) = 0 and x#>'{regularize,lines}' @> '[{"account": "1149", "debit": 50000}, {"account": "113", "credit": 50000}]', 'el asiento propuesto cuadra y libera la reserva';
  assert public.ric(e, '2029-12-30')->'regularize' = 'null'::jsonb, 'un día antes aún no hay incumplimiento';
  -- cumplido de verdad: 100 % a 31-12-2028 y cinco años de vigilancia
  perform erp.save_ric_investment(jsonb_build_object('allocation_id', a, 'id', i_s, 'description', 'Placas solares', 'kind', 'C', 'amount', 50000, 'asset_id', s));
  x := public.ric(e, '2028-12-31');
  assert (x->>'done')::numeric = 300000 and (x->>'invested_pct')::numeric = 100 and x->>'light' = 'green' and x->>'keep_until' = '2033-10-01', 'todo invertido: ' || x::text;
  assert (select array_agg(left(q->>'keep_until', 4) order by n) from jsonb_array_elements(x->'investments') with ordinality z(q, n)) = array['2032', '2033', '2033'], 'vigiladas hasta 2032 y 2033';
  -- los valores, la mitad como mucho
  assert public.falla(format('select erp.save_ric_investment(%L::jsonb)', jsonb_build_object('allocation_id', a, 'description', 'Valores', 'kind', 'D', 'amount', 150000.01, 'planned_date', '2028-06-01')), 'half of the allocation');
  x := erp.save_ric_investment(jsonb_build_object('allocation_id', a, 'description', 'Valores', 'kind', 'D', 'amount', 150000, 'planned_date', '2028-06-01'));
  assert public.falla(format('select erp.save_ric_investment(%L::jsonb)', jsonb_build_object('allocation_id', a, 'description', 'Más valores', 'kind', 'D', 'amount', 1, 'planned_date', '2028-06-01')), 'half of the allocation');
  perform erp.delete_ric_investment((x->>'id')::uuid);
end $$;

-- ---------- 4. La baja anticipada ----------
do $$ declare e uuid := public.e('E'); a uuid := public.e('A'); x jsonb; r record; n uuid; v uuid; begin
  perform erp.post_depreciation(e, d::date) from unnest(array['2027-12-31', '2028-12-31', '2029-12-31']) d;
  select * into r from erp.dispose_asset(jsonb_build_object('asset_id', public.e('cocina'), 'disposal_date', '2030-12-31'));
  assert r.net_book_value = 49000, 'el valor neto: ' || r.net_book_value;
  x := public.ric(e, '2031-01-15');
  assert (public.aviso(x, 'replace')->>'amount')::numeric = 49000 and public.aviso(x, 'replace')->>'date' = '2031-06-30' and x->>'light' = 'amber' and x->'regularize' = 'null'::jsonb, 'pide sustituirlo: ' || x::text;
  x := public.ric(e, '2031-07-01');
  assert public.aviso(x, 'not_replaced') is not null and x->>'light' = 'red' and (x#>>'{regularize,amount}')::numeric = 70000 and (x#>>'{regularize,quota}')::numeric = 17500, 'pasados seis meses, se pierde la reducción: ' || x::text;
  -- otro bien de menos valor no sirve; de 49.000, sí
  perform erp.create_fiscal_year(e, 2031);
  select asset_id into n from erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', 'Cocina de repuesto', 'asset_account_no', '21300001', 'start_date', '2031-03-01', 'cost', 49000, 'useful_life_months', 120));
  v := (erp.save_ric_investment(jsonb_build_object('allocation_id', a, 'description', 'Cocina de repuesto', 'kind', 'A', 'amount', 48999.99, 'asset_id', n, 'replaces_id', public.e('i_c')))->>'id')::uuid;
  assert public.ric(e, '2031-07-01')->>'light' = 'red', 'no llega al valor neto';
  perform erp.save_ric_investment(jsonb_build_object('allocation_id', a, 'id', v, 'description', 'Cocina de repuesto', 'kind', 'A', 'amount', 49000, 'asset_id', n, 'replaces_id', public.e('i_c')));
  x := public.ric(e, '2031-07-01');
  assert x->>'light' = 'green' and jsonb_array_length(x->'alerts') = 0 and (x->>'done')::numeric = 300000, 'sustituido, y no suma dos veces: ' || x::text;
  -- la reserva no se puede tocar mientras dure el mantenimiento
  assert public.ric(e, '2027-07-01')->>'light' = 'green';
end $$;
do $$ declare e uuid := public.e('E'); x jsonb; begin
  perform erp.case_entry(e, '2027-09-01', 'Se reparte parte de la RIC (no se puede)', '[["1149", 40000, 0], ["57200001", 0, 40000]]');
  x := public.ric(e, '2027-09-01');
  assert (public.aviso(x, 'reserve_used')->>'amount')::numeric = 40000 and (x#>>'{regularize,quota}')::numeric = 10000 and not (x#>'{regularize,lines}' @> '[{"account": "1149"}]'), 'la reserva usada pierde la reducción: ' || x::text;
  perform erp.case_entry(e, '2027-09-01', 'Se repone', '[["57200001", 40000, 0], ["1149", 0, 40000]]');
  assert public.ric(e, '2027-09-01')->>'light' = 'green';
end $$;

-- ---------- 5. La regularización, solo si la persona la confirma ----------
do $$ declare e uuid := public.e('E'); a uuid := public.e('A'); x jsonb; n bigint; v uuid; begin
  assert public.falla(format('select erp.ric_regularize(%L, %L)', a, '2029-12-31'), 'nothing to regularise');
  perform erp.save_ric_investment(jsonb_build_object('allocation_id', a, 'id', public.e('i_s'), 'description', 'Placas solares', 'kind', 'C', 'amount', 50000, 'planned_date', '2028-10-01'));
  n := public.asientos(e);
  x := public.ric(e, '2029-12-31');
  assert (x#>>'{regularize,quota}')::numeric = 12500 and public.asientos(e) = n, 'mirar no contabiliza';
  x := erp.ric_regularize(a, '2029-12-31');
  assert public.asientos(e) = n + 1 and public.dia(e, '633', '2029-12-31') = -12500 and public.dia(e, '669', '2029-12-31') = -1524.83 and public.dia(e, '4752', '2029-12-31') = 14024.83 and public.dia(e, '1149', '2029-12-31') = -50000 and public.dia(e, '113', '2029-12-31') = 50000, 'el asiento confirmado: ' || x::text;
  x := public.ric(e, '2029-12-31');
  assert (x->>'regularized')::numeric = 50000 and x->'regularize' = 'null'::jsonb and x->>'light' = 'green' and public.aviso(x, 'reserve_used') is null, 'ya no se debe nada: ' || x::text;
  assert public.falla(format('select erp.ric_regularize(%L, %L)', a, '2029-12-31'), 'nothing to regularise'), 'no se repite';
  select z.entry_id into v from erp.ric_regularizations z where z.allocation_id = a;
  perform erp.reverse_entry(v, '2029-12-31', 'Prueba');
  assert (public.ric(e, '2029-12-31')#>>'{regularize,quota}')::numeric = 12500, 'anulado el asiento, se vuelve a proponer';
end $$;

-- ---------- 6. El hotel, cargado como la web ----------
set statement_timeout = '8s';
insert into public.ctx select 'H', (erp.create_case_company('cardon_azul', 'full')->>'company_id')::uuid;
do $$ begin assert erp.hotel_ric_state(public.e('H')) is null, 'a medio cargar no se ofrece'; end $$;
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.flash_case_setup(public.e('H')) \g /dev/null
select erp.flash_case_setup(public.e('H')) \g /dev/null

-- ---------- 7. La reserva de reposición (antes del cierre, para ver que no crea asientos) ----------
do $$ declare h uuid := public.e('H'); r jsonb; n bigint := public.asientos(public.e('H')); x jsonb; begin
  r := erp.ffe_reserve(h, '2026-07-01');
  assert (r#>>'{this_month,revenue}')::numeric = 416594.71 and (r#>>'{this_month,reserve}')::numeric = 16663.79, 'julio: ' || (r->'this_month')::text;
  r := erp.ffe_reserve(h);
  assert r->>'month' = '2026-12-01' and jsonb_array_length(r->'months') = 12 and (r->>'reserve')::numeric = 194383.40 and (r->>'spent')::numeric = 0 and (r->>'depreciation')::numeric = 360000, 'el año: ' || (r - 'months')::text;
  assert (r->>'reserve')::numeric = (select sum(round((q->>'revenue')::numeric * 0.04, 2)) from jsonb_array_elements(r->'months') q), 'cada mes, su 4 %';
  perform erp.save_ffe_rule(jsonb_build_object('company_id', h, 'pct', 3, 'start_month', '2026-07-15'));
  assert (erp.ffe_reserve(h, '2026-07-31')->>'reserve')::numeric = round(416594.71 * 0.03, 2), 'con otro porcentaje y otro mes de inicio';
  perform erp.save_ffe_rule(jsonb_build_object('company_id', h, 'pct', 4, 'start_month', '2026-01-01'));
  assert public.falla(format('select erp.save_ffe_rule(%L::jsonb)', jsonb_build_object('company_id', h, 'pct', 0, 'start_month', '2026-01-01')), 'percentage of revenue');
  assert public.falla(format('select erp.save_ffe_rule(%L::jsonb)', jsonb_build_object('company_id', h, 'pct', 4, 'start_month', '2026-01-01', 'asset_prefixes', '["57"]'::jsonb)), 'start with 21');
  assert public.asientos(h) = n, 'ningún asiento';
end $$;
begin;
do $$ declare h uuid := public.e('H'); r jsonb; x jsonb; n bigint := public.asientos(public.e('H')); begin
  assert public.falla(format('select erp.ffe_transfer(%L::jsonb)', jsonb_build_object('company_id', h, 'date', '2026-07-31', 'amount', 999999, 'from_account_no', '57200001')), 'still to be set aside');
  x := erp.ffe_transfer(jsonb_build_object('company_id', h, 'date', '2026-07-31', 'amount', 16663.79, 'from_account_no', '57200001'));
  assert public.asientos(h) = n + 1 and public.dia(h, x->>'account_no', '2026-07-31') = -16663.79 and x->>'account_no' <> '57200001', 'un traspaso entre bancos: ' || x::text;
  r := erp.ffe_reserve(h, '2026-07-01');
  assert (r->>'bank')::numeric = 16663.79 and (r->>'to_transfer')::numeric = (r->>'reserve')::numeric - 16663.79, 'lo apartado: ' || (r - 'months')::text;
  assert erp.ffe_transfer(jsonb_build_object('company_id', h, 'date', '2026-07-31', 'amount', 1000, 'from_account_no', '57200001'))->>'account_no' = x->>'account_no', 'la segunda vez usa la misma cuenta';
end $$;
rollback;

-- ---------- 6 (sigue). La RIC del hotel ----------
do $$ declare h uuid := public.e('H'); l jsonb; begin
  assert erp.hotel_ric_state(h) = 'pending';
  l := erp.ric_limit(h, 2026, 100000);
  assert (l->>'profit')::numeric = 1099052.87 and (l->>'rate')::numeric = 23 and l->>'regime' = 'erd', 'el beneficio de 2026';
  assert (l->>'limit')::numeric = 731816.73, 'el tope: ' || (l->>'limit')::text;
  -- la fórmula, a mano: neto 846.270,71 + 0,23 R; la reserva legal es el 10 %; R = 0,9 × (0,9 × neto − 100.000)
  assert abs((l->>'limit')::numeric - (0.9 * (0.9 * (1099052.87 * 0.77) - 100000)) / (1 - 0.9 * 0.9 * 0.23)) < 0.02, 'igual que la fórmula';
end $$;
create temp table checks_antes as select c.code, c.status, c.actual from erp.integrity_checks(public.e('H'), 2026) c where c.status not in ('ok', 'n/a');
create temp table kpi_antes as select erp.hotel_kpis(public.e('H'), 2026, 12) - 'x' as k, erp.daily_flash(public.e('H'), '2026-12-15') as f;
select erp.hotel_ric_case(public.e('H')) \g /dev/null
set statement_timeout = 0;
do $$ declare h uuid := public.e('H'); s jsonb; begin
  assert erp.hotel_ric_state(h) = 'done' and public.falla(format('select erp.hotel_ric_case(%L)', h), 'already in this company');
  assert (select (a.amount, a.dividend, a.legal_reserve, a.tax_saving) = (365908.37, 100000.00, 93042.96, 84158.92) from erp.ric_allocations a where a.company_id = h), 'la mitad del tope';
  assert (erp.ric_limit(h, 2026, 100000)->>'limit')::numeric = 731816.73 and (select a.limit_amount = 731816.73 and a.legal_auto from erp.ric_allocations a where a.company_id = h), 'cerrado y repartido, el tope sale igual que el día de la dotación';
  assert public.dia(h, '6300', '2026-12-31') = -168623.24 and public.dia(h, '4752', '2026-12-31') = 168623.24, 'el impuesto';
  assert public.dia(h, '129', '2027-06-30') = -930429.63 and public.dia(h, '526', '2027-06-30') = 100000 and public.dia(h, '112', '2027-06-30') = 93042.96 and public.dia(h, '1149', '2027-06-30') = 365908.37 and public.dia(h, '113', '2027-06-30') = 371478.30, 'el reparto';
  s := public.ric(h, '2028-12-31', true);
  assert (s->>'invested_pct')::numeric = 100 and (s->>'as_planned')::numeric = 365908.37 and (s->>'done')::numeric = 0, 'si se cumple el plan';
  assert (select array_agg((q->>'amount')::numeric order by n) from jsonb_array_elements(s->'investments') with ordinality z(q, n)) = array[219545.02, 85378.62, 60984.73], 'a escala: ' || (s->'investments')::text;
  s := public.ric(h, '2029-12-31', true, array(select i.id from erp.ric_investments i where i.company_id = h and i.kind = 'C'));
  assert (s#>>'{regularize,amount}')::numeric = 60984.73 and (s#>>'{regularize,quota}')::numeric = 12196.95, 'sin las placas, al tipo de 2029, el año en que se incumple (AF-151): 60.984,73 × 20 %, y no el 23 % de 2026: ' || (s->'regularize')::text;
  assert erp.hotel_kpis(h, 2026, 12) = (select k from kpi_antes), 'la ficha de diciembre no cambia con el cierre';
  -- hasta la 0163, «invoice_partner» saltaba en falso con los 365 tiques diarios del bar, que se cobran en el acto
  assert (select c.status from erp.integrity_checks(h, 2026) c where c.code = 'invoice_partner') = 'ok', 'los tiques del bar cuadran';
  assert not exists (select 1 from erp.integrity_checks(h, 2026) c where c.status not in ('ok', 'n/a') and not exists (select 1 from checks_antes a where a.code = c.code and a.actual = c.actual)), 'el cierre no rompe ningún invariante';
  assert public.falla(format('select erp.hotel_front_case(%L)', h), 'is closed') and public.falla(format('select erp.hotel_prepaid_case(%L)', h), 'is closed') and erp.hotel_prepaid_state(h) = 'closed' and erp.booking_screen(h)->>'case' = 'closed', 'con 2026 cerrado, los otros pasos ya no se ofrecen';
  assert (erp.ffe_reserve(h, '2026-12-01')->>'reserve')::numeric = 194383.40, 'el cierre no toca la reserva de reposición';
end $$;

-- ---------- 8. Otras empresas ----------
insert into public.ctx select 'S', (erp.create_case_company('salsas_laurisilva', 'full')->>'company_id')::uuid;
select erp.case_continue(public.e('S'), 12) \g /dev/null
do $$ declare s uuid := public.e('S'); l jsonb; begin
  l := erp.ric_limit(s, 2026);
  assert l->>'year_status' = 'closed' and (l->>'profit')::numeric = 45323.54 and (l->>'limit')::numeric = 35289.10, 'Salsas, microempresa con dos tramos: ' || l::text;
  assert (l->>'limit')::numeric = trunc(0.9 * (l#>>'{at_limit,undistributed}')::numeric, 2), 'el 90 % de lo que se queda, sin la reserva legal';
  assert public.falla(format('select erp.ric_allocate(%L::jsonb)', jsonb_build_object('company_id', s, 'year', 2026, 'amount', 1000)), 'is closed');
  assert erp.ffe_reserve(s)->'rule' = 'null'::jsonb and public.falla(format('select erp.ffe_transfer(%L::jsonb)', jsonb_build_object('company_id', s, 'date', '2026-07-31', 'amount', 1)), 'percentage');
  assert jsonb_array_length(erp.ric_status(s, '2026-12-31')->'allocations') = 0 and public.falla(format('select erp.hotel_ric_case(%L)', s), 'only for the hotel');
end $$;
insert into erp.companies (name, industry, tax_territory, legal_form, control_mode, created_by) values ('Peninsular, S. L. (ficticia)', 'services', 'mainland', 'sl', 'guided', auth.uid());
do $$ declare m uuid := (select id from erp.companies where name like 'Peninsular%'); begin
  perform erp.create_fiscal_year(m, 2026);
  assert public.falla(format('select erp.ric_limit(%L, 2026)', m), 'Canary Islands');
end $$;

-- ---------- 9. Permisos ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false) \gset
do $$ declare e uuid := public.e('E'); a uuid := public.e('A'); q text; begin
  assert (select count(*) from erp.ric_allocations) = 0 and (select count(*) from erp.ric_investments) = 0 and (select count(*) from erp.ric_regularizations) = 0 and (select count(*) from erp.ffe_reserve_rules) = 0, 'otra persona no ve nada';
  foreach q in array array[format('select erp.ric_limit(%L, 2026)', e), format('select erp.ric_status(%L, %L)', e, '2028-01-01'), format('select erp.ffe_reserve(%L)', e)] loop assert public.falla(q, 'no permission'), q; end loop;
  foreach q in array array[format('select erp.ric_allocate(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'amount', 1)), format('select erp.ric_distribute(%L, %L)', a, '2027-06-30'), format('select erp.ric_cancel(%L)', a),
      format('select erp.save_ric_investment(%L::jsonb)', jsonb_build_object('allocation_id', a)), format('select erp.delete_ric_investment(%L)', public.e('i_c')), format('select erp.ric_regularize(%L, %L)', a, '2029-12-31'),
      format('select erp.save_ffe_rule(%L::jsonb)', jsonb_build_object('company_id', e)), format('select erp.ffe_transfer(%L::jsonb)', jsonb_build_object('company_id', e)), format('select erp.hotel_ric_case(%L)', public.e('H'))] loop assert public.falla(q, 'No permission'), q; end loop;
  assert erp.hotel_ric_state(public.e('H')) is null;
  assert public.falla('insert into erp.ric_allocations (company_id, year, profit, amount, limit_amount, deadline) values (gen_random_uuid(), 2026, 1, 1, 1, now())', 'permission denied') and public.falla('select erp.ric_figures(null, 1)', 'permission denied') and public.falla('select erp.ric_distribution_of(null)', 'permission denied');
end $$;
reset role;
do $$ begin
  assert not exists (select 1 from pg_proc p where p.pronamespace = 'erp'::regnamespace and (p.proname like 'ric\_%' or p.proname like '%ffe\_%' or p.proname like '%ric\_investment' or p.proname like 'hotel\_ric%') and has_function_privilege('anon', p.oid, 'execute')), 'anon no ejecuta nada';
  assert not exists (select 1 from pg_proc p where p.pronamespace = 'erp'::regnamespace and (p.proname like 'ric\_%' or p.proname like '%ffe\_%' or p.proname like '%ric\_investment' or p.proname like 'hotel\_ric%') and coalesce(array_to_string(p.proconfig, ','), '') not like '%search_path%'), 'search_path fijo en todas';
end $$;

-- ---------- 10. Borrar las empresas ----------
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
do $$ declare c uuid; n int; begin
  foreach c in array array[public.e('E'), public.e('H')] loop
    loop n := erp.delete_company_step(c, 5000); exit when n = 0; end loop;
    assert not exists (select 1 from erp.companies where id = c), 'la empresa con RIC se borra';
  end loop;
end $$;
\echo 'FASE 129: OK'
