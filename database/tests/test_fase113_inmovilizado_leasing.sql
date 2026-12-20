-- =====================================================================
-- PRUEBAS FASE 113 · Financiera II: inmovilizado completo y leasing (plan PYMES)
-- (migración 0129 · v0.90.0 · ADR 0101)
-- ---------------------------------------------------------------------
-- Diseño v0.90.0 (20-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» en modo «completo»:
--   1. leasing (al tipo del contrato, el de Financiación ampliado): cuota 672,02; cuotas 1 y 2 exactas; de julio a
--      diciembre intereses 715,62 y deuda devuelta 3.316,50; a 31-12 524 = 6.886,46 y 174 = 19.797,04 (reclasificación
--      3.486,18); amortización 1.875,00; la cuota 48 deja la deuda en la opción (1.000,00) y ajusta 0,20; las 3
--      preguntas (un caso financiero y otro operativo); el tipo implícito daría 125,01;
--   2. permuta comercial: los asientos del §3.2 al céntimo (con las dos facturas de IGIC); amortización de la nueva
--      216,67; variante no comercial (prueba, se deshace): 14.250 y sin 671 ni 771;
--   3. compra del negocio: fondo de comercio 4.000; amortizaciones 550,00 y 100,00; la reversión del deterioro del fondo
--      de comercio da error; un precio menor que los activos da error;
--   4. efecto en 2026: gastos nuevos 5.457,29; banco −4.314,36;
--   5. RLS: otra empresa no ve los contratos ni las operaciones; el borrado completo deja 0 filas.
-- La tabla del leasing y la clasificación como funciones puras las comprueba Vitest (tests/leasing.test.js).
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
-- Saldo de las subcuentas que empiezan por un prefijo (Debe − Haber), en una empresa, hasta una fecha
create or replace function public.saldo(e uuid, pref text, hasta date default '2026-12-31') returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id where j.company_id = e and j.status = 'posted' and g.account_no like pref || '%'
    and j.posting_date <= hasta;
$$;
-- Las líneas de los asientos de un día cuya descripción encaja: «cuenta D importe · cuenta H importe» (cuenta a 3 o 4 cifras)
create or replace function public.lineas(e uuid, fecha date, descr text, cifras int default 3) returns text language sql as $$
  select string_agg(left(g.account_no, cifras) || case when l.debit > 0 then ' D ' || l.debit else ' H ' || l.credit end, ' · ' order by j.entry_no, l.line_no)
  from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.posting_date = fecha and j.description ilike descr;
$$;
grant execute on function public.saldo(uuid, text, date), public.lineas(uuid, date, text, int) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- El caso, completo ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e),
    ('L', (select id from erp.loans where company_id = e and kind = 'leasing')),
    ('VAN', (select id from erp.fixed_assets where company_id = e and name like 'Furgoneta%')),
    ('GAS', (select id from erp.fixed_assets where company_id = e and name like 'Carretilla elevadora de gasoil%')),
    ('ELE', (select id from erp.fixed_assets where company_id = e and name like 'Carretilla elevadora eléctrica%')),
    ('MAQ', (select id from erp.fixed_assets where company_id = e and name = 'Maquinaria de Salsas del Barranco')),
    ('FC', (select id from erp.fixed_assets where company_id = e and name like 'Fondo de comercio%')),
    ('DC', (select id from erp.business_partners where company_id = e and name = 'Carretillas Ficticias del Sur SL' and partner_type = 'creditor')),
    ('DD', (select id from erp.business_partners where company_id = e and name = 'Carretillas Ficticias del Sur SL' and partner_type = 'debtor'));
  assert (select count(*) from erp.loans where company_id = e and kind = 'leasing') = 1, 'un leasing';
  assert (select count(*) from erp.asset_operations where company_id = e) = 2, 'dos operaciones: la compra del negocio y la permuta';
  assert (select count(distinct n) from erp.case_entries where company_id = e and n between 43 and 47) = 5, 'pasos 43 a 47 del caso';
  assert (select string_agg(n || ':' || checklist_code, ' ' order by n) from erp.case_steps where case_key = 'salsas_laurisilva' and n in (48, 49))
         = '48:financing 49:depreciation', 'los pasos 48 y 49 (cierre) van con el asistente';
  assert not exists (select 1 from erp.loan_events where company_id = e and kind = 'reclassification'), 'la reclasificación la hace quien estudia';
  assert not exists (select 1 from erp.asset_depreciations where company_id = e and period_end = '2026-12-31'), 'la amortización del 31-12 también';
  insert into public.num values ('entries', (select count(*) from erp.journal_entries where company_id = e));
  perform erp.af2_case_salsas(e);
  assert (select count(*) from erp.journal_entries where company_id = e) = (select v from public.num where k = 'entries'), 'se puede cargar dos veces';
end $$;

-- ---------- 1. Leasing (§3.1) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); l uuid := (select v from public.ctx where k = 'L'); t text; c jsonb; begin
  assert (select instalment || '/' || periods || '/' || purchase_option || '/' || rate_basis from erp.loans where id = l) = '672.02/48/1000.00/contract',
    'cuota 672,02, 48 cuotas, opción 1.000, al tipo del contrato';
  assert (select net_amount from erp.loans where id = l) = 30000.00, 'activo y deuda: 30.000 (el menor del valor razonable y el valor actual)';
  assert round((select effective_rate from erp.loans where id = l), 8) = round(0.05 / 12, 8), 'tipo del contrato: 0,41667 % al mes';
  assert (select classification->>'kind' from erp.loans where id = l) = 'finance', 'la clasificación guardada: financiero';
  assert public.lineas(e, '2026-07-01', 'Arrendamiento financiero%') = '218 D 30000.00 · 524 H 6716.78 · 174 H 23283.22', 'alta: 218 / 524 + 174';
  select string_agg(n || ':' || interest || '/' || reduction, ' ' order by n) into t from erp.loan_schedule where loan_id = l and n <= 2;
  assert t = '1:125.00/547.02 2:122.72/549.30', 'cuotas 1 y 2: ' || t;
  assert public.lineas(e, '2026-07-31', 'Cuota 1/48%') = '524 D 547.02 · 662 D 125.00 · 472 D 47.04 · 410 H 719.06', 'cuota 1: factura de la entidad con su IGIC';
  assert public.lineas(e, '2026-07-31', 'Pago factura AFF-2026-01%') = '410 D 719.06 · 572 H 719.06', 'y su pago';
  assert (select sum(interest) from erp.loan_schedule where loan_id = l and n <= 6) = 715.62, 'intereses de julio a diciembre: 715,62';
  assert (select sum(reduction) from erp.loan_schedule where loan_id = l and n <= 6) = 3316.50, 'deuda devuelta: 3.316,50';
  assert public.saldo(e, '6623') = 715.62, 'la 662 del año: 715,62';
  assert (select count(*) from erp.loan_events where loan_id = l and kind = 'payment') = 6, 'seis cuotas';
  -- la cuota 48: la deuda pendiente queda en la opción de compra (1.000) y la cuota ajusta 0,20 de redondeo
  assert (select payment || '/' || interest || '/' || reduction from erp.loan_schedule where loan_id = l and n = 48) = '1672.02/7.14/1664.88',
    'cuota 48: 672,02 + opción 1.000';
  assert (select s47.balance - (s48.payment - 1000 - s48.interest) from erp.loan_schedule s47, erp.loan_schedule s48
          where s47.loan_id = l and s47.n = 47 and s48.loan_id = l and s48.n = 48) = 1000.00, 'tras la cuota 48 se deben 1.000,00: la opción';
  assert (select s48.interest - round(s47.balance * 0.05 / 12, 2) from erp.loan_schedule s47, erp.loan_schedule s48
          where s47.loan_id = l and s47.n = 47 and s48.loan_id = l and s48.n = 48) = 0.20, 'la cuota 48 ajusta los 0,20';
  assert (select balance from erp.loan_schedule where loan_id = l and n = 48) = 0, 'el cuadro cierra en 0';
  -- el tipo implícito (el de siempre) daría 125,01: por eso el caso usa el del contrato
  c := erp.loan_calc('{"kind":"leasing","fair_value":30000,"instalment":672.02,"periods":48,"frequency":12,"purchase_option":1000,"rate":5,"start_date":"2026-07-01"}');
  assert (c->>'present_value')::numeric = 30000.17 and (c#>>'{schedule,0,interest}')::numeric = 125.01, 'implícito: VA 30.000,17 y 125,01';
  assert public.falla($q$select erp.loan_calc('{"kind":"leasing","fair_value":29000,"instalment":672.02,"periods":48,"frequency":12,"purchase_option":1000,"rate":5,"rate_basis":"contract","start_date":"2026-07-01"}')$q$,
    'only fits'), 'el tipo del contrato no vale si el valor actual y el valor razonable no coinciden';
end $$;

-- Las 3 preguntas
do $$ declare e uuid := (select v from public.ctx where k = 'E'); c jsonb; begin
  c := erp.lease_classify('{"transfers_ownership": false, "option_certain": true, "major_part": false, "term_months": 48, "life_months": 96}');
  assert c->>'kind' = 'finance' and (c->>'depreciation_months')::int = 96 and (c->>'term_share')::numeric = 50.0,
    'opción casi segura: financiero, se amortiza en la vida del bien (96 meses)';
  c := erp.lease_classify('{"transfers_ownership": false, "option_certain": false, "major_part": false, "term_months": 24, "life_months": 96}');
  assert c->>'kind' = 'operating' and jsonb_array_length(c->'yes') = 0, 'tres «no»: operativo';
  c := erp.lease_classify('{"transfers_ownership": false, "option_certain": false, "major_part": true, "term_months": 84, "life_months": 96}');
  assert c->>'kind' = 'finance' and (c->>'depreciation_months')::int = 84, 'solo el plazo: financiero, se amortiza en el plazo (el menor)';
  assert public.falla($q$select erp.lease_classify('{"transfers_ownership": true}')$q$, 'Answer the 3 questions'), 'faltan respuestas';
  assert public.falla(format('select erp.loan_create(%L::jsonb)', jsonb_build_object('company_id', e, 'kind', 'leasing', 'description', 'Fotocopiadora',
    'fair_value', 3000, 'instalment', 140, 'periods', 24, 'frequency', 12, 'start_date', '2026-12-01', 'useful_life_months', 96,
    'classification', jsonb_build_object('transfers_ownership', false, 'option_certain', false, 'major_part', false))), 'operating'),
    'un arrendamiento operativo no se da de alta (su cuota es un gasto, 621)';
end $$;

-- ---------- 2. Permuta (§3.2) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); g uuid := (select v from public.ctx where k = 'GAS'); n uuid := (select v from public.ctx where k = 'ELE'); begin
  assert public.lineas(e, '2026-06-01', 'Carretilla elevadora de gasoil%') = '213 D 9000.00 · 472 D 630.00 · 410 H 9630.00', 'carretilla de gasoil: 9.000 + IGIC, a crédito';
  assert public.lineas(e, '2026-10-31', 'Amortización hasta la permuta%') = '681 D 750.00 · 281 H 750.00', 'amortización de junio a octubre: 750';
  assert public.lineas(e, '2026-11-01', 'Permuta · entrega%') = '213 H 7000.00 · 477 H 490.00 · 440 D 7490.00', 'la entrega: IGIC 7 % de 7.000 = 490';
  assert public.lineas(e, '2026-11-01', 'Permuta · compra%') = '213 D 13000.00 · 472 D 910.00 · 410 H 13910.00', 'la compra: IGIC 7 % de 13.000 = 910';
  assert public.lineas(e, '2026-11-01', 'Permuta comercial%', 4) = '2813 D 750.00 · 6710 D 1250.00 · 2130 H 2000.00', 'la permuta: pérdida de 1.250';
  -- el asiento del §3.2, sumando las tres partes del 01-11, al céntimo
  assert (select string_agg(x, ' · ' order by x) from (
            select left(g.account_no, 3) || case when sum(l.debit - l.credit) > 0 then ' D ' || sum(l.debit - l.credit) else ' H ' || -sum(l.debit - l.credit) end as x
            from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
            where j.company_id = e and j.posting_date = '2026-11-01'
            group by g.account_no having sum(l.debit - l.credit) <> 0) s)
         = '213 D 13000.00 · 213 H 9000.00 · 281 D 750.00 · 410 H 13910.00 · 440 D 7490.00 · 472 D 910.00 · 477 H 490.00 · 671 D 1250.00',
    'el 01-11: 2813 750 + 213 nueva 13.000 + 472 910 + 671 1.250 = 213 vieja 9.000 + 477 490 + concesionario 6.420 neto';
  assert public.saldo(e, '41000003') + public.saldo(e, '44000001') = -(9630 + 6420), 'con el concesionario se deben 9.630 (gasoil) + 6.420 (permuta)';
  assert (select status || '/' || disposal_price from erp.fixed_assets where id = g) = 'disposed/7000.00', 'la de gasoil, de baja a 7.000';
  assert (select cost || '/' || start_date from erp.fixed_assets where id = n) = '13000.00/2026-11-01', 'la eléctrica: 13.000 desde el 01-11';
  assert erp.asset_depr_at(n, '2026-12-31') = 216.67, 'amortización de la nueva: 13.000 × 2/120 = 216,67';
  assert public.falla(format('select erp.cancel_disposal(%L)', g), 'exchanged'), 'una permuta no se deshace desde la ficha';
end $$;

-- La variante no comercial (solo para la prueba: se deshace al final del bloque)
do $$ declare e uuid := (select v from public.ctx where k = 'E'); f uuid; a uuid; pv jsonb; r jsonb; v_cost numeric; v_res numeric; v_67 numeric; v_77 numeric; begin
  begin
    f := erp.case_invoice(e, 'purchase', (select v from public.ctx where k = 'DC'), '2026-06-01', 'PRUEBA-1', 'Carretilla de prueba',
      '[{"account_no": "21300003", "amount": 9000, "tax_code": "IGIC7"}]');
    select asset_id into a from erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', 'Carretilla de prueba', 'asset_account_no', '21300003',
      'cost', 9000, 'useful_life_months', 60, 'start_date', '2026-06-01', 'invoice_id', f));
    pv := erp.asset_exchange_preview(jsonb_build_object('asset_id', a, 'date', '2026-11-01', 'fair_value_given', 7000, 'cash_paid', 6000,
      'fair_value_received', 15000, 'tax_code', 'IGIC7'));
    assert (pv->>'net_book_value')::numeric = 8250 and (pv#>>'{commercial,cost}')::numeric = 13000 and (pv#>>'{commercial,result}')::numeric = -1250
       and (pv#>>'{non_commercial,cost}')::numeric = 14250, 'la vista previa enseña los dos resultados: 13.000 / −1.250 y 14.250';
    v_67 := public.saldo(e, '67'); v_77 := public.saldo(e, '77');
    r := erp.asset_exchange(jsonb_build_object('asset_id', a, 'date', '2026-11-01', 'commercial', false, 'fair_value_given', 7000, 'cash_paid', 6000,
      'fair_value_received', 15000, 'tax_code', 'IGIC7', 'new_name', 'Carretilla de prueba nueva', 'new_asset_account_no', '21300004',
      'useful_life_months', 120, 'creditor_id', (select v from public.ctx where k = 'DC'), 'debtor_id', (select v from public.ctx where k = 'DD')));
    v_cost := (select cost from erp.fixed_assets where company_id = e and name = 'Carretilla de prueba nueva');
    v_res := (public.saldo(e, '67') - v_67) + (public.saldo(e, '77') - v_77);
    raise exception 'deshacer';
  exception when others then
    if sqlerrm <> 'deshacer' then raise; end if;
  end;
  assert v_cost = 14250.00, 'no comercial: 8.250 + 6.000 = 14.250';
  assert v_res = 0, 'no comercial: sin 671 ni 771';
  assert (r->>'chosen') = 'non_commercial' and (r->>'result')::numeric = 0, 'el resultado devuelto: sin resultado';
  assert not exists (select 1 from erp.fixed_assets where company_id = e and name like 'Carretilla de prueba%'), 'y la prueba no queda';
end $$;

-- ---------- 3. Compra del negocio (§3.3) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); fc uuid := (select v from public.ctx where k = 'FC'); begin
  assert public.lineas(e, '2026-10-01', 'Compra del negocio%') = '213 D 11000.00 · 204 D 4000.00 · 523 H 15000.00', 'compra: 213 + 204 / 523';
  assert (select cost || '/' || useful_life_months from erp.fixed_assets where id = fc) = '4000.00/120', 'fondo de comercio: 4.000 en 10 años';
  assert (select g.account_no from erp.fixed_assets a join erp.gl_accounts g on g.id = a.depreciation_account_id where a.id = fc) like '2804%', 'su amortización, a la 2804';
  assert (select g.account_no from erp.fixed_assets a join erp.gl_accounts g on g.id = a.expense_account_id where a.id = fc) like '680%', 'y a la 680';
  assert erp.asset_depr_at((select v from public.ctx where k = 'MAQ'), '2026-12-31') = 550.00, 'maquinaria: 11.000 × 3/60 = 550';
  assert erp.asset_depr_at(fc, '2026-12-31') = 100.00, 'fondo de comercio: 4.000 × 3/120 = 100';
  assert public.falla(format('select erp.business_combination(%L::jsonb)', jsonb_build_object('company_id', e, 'date', '2026-10-15', 'seller', 'Otra (ficticia)',
    'price', 10000, 'assets', jsonb_build_array(jsonb_build_object('name', 'Máquina', 'asset_account_no', '21300005', 'fair_value', 11000, 'useful_life_months', 60)))),
    'lower than the fair value'), 'un precio menor que los activos da error';
  assert (erp.business_combination_preview(jsonb_build_object('company_id', e, 'price', 15000,
    'assets', jsonb_build_array(jsonb_build_object('fair_value', 11000))))->>'goodwill')::numeric = 4000, 'vista previa: 4.000';
end $$;

-- ---------- El cierre (31-12): reclasificación y amortización ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); fc uuid := (select v from public.ctx where k = 'FC'); r jsonb; begin
  assert (select status || '/' || step from erp.closing_checklist(e, 2026) where code = 'financing') = 'pending/9', 'paso 9 (financiación, con el leasing) pendiente';
  r := erp.loan_year_end(e, '2026-12-31');
  assert public.lineas(e, '2026-12-31', 'Reclasificación a corto plazo%') = '174 D 3486.18 · 524 H 3486.18', 'reclasificación 3.486,18';
  assert public.saldo(e, '524') = -6886.46 and public.saldo(e, '174') = -19797.04, 'a 31-12: 524 = 6.886,46 y 174 = 19.797,04';
  assert public.saldo(e, '524') + public.saldo(e, '174') = -26683.50, 'deuda 26.683,50';
  assert (select status from erp.closing_checklist(e, 2026) where code = 'financing') = 'done', 'paso 9 hecho';
  assert (select status from erp.case_progress(e) where n = 48) = 'done', 'el paso 48 del caso, hecho';
  perform erp.post_depreciation(e, '2026-12-31');
  assert (select amount from erp.asset_depreciations where asset_id = (select v from public.ctx where k = 'VAN') and period_end = '2026-12-31') = 1875.00,
    'furgoneta: 30.000 × 6/96 = 1.875 (vida del bien: la opción es casi segura)';
  assert (select amount from erp.asset_depreciations where asset_id = (select v from public.ctx where k = 'ELE') and period_end = '2026-12-31') = 216.67, 'eléctrica 216,67';
  assert (select amount from erp.asset_depreciations where asset_id = (select v from public.ctx where k = 'MAQ') and period_end = '2026-12-31') = 550.00, 'maquinaria 550';
  assert (select amount from erp.asset_depreciations where asset_id = fc and period_end = '2026-12-31') = 100.00, 'fondo de comercio 100';
  assert (select status from erp.case_progress(e) where n = 49) = 'done', 'el paso 49 del caso, hecho';
  -- el deterioro del fondo de comercio se registra; revertirlo da error
  perform erp.impair_asset(jsonb_build_object('asset_id', fc, 'impairment_date', '2026-12-31', 'amount', 500));
  assert public.saldo(e, '690') = 500 and public.saldo(e, '290') = -500, 'deterioro 500: 690 / 290';
  assert public.falla(format('select erp.reverse_asset_impairment(%L::jsonb)', jsonb_build_object('asset_id', fc, 'reversal_date', '2026-12-31',
    'recoverable_value', 3900)), 'Goodwill impairment is never reversed'), 'el deterioro del fondo de comercio no se revierte';
  -- se deshace el deterioro de prueba (no es del caso)
  perform erp.cancel_asset_impairment(fc);
  assert public.saldo(e, '690') = 0, 'deterioro de prueba deshecho';
end $$;

-- ---------- 4. Efecto en 2026 (§3.4) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); d numeric; b numeric; begin
  select sum(d.amount) into d from erp.asset_depreciations d
  where d.asset_id in (select v from public.ctx where k in ('VAN', 'GAS', 'ELE', 'MAQ'));
  assert d = 3391.67, '681: 1.875 + 750 + 216,67 + 550 = 3.391,67';
  assert public.saldo(e, '680') = 100.00, '680: 100';
  assert public.saldo(e, '671') = 1250.00, '671: 1.250';
  assert public.saldo(e, '6623') + d + public.saldo(e, '680') + public.saldo(e, '671') = 5457.29, 'gastos nuevos: 5.457,29';
  -- v0.91.0: la subconsulta pedía partner_id (que no existe en business_partners) y sumaba todos los pagos de la empresa;
  -- hasta ahora solo había los del leasing. Con los cobros y pagos en dólares del caso, se filtra de verdad por la entidad
  select sum(p.amount) into b from erp.payments p where p.company_id = e and p.partner_id = (select bp.id from erp.business_partners bp
    where bp.company_id = e and bp.name = 'Arrendamientos Financieros Ficticios SA');
  assert b = 4314.36, 'banco: solo salen las cuotas del leasing (−4.314,36)';
  assert public.saldo(e, '57200001') = 19750 - 12717.80 - 4314.36 - 962.56, 'el banco del caso no queda en negativo (v0.91.0: − 962,56 de los dólares = 1.755,28)';
  assert public.saldo(e, '523') = -15000, 'la compra del negocio, a pagar en 2027 (523)';
  assert (select count(*) from erp.run_audit_checks(e, 2026, '2026-12-31') c where c.code in ('tax_quota') and c.status in ('warning', 'error')) = 0,
    'las dos operaciones de IGIC cuadran (el auditor no avisa)';
end $$;

-- ---------- 5. RLS y borrado ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert not exists (select 1 from erp.loans where company_id = e), 'RLS: otra empresa no ve los contratos';
  assert not exists (select 1 from erp.asset_operations where company_id = e), 'ni las operaciones';
  assert public.falla(format('select erp.asset_operations_list(%L)', e), 'permission'), 'ni la lista';
  assert public.falla(format('select erp.asset_exchange_preview(%L::jsonb)', jsonb_build_object('asset_id', (select v from public.ctx where k = 'ELE'),
    'date', '2026-12-01', 'fair_value_given', 1, 'tax_code', 'IGIC7')), 'not found'), 'ni la vista previa de la permuta';
  assert public.falla(format('select erp.business_combination(%L::jsonb)', jsonb_build_object('company_id', e, 'date', '2026-12-01', 'seller', 'X',
    'price', 1, 'assets', '[]'::jsonb)), 'permission'), 'ni compra un negocio';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); o jsonb; begin
  o := erp.asset_operations_list(e);
  assert jsonb_array_length(o) = 2 and o->0->>'kind' = 'business_combination' and o->1->>'kind' = 'exchange', 'la lista: compra del negocio y permuta';
  assert o->1->>'given_code' is not null and o->1->>'received_code' is not null, 'con sus fichas';
end $$;

reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); n int; t text; begin
  while erp.purge_company_step(e, 5000) > 0 loop end loop;
  perform erp.purge_company_step(e, 5000);
  foreach t in array array['asset_operations', 'loans', 'fixed_assets'] loop
    execute format('select count(*) from erp.%I where company_id = %L', t, e) into n;
    assert n = 0, 'borrado: ' || t;
  end loop;
end $$;

\echo '=========== TODAS LAS PRUEBAS DE LA FASE 113 (INMOVILIZADO Y LEASING) PASARON ==========='
