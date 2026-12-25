-- =====================================================================
-- PRUEBAS FASE 120 · Presupuesto general por motores (migración 0136 · v0.97.0 · ADR 0108)
-- ---------------------------------------------------------------------
-- Diseño v0.97.0 (22-12-2026, §5). Con los cinco casos de negocio y la fábrica de salsas:
--   1. la carga: cada caso trae su presupuesto de 2027 al terminar el año, y no crea asientos;
--   2. enero de 2027, exacto, en las cinco empresas (§3.1);
--   3. el año, la tesorería mes a mes y quién necesita financiación;
--   4. el balance previsto de cada mes cuadra, y su resultado es el del presupuesto;
--   5. los motores leen los datos reales (igualas, contratos, habitaciones);
--   6. si falta dinero, sale como necesidad de financiación, no como caja negativa;
--   7. la fábrica da las mismas cifras que en la v0.85.0;
--   8. errores; 9. las hipótesis de partida; 10. RLS; 11. las funciones puras.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'super@test.local'),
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
-- El presupuesto guardado de una empresa
create or replace function public.pres(k text) returns jsonb language sql stable as $$
  select erp.budget_model_get(c.v) from public.ctx c where c.k = $1;
$$;
grant execute on function public.pres(text) to authenticated;
-- Una línea del presupuesto en un mes (1 a 12) o en el año (0)
create or replace function public.linea(r jsonb, p_concept text, p_label text, m int) returns numeric language sql immutable as $$
  select coalesce(sum(case when m = 0 then (x->>'total')::numeric else (x->'months'->>(m - 1))::numeric end), 0)
  from jsonb_array_elements(r->'rows') x where x->>'concept' = p_concept and (p_label is null or x->>'label' = p_label);
$$;
grant execute on function public.linea(jsonb, text, text, int) to authenticated;
-- La huella del diario y de los libros: si cambia un asiento, cambia
create or replace function public.huella() returns text language sql stable security definer as $$
  select md5(coalesce((select string_agg(j::text, '|' order by j.id) from erp.journal_entries j), '') || coalesce((select string_agg(l::text, '|' order by l.id) from erp.journal_lines l), ''));
$$;
grant execute on function public.huella() to authenticated;
-- La huella de la caja prevista de la fábrica
create or replace function public.huella_caja(e uuid) returns text language sql stable security definer as $$
  select md5(string_agg(concat_ws('/', accrual_month, concept, account, amount, cash_date, kind, party), '|' order by accrual_month, concept, account, amount, cash_date, kind, party))
  from erp.budget_cash_lines where company_id = e;
$$;
grant execute on function public.huella_caja(uuid) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 1. La carga ----------
insert into public.ctx select k, (erp.create_case_company(k, 'full')->>'company_id')::uuid
from unnest(array['tajinaste_rojo', 'malpais_cosmetica', 'cardon_azul', 'mareta_alta', 'jable_oscuro', 'salsas_laurisilva']) k;
do $$ begin
  assert not exists (select 1 from erp.budget_models), 'el presupuesto no nace con el caso a medias: espera al cierre del año';
end $$;
select format('select erp.case_continue(%L, 3)', c.v) from public.ctx c, generate_series(1, 5) where c.k <> 'salsas_laurisilva' order by c.k \gexec
do $$ declare h text; n int; r jsonb; m record; begin
  assert (select string_agg(c.k || ' ' || b.year || ' ' || b.engine, ', ' order by c.k) from erp.budget_models b join public.ctx c on c.v = b.company_id)
    = 'cardon_azul 2027 hotel, jable_oscuro 2027 construction, malpais_cosmetica 2027 online, mareta_alta 2027 services, tajinaste_rojo 2027 retail', 'un presupuesto de 2027 por empresa, con su motor';
  -- calcular y guardar no toca la contabilidad
  h := public.huella();
  for m in select * from erp.budget_models loop
    select count(*) into n from erp.budget_model_lines where model_id = m.id;
    r := erp.budget_build(m.id);
    assert (r->>'lines')::int = n and (r->>'cash_lines')::int > 0, 'recalcular da las mismas líneas: ' || m.engine;
    perform erp.save_budget_model(jsonb_build_object('company_id', m.company_id, 'year', m.year, 'engine', m.engine, 'assumptions', m.assumptions));
  end loop;
  assert (select count(*) from erp.budget_models) = 5, 'guardar otra vez el mismo año no lo duplica';
  assert public.huella() = h, 'el presupuesto no crea ni cambia asientos';
  assert not exists (select 1 from erp.journal_entries j join public.ctx c on c.v = j.company_id where c.k <> 'salsas_laurisilva' and extract(year from j.posting_date) = 2027 and j.entry_type = 'normal'), 'nada contabilizado en 2027';
end $$;

-- ---------- 2. Enero de 2027, exacto (§3.1) ----------
do $$ declare r jsonb; m jsonb; k jsonb; begin
  r := public.pres('tajinaste_rojo'); m := r#>'{months,0}';
  assert (m->>'income')::numeric = 309000 and public.linea(r, 'cost_of_sales', null, 1) = 225909.90 and public.linea(r, 'shrinkage', null, 1) = 4532 and public.linea(r, 'card_fee', null, 1) = 825.73,
    'comercio: ventas 309.000, coste 225.909,90, mermas 4.532 y tarjeta 825,73';
  assert (m->>'fixed')::numeric = 69300 and (m->>'result')::numeric = 8432.37, 'comercio: fijos 69.300 y resultado 8.432,37';

  r := public.pres('malpais_cosmetica'); m := r#>'{months,0}';
  assert (m->>'income')::numeric = 123060 and public.linea(r, 'returns', null, 1) = -11760, 'online: ingreso neto 123.060, con lo que se espera que vuelva ya restado';
  assert public.linea(r, 'cost_of_sales', null, 1) = 46872 and public.linea(r, 'gateway_fee', null, 1) = 1849.18 and public.linea(r, 'marketplace_fee', null, 1) = 6300 and public.linea(r, 'shipping_cost', null, 1) = 29988,
    'online: coste 46.872, pasarela 1.849,18, marketplace 6.300 y envíos 29.988';
  assert (m->>'fixed')::numeric - public.linea(r, 'cost', 'Publicidad de la web', 1) = 15606 and public.linea(r, 'cost', 'Publicidad de la web', 1) = 9000 and (m->>'result')::numeric = 13444.82,
    'online: comunes 15.606, publicidad 9.000 y resultado 13.444,82';

  r := public.pres('cardon_azul'); m := r#>'{months,0}'; k := r#>'{kpis,0}';
  assert (k->>'nights')::numeric = 2666 and public.linea(r, 'rooms', null, 1) = 306590 and public.linea(r, 'food_beverage', null, 1) = 146630, 'hotel: 2.666 noches, alojamiento 306.590 y comidas y bebidas 146.630';
  assert (k->>'gop')::numeric = 179599.85 and (k->>'gop_pct')::numeric = 39.63 and (k->>'revpar')::numeric = 98.90 and (m->>'result')::numeric = 128599.85, 'hotel: GOP 179.599,85 (39,63 %), RevPAR 98,90 y resultado 128.599,85';

  r := public.pres('mareta_alta'); m := r#>'{months,0}';
  assert (m->>'income')::numeric = 30790 and (m->>'tax_charged')::numeric = 2155.30 and (m->>'variable')::numeric + (m->>'fixed')::numeric = 26744 and (m->>'result')::numeric = 4046,
    'servicios: ingresos 30.790, IGIC 2.155,30, costes 26.744 y resultado 4.046';

  r := public.pres('jable_oscuro'); m := r#>'{months,0}';
  assert public.linea(r, 'work', null, 1) = 98750 and public.linea(r, 'contract_cost', null, 1) = 86666.67 and public.linea(r, 'provision_reversal', null, 1) = 1250, 'obra: ingresos 98.750, costes 86.666,67 y reversión 1.250';
  assert (m->>'fixed')::numeric = 8041.67 and (m->>'result')::numeric = 5291.66, 'obra: estructura 8.041,67 y resultado 5.291,66';
end $$;

-- ---------- 3. El año y la tesorería ----------
do $$ declare x record; r jsonb; begin
  -- v1.8.0: el hotel empieza 2027 con 2.234,23 más en el banco. Es el IGIC de las comisiones del 4T: ya no se paga a la agencia, sino a Hacienda en enero.
  -- Al final de 2027 el dinero es el mismo
  for x in select * from (values
    ('tajinaste_rojo',    147827.82,   36956.96,  110870.86,  241098.02,  1, 224001.71,  435735.27),
    ('malpais_cosmetica', 204764.67,   51191.17,  153573.50,  202758.76,  1, 223088.82,  396561.49),
    ('cardon_azul',       1455648.57,  363912.14, 1091736.43, 1636998.90, 2, 1696168.90, 3562098.71),
    ('mareta_alta',       48552,       12138,     36414,      87568.82,   1, 79787.52,   138636.10),
    ('jable_oscuro',      73500,       18375,     55125,      119085.18,  3, 31287.43,   214102.33)) v(k, antes, impuesto, despues, inicio, mes, minimo, final) loop
    r := public.pres(x.k);
    assert (r#>>'{result,before_tax}')::numeric = x.antes and (r#>>'{result,tax}')::numeric = x.impuesto and (r#>>'{result,after_tax}')::numeric = x.despues, 'el resultado del año: ' || x.k;
    assert (select sum((m->>'result')::numeric) from jsonb_array_elements(r->'months') m) = x.antes, 'los doce meses suman el año: ' || x.k;
    assert (r#>>'{cash,opening}')::numeric = x.inicio and (r#>>'{cash,final}')::numeric = x.final, 'la tesorería parte del saldo real y llega a fin de año: ' || x.k;
    assert (r#>>'{cash,lowest,month}')::int = x.mes and (r#>>'{cash,lowest,amount}')::numeric = x.minimo, 'el mes más bajo: ' || x.k;
    -- NINGUNA de las cinco necesita financiación. La más justa, la constructora: 31.287,43 en marzo
    assert r#>>'{cash,first_need}' is null and (r#>>'{cash,max_need}')::numeric = 0 and not exists (select 1 from jsonb_array_elements(r#>'{cash,months}') m where (m->>'final')::numeric < 0 or (m->>'financing_need')::numeric <> 0),
      'ningún mes con la tesorería negativa: ' || x.k;
    assert (select count(*) from jsonb_array_elements(r#>'{cash,months}') m where (m->>'lowest')::boolean) = 1, 'un solo mes marcado como el más bajo: ' || x.k;
    assert not exists (select 1 from jsonb_array_elements(r#>'{cash,months}') m where (m->>'opening')::numeric + (m->>'collections')::numeric - (m->>'payments')::numeric <> (m->>'final')::numeric
      or (select coalesce(sum(value::numeric), 0) from jsonb_each_text(m->'in')) <> (m->>'collections')::numeric or (select coalesce(sum(value::numeric), 0) from jsonb_each_text(m->'out')) <> (m->>'payments')::numeric), 'cada mes cuadra con sus filas: ' || x.k;
    assert r->'not_included' ? 'corporate_tax_installments', 'avisa de que no lleva los pagos fraccionados: ' || x.k;
  end loop;
end $$;

-- ---------- 4. El balance previsto ----------
do $$ declare b record; m int; r jsonb; v_pl numeric; begin
  for b in select bm.*, c.k from erp.budget_models bm join public.ctx c on c.v = bm.company_id loop
    -- el punto de partida es el saldo real de las cuentas al cierre de 2026
    assert (erp.budget_model_get(b.company_id)#>>'{cash,opening}')::numeric = (select sum(l.debit - l.credit) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
      where j.company_id = b.company_id and j.status = 'posted' and extract(year from j.posting_date) = 2026 and g.account_no like '57%'), 'la caja de partida es la del diario: ' || b.k;
    for m in 1..12 loop
      r := erp.budget_balance(b.id, make_date(2027, m, 1));
      assert (r->>'total_assets')::numeric = (r->>'total_liabilities')::numeric + (r#>>'{equity,total}')::numeric, format('activo = pasivo + patrimonio neto: %s, mes %s', b.k, m);
      assert (r#>>'{checks,opening}')::numeric = 0 and (r#>>'{checks,balance}')::numeric = 0 and (r#>>'{checks,result}')::numeric = 0, format('las tres comprobaciones a cero: %s, mes %s', b.k, m);
      select sum(case when section = 'income' then amount else -amount end) into v_pl from erp.budget_model_lines where model_id = b.id and section <> 'balance' and month <= m;
      assert (r#>>'{equity,result}')::numeric = v_pl, format('el resultado del balance es el del presupuesto: %s, mes %s', b.k, m);
      assert (r->>'cash')::numeric = (erp.budget_model_get(b.company_id)#>>array['cash', 'months', (m - 1)::text, 'final'])::numeric, format('la caja del balance es la de la tesorería: %s, mes %s', b.k, m);
    end loop;
  end loop;
  -- la columna de partida también cuadra: activo de 2026 = pasivo de 2026 + patrimonio neto de 2026
  for b in select c.k from public.ctx c where c.k not in ('salsas_laurisilva') loop
    r := public.pres(b.k)->'balance';
    assert (select sum((i->>'opening')::numeric) from jsonb_array_elements(r->'assets') i) = (select coalesce(sum((i->>'opening')::numeric), 0) from jsonb_array_elements(r->'liabilities') i) + (r#>>'{equity,opening}')::numeric, 'el balance de partida cuadra por partidas: ' || b.k;
  end loop;
  r := public.pres('tajinaste_rojo')->'balance';
  assert (r->>'total_assets')::numeric = 775235.27 and (r#>>'{equity,total}')::numeric = 410508.21, 'comercio: activo 775.235,27 y patrimonio neto 410.508,21';
  r := public.pres('malpais_cosmetica')->'balance';
  assert (r->>'total_assets')::numeric = 501872.73 and (r#>>'{equity,total}')::numeric = 385284.14, 'online: activo 501.872,73 y patrimonio neto 385.284,14';
  r := public.pres('cardon_azul')->'balance';
  assert (r->>'total_assets')::numeric = 7582776.64 and (r#>>'{equity,total}')::numeric = 5358789.30, 'hotel: activo 7.582.776,64 y patrimonio neto 5.358.789,30';
  r := public.pres('mareta_alta')->'balance';
  assert (r->>'total_assets')::numeric = 159321.60 and (r#>>'{equity,total}')::numeric = 125751, 'servicios: activo 159.321,60 y patrimonio neto 125.751';
  r := public.pres('jable_oscuro')->'balance';
  assert (r->>'total_assets')::numeric = 613359.01 and (r#>>'{equity,total}')::numeric = 510625, 'obra: activo 613.359,01 y patrimonio neto 510.625';
end $$;

-- ---------- 5. Los motores leen los datos reales ----------
do $$ declare e uuid; b erp.budget_models; r jsonb; v_sum numeric; begin
  -- igualas: se quita la subida y salen las facturas periódicas tal cual
  e := (select v from public.ctx where k = 'mareta_alta'); select * into b from erp.budget_models where company_id = e;
  select sum(amount) into v_sum from erp.recurring_invoices where company_id = e and (end_date is null or end_date >= '2027-01-01');
  perform erp.save_budget_model(jsonb_build_object('company_id', e, 'year', 2027, 'engine', 'services', 'assumptions', b.assumptions - 'fees'));
  assert public.linea(erp.budget_model_get(e), 'fees', null, 1) = v_sum, 'servicios: sin hipótesis de igualas, las de las facturas periódicas';
  perform erp.save_budget_model(jsonb_build_object('company_id', e, 'year', 2027, 'engine', 'services', 'assumptions', b.assumptions));
  -- suplidos: entran y salen, sin tocar el resultado
  perform erp.save_budget_model(jsonb_build_object('company_id', e, 'year', 2027, 'engine', 'services', 'assumptions', b.assumptions || '{"outlays": 500}'));
  r := erp.budget_model_get(e);
  assert (r#>>'{result,before_tax}')::numeric = 48552 and (r#>>'{balance,checks,balance}')::numeric = 0 and (r#>>'{cash,months,0,out,outlays}')::numeric = 500, 'servicios: los suplidos pasan por la caja, no por el resultado';
  perform erp.save_budget_model(jsonb_build_object('company_id', e, 'year', 2027, 'engine', 'services', 'assumptions', b.assumptions));
  -- contratos: lo que les falta por ingresar, entero, dentro del plazo
  r := public.pres('jable_oscuro');
  assert public.linea(r, 'work', 'Nave industrial', 0) + public.linea(r, 'work', 'Vivienda unifamiliar', 0) = (select sum(c.price - coalesce((select y.income from erp.contract_months y where y.contract_id = c.id order by y.year desc, y.month desc limit 1), 0))
    from erp.contracts c join public.ctx x on x.v = c.company_id where x.k = 'jable_oscuro' and c.status = 'open'), 'obra: los contratos abiertos ingresan lo que les falta';
  assert (select count(*) from jsonb_array_elements(r#>'{balance,assets}') i where i->>'item' = 'contracts' and (i->>'amount')::numeric <> 0) = 0 and not exists (select 1 from jsonb_array_elements(r#>'{balance,liabilities}') i where i->>'item' in ('contracts', 'provision') and (i->>'amount')::numeric <> 0),
    'obra: terminadas las obras, ni producción sin certificar ni provisión';
  -- hotel: noches disponibles = habitaciones de la ficha × días
  r := public.pres('cardon_azul');
  assert (select sum((k->>'available')::numeric) from jsonb_array_elements(r->'kpis') k) = 36500, 'hotel: 100 habitaciones × 365 días';
  -- una hipótesis puede ir mes a mes
  e := (select v from public.ctx where k = 'cardon_azul'); select * into b from erp.budget_models where company_id = e;
  perform erp.save_budget_model(jsonb_build_object('company_id', e, 'year', 2027, 'engine', 'hotel', 'assumptions', b.assumptions || '{"occupancy": [86, 50, 86, 86, 86, 86, 86, 86, 86, 86, 86, 86]}'));
  r := erp.budget_model_get(e);
  assert (r#>>'{kpis,0,nights}')::numeric = 2666 and (r#>>'{kpis,1,nights}')::numeric = 1400 and (r#>>'{balance,checks,balance}')::numeric = 0, 'hotel: febrero al 50 % son 1.400 noches';
  perform erp.save_budget_model(jsonb_build_object('company_id', e, 'year', 2027, 'engine', 'hotel', 'assumptions', b.assumptions));
end $$;

-- ---------- 6. Si falta dinero, es una necesidad de financiación ----------
do $$ declare e uuid := (select v from public.ctx where k = 'jable_oscuro'); b erp.budget_models; r jsonb; begin
  select * into b from erp.budget_models where company_id = e;
  perform erp.save_budget_model(jsonb_build_object('company_id', e, 'year', 2027, 'engine', 'construction', 'assumptions', b.assumptions || '{"collect_days": 150}'));
  r := erp.budget_model_get(e);
  assert (r#>>'{cash,first_need}')::int between 2 and 6 and (r#>>'{cash,max_need}')::numeric > 0, 'cobrando a 150 días, a la constructora le falta dinero';
  r := erp.budget_balance(b.id, make_date(2027, (r#>>'{cash,lowest,month}')::int, 1));
  assert (r->>'financing_need')::numeric = (erp.budget_model_get(e)#>>'{cash,max_need}')::numeric and (r->>'cash')::numeric = 0
     and exists (select 1 from jsonb_array_elements(r->'liabilities') i where i->>'item' = 'financing_need') and not exists (select 1 from jsonb_array_elements(r->'assets') i where i->>'item' = 'cash' and (i->>'amount')::numeric <> 0), 'va al pasivo, no a una caja negativa';
  assert (r#>>'{checks,balance}')::numeric = 0, 'y el balance sigue cuadrando';
  perform erp.save_budget_model(jsonb_build_object('company_id', e, 'year', 2027, 'engine', 'construction', 'assumptions', b.assumptions));
  assert (erp.budget_model_get(e)#>>'{cash,lowest,amount}')::numeric = 31287.43, 'con sus plazos, vuelve a los 31.287,43 de marzo';
end $$;

-- ---------- 7. La fábrica, igual que en la v0.85.0 ----------
do $$ declare e uuid := (select v from public.ctx where k = 'salsas_laurisilva'); y int; h text; w jsonb; c jsonb; id_b uuid; r jsonb; begin
  select id, year into id_b, y from erp.budgets where company_id = e order by year limit 1;
  h := public.huella_caja(e); w := erp.budget_working_capital(id_b, null); c := erp.budget_cash(id_b);
  r := erp.save_budget_model(jsonb_build_object('company_id', e, 'year', y, 'engine', 'factory'));
  assert public.huella_caja(e) = h and erp.budget_working_capital(id_b, null) = w and erp.budget_cash(id_b) = c, 'la caja y el circulante de la fábrica no cambian ni un céntimo';
  assert erp.budget_balance((r->>'model_id')::uuid) - 'engine' = w, 'el balance del motor de fábrica es el circulante previsto de siempre';
  assert erp.budget_model_get(e)->>'engine' = 'factory' and (erp.budget_model_get(e)->>'has_boxes')::boolean, 'la pantalla sabe que es el presupuesto por cajas';
end $$;

-- ---------- 8. Errores ----------
do $$ declare s uuid := (select v from public.ctx where k = 'tajinaste_rojo'); z uuid; f uuid := (select v from public.ctx where k = 'salsas_laurisilva'); x record; h text; begin
  h := (select string_agg(md5(b::text), '|' order by id) from erp.budget_models b);
  for x in select c.v as e, q.* from (values
    ('cardon_azul',       'hotel',        '{"occupancy": 101, "adr": 100}',            'occupancy: it goes from 0 to 100 (not 101)', 'ocupación de más del 100 %'),
    ('cardon_azul',       'hotel',        '{"occupancy": [86, 101], "adr": 100}',      'write one value or twelve', 'dos meses no son doce'),
    ('mareta_alta',       'services',     '{"hours": 100, "rate": 50, "realization": -5}', 'realization: it goes from 0 to 200 (not -5)', 'realización negativa'),
    ('tajinaste_rojo',    'hotel',        '{"occupancy": 80, "adr": 100, "rooms": 10}', 'The hotel engine does not match this company: its sector is retail', 'motor que no corresponde'),
    ('mareta_alta',       'construction', '{}',                                        'its sector is services', 'motor que no corresponde (asesoría)'),
    ('tajinaste_rojo',    'factory',      '{}',                                        'The factory engine needs the 2027 budget by boxes', 'fábrica sin presupuesto por cajas'),
    ('tajinaste_rojo',    'retail',       '{"occupancy": 80}',                         'The assumption occupancy does not belong to the retail engine', 'hipótesis de otro motor'),
    ('tajinaste_rojo',    'retail',       '{}',                                        'needs at least one family', 'comercio sin familias'),
    ('tajinaste_rojo',    'retail',       '{"families": [{"code": "NOPE"}]}',          'Family NOPE does not exist', 'familia que no existe'),
    ('tajinaste_rojo',    'retail',       '{"families": [{"code": "FRE"}], "growth": "mucho"}', 'growth: it must be a number', 'un texto no es un número'),
    ('malpais_cosmetica', 'online',       '{"price": 40}',                             'needs at least one channel', 'online sin canales'),
    ('cardon_azul',       'hotel',        '{"occupancy": 0, "adr": 100}',              'The budget has no income', 'sin ingresos'),
    ('jable_oscuro',      'construction', '{"new_contracts": [{"code": "D", "price": 100, "cost": 120, "from": 1, "to": 3}]}', 'costs more than its price', 'obra nueva con pérdidas'),
    ('jable_oscuro',      'construction', '{"new_contracts": [{"code": "D", "price": 100, "cost": 80, "from": 5, "to": 3}]}',  'last month is before the first', 'obra que acaba antes de empezar'),
    ('tajinaste_rojo',    'magia',        '{}',                                        'Unknown budget engine', 'motor desconocido')) q(k, m, a, t, d) join public.ctx c on c.k = q.k loop
    assert public.falla(format('select erp.save_budget_model(%L)', jsonb_build_object('company_id', x.e, 'year', 2027, 'engine', x.m, 'assumptions', x.a::jsonb)), x.t), 'error: ' || x.d;
  end loop;
  assert public.falla(format('select erp.save_budget_model(%L)', jsonb_build_object('company_id', s, 'engine', 'retail')), 'Choose the year'), 'error: sin año';
  assert public.falla(format('select erp.budget_balance(%L, %L)', (select id from erp.budget_models where company_id = s), '2028-01-31'), 'Choose a month of 2027'), 'error: balance de otro año';
  assert (select string_agg(md5(b::text), '|' order by id) from erp.budget_models b) = h, 'un error no deja nada a medias';
end $$;

-- ---------- 9. Las hipótesis de partida ----------
do $$ declare e uuid; d jsonb; begin
  e := (select v from public.ctx where k = 'tajinaste_rojo');
  d := erp.budget_model_defaults(e, 2027, 'retail');
  assert jsonb_array_length(d->'families') = 5 and jsonb_array_length(d->'fixed') > 3 and (d->>'growth')::numeric = 0, 'comercio: sus familias y sus gastos fijos del año anterior';
  perform erp.save_budget_model(jsonb_build_object('company_id', e, 'year', 2028, 'engine', 'retail', 'assumptions', erp.budget_model_defaults(e, 2028, 'retail') || '{"families": [{"code": "FRE", "sales": 1000, "margin": 20}]}'));
  assert (erp.budget_model_get(e, 2028)#>>'{months,0,income}')::numeric = 1000 and jsonb_array_length(erp.budget_model_get(e)->'years') = 2, 'otro año, con ventas escritas a mano';
  d := erp.budget_model_defaults((select v from public.ctx where k = 'jable_oscuro'), 2027, 'construction');
  assert (select sum((f->>'amount')::numeric) from jsonb_array_elements(d->'fixed') f) = 96500, 'obra: la estructura del año, 96.500, sin el coste de las obras';
  assert jsonb_array_length(erp.budget_model_defaults((select v from public.ctx where k = 'mareta_alta'), 2027, 'services')->'fees') = 2, 'servicios: los dos trabajos con igualas';
end $$;

-- ---------- 10. RLS: otra persona no ve nada ----------
insert into public.ctx select 'M', id from erp.budget_models where company_id = (select v from public.ctx where k = 'tajinaste_rojo') and year = 2027;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'tajinaste_rojo'); m uuid := (select v from public.ctx where k = 'M'); t text; n int; f text; begin
  foreach t in array array['budget_models', 'budget_model_lines', 'budget_cash_lines'] loop
    execute format('select count(*) from erp.%I', t) into n;
    assert n = 0, 'RLS: no ve ' || t;
    assert not has_table_privilege('authenticated', 'erp.' || t, 'insert') and not has_table_privilege('authenticated', 'erp.' || t, 'update') and not has_table_privilege('authenticated', 'erp.' || t, 'delete'), 'solo se escribe con funciones: ' || t;
    assert not has_table_privilege('anon', 'erp.' || t, 'select'), 'anon no lee ' || t;
  end loop;
  assert public.falla(format('select erp.save_budget_model(%L)', jsonb_build_object('company_id', e, 'year', 2027, 'engine', 'retail')), 'No permission') and public.falla(format('select erp.budget_build(%L)', m), 'No permission'), 'RLS: ni guarda ni calcula';
  assert public.falla(format('select erp.budget_model_get(%L)', e), 'no permission') and public.falla(format('select erp.budget_balance(%L)', m), 'no permission') and public.falla(format('select erp.budget_model_defaults(%L, 2027, %L)', e, 'retail'), 'no permission'), 'RLS: ni lee';
end $$;
reset role;
do $$ declare f text; begin
  foreach f in array array['budget_model_fill(uuid)', 'budget_opening(uuid, int)', 'budget_items_at(uuid, date)', 'budget_model_cash(uuid)', 'budget_model_kpis(uuid)', 'budget_case_model(uuid)', 'budget_engine_retail(uuid)'] loop
    assert not has_function_privilege('authenticated', 'erp.' || f, 'execute') and not has_function_privilege('anon', 'erp.' || f, 'execute'), 'interna: ' || f;
  end loop;
end $$;

-- ---------- 11. Las funciones puras ----------
do $$ begin
  assert erp.budget_at('5', 3) = 5 and erp.budget_at('[1,2,3,4,5,6,7,8,9,10,11,12]', 3) = 3 and erp.budget_at(null, 3, 7) = 7 and erp.budget_at('"5.5"', 1) = 5.5, 'una hipótesis: un valor o doce';
  assert (select array_agg(erp.budget_part(100, k, 3) order by k) from generate_series(1, 3) k) = array[33.33, 33.34, 33.33] and (select sum(erp.budget_part(96500, k, 12)) from generate_series(1, 12) k) = 96500, 'repartir sin perder céntimos';
  assert erp.budget_due(2027, 1, 31, 60) = '2027-04-01' and erp.budget_due(2027, 2, 31, 0) = '2027-02-28' and erp.budget_due(2027, 1, 15, 30) = '2027-02-14', 'vencimientos';
end $$;

\echo 'OK fase 120 · presupuesto general: comercio, tienda online, hotel, servicios, obra y fábrica; tesorería y balance previsto que cuadran'
