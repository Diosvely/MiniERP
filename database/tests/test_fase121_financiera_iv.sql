-- =====================================================================
-- PRUEBAS FASE 121 · Financiera IV: errores, estimaciones, hechos posteriores y vinculadas
-- (migración 0137 · v0.98.0 · ADR 0109)
-- ---------------------------------------------------------------------
-- Diseño v0.98.0 (22-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)», cargado por tandas:
--   1. hechos posteriores: el concurso de un cliente (desde la v1.0.0, el que debe lo más cercano a 15.000 €) deteriora todo su saldo en 2026 y la PyG de 2026 baja en esa
--      cifra; el incendio no crea asiento y sale en la memoria; ninguno de los dos entra tras la formulación o con 2026 cerrado;
--   2. molino: enero de 2027 = 720; 2026 sigue en 4.800; 8.640 al año hasta 2031;
--   3. almacén: el cambio de método lleva la diferencia, neta del 25 %, a la 113 (en los dos sentidos); la PyG no se mueve;
--   4. vinculada: 601 = 5.000, 113 = −1.000, IGIC 420, 6.420 al proveedor y su línea en la memoria; también por debajo del valor
--      razonable, en ventas y en una rectificativa;
--   5. seguro: 480 = 2.400, 113 = +1.800, 4752 = 600; 200 al mes en la 625; la PyG de 2026 no cambia;
--   6. errores: ajuste retroactivo sobre un ejercicio abierto, estimación con fecha anterior al último cierre, valor razonable
--      negativo, y todo lo que no se puede deshacer suelto;
--   7. deshacer cada pieza, RLS y borrado.
-- La cuota tras el cambio de estimación y el efecto en el impuesto, como funciones puras, los comprueba Vitest.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'fabrica@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', 'ajeno@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'member', 5)
on conflict (user_id) do update set max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
create table public.num (k text primary key, v numeric);
grant all on public.ctx, public.num to authenticated;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin
  execute sql;
  return false;
exception when others then
  if sqlerrm ilike '%' || texto || '%' then return true; end if;
  raise notice 'error inesperado: %', sqlerrm;
  return false;
end $$;
-- Saldo de las subcuentas que empiezan por un prefijo (Debe − Haber), entre dos fechas, sin cierres ni aperturas
create or replace function public.saldo(e uuid, pref text, desde date, hasta date) returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id where j.company_id = e and j.status = 'posted' and g.account_no like pref || '%'
    and j.posting_date between desde and hasta and j.entry_type not in ('closing', 'closing_pl', 'opening')
    and not exists (select 1 from erp.year_closings y where j.id in (y.closing_pl_entry_id, y.closing_entry_id, y.opening_entry_id));
$$;
create or replace function public.pyg(e uuid, anio int) returns numeric language sql as $$
  select -(public.saldo(e, '6', make_date(anio, 1, 1), make_date(anio, 12, 31)) + public.saldo(e, '7', make_date(anio, 1, 1), make_date(anio, 12, 31)));
$$;
-- Las líneas de los asientos de un día cuya descripción encaja (cuenta a 4 cifras sin el cero final)
create or replace function public.lineas(e uuid, fecha date, descr text) returns text language sql as $$
  select string_agg(rtrim(left(g.account_no, 4), '0') || case when l.debit > 0 then ' D ' || l.debit else ' H ' || l.credit end, ' · ' order by j.entry_no, l.line_no)
  from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.posting_date = fecha and j.description ilike descr;
$$;
grant execute on function public.falla(text, text), public.saldo(uuid, text, date, date), public.pyg(uuid, int), public.lineas(uuid, date, text) to authenticated;

-- La función pura del impuesto
do $$ begin
  assert (select tax || '/' || net from erp.prior_tax_effect(2400, 25)) = '600.00/1800.00', 'efecto en el impuesto: 600 / 1.800';
  assert (select tax || '/' || net from erp.prior_tax_effect(-29.14, 25)) = '-7.29/-21.85', 'con signo menos';
  assert (select net from erp.prior_tax_effect(100, 0)) = 100, 'sin impuesto';
end $$;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- El caso: lo de siempre y, después, las tandas ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e);
  assert (r->>'left')::int = 4, 'quedan cuatro tandas';
  assert (r->>'entries')::int = 86, 'la primera llamada carga lo mismo que en la v0.97.0 (86 asientos)';
  r := erp.case_continue(e, 1);
  assert (r->>'left')::int = 3, 'la primera tanda: diciembre';
  assert public.lineas(e, '2026-12-28', 'Seguro de la fábrica de 2027%') = '625 D 2400.00 · 572 H 2400.00', 'el error: 2.400 enteros a gasto';
end $$;

-- ---------- 1. Hechos posteriores ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); o jsonb; c uuid; begin
  o := erp.subsequent_events_overview(e, 2026);
  assert (o->>'open')::boolean and o->>'limit' = '2027-03-31', 'abierto hasta el 31-03-2027 (tres meses)';
  assert o#>>'{customers,0,name}' = 'Supermercados Ficticios Isleños SL' and (o#>>'{customers,0,balance}')::numeric = 174388.60, 'el que más debe: 174.388,60';
  -- v1.0.0: el caso deja en concurso a un cliente mediano, el que debe lo más cercano a 15.000 €
  c := (select (x->>'partner_id')::uuid from jsonb_array_elements(o->'customers') x where x->>'name' = 'Carretillas Ficticias del Sur SL' and (x->>'balance')::numeric = 7490.00);
  assert c is not null, 'Carretillas Ficticias del Sur SL: 7.490,00';
  insert into public.ctx values ('C', c);
  assert public.falla(format('select erp.register_subsequent_event(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'event_date', '2026-12-30', 'kind', 'disclosure', 'description', 'x', 'estimated_effect', 1)), 'happens between'), 'no antes del cierre';
  assert public.falla(format('select erp.register_subsequent_event(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'event_date', '2027-04-01', 'kind', 'disclosure', 'description', 'x', 'estimated_effect', 1)), 'happens between'), 'ni pasados los tres meses';
  assert public.falla(format('select erp.register_subsequent_event(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'event_date', '2027-02-01', 'description', 'x', 'estimated_effect', 1)), 'did it already exist'), 'hay que contestar la pregunta';
  assert public.falla(format('select erp.register_subsequent_event(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'event_date', '2027-02-01', 'kind', 'adjusts', 'description', 'x', 'estimated_effect', 1, 'debit_account_no', '57200001', 'credit_account_no', '70100001')), 'bank balance'), 'lo cobrado después no toca el banco del 31-12';
  assert public.falla(format('select erp.formulate_accounts(%L, 2026, %L)', e, '2027-04-15'), 'formulated between'), 'la formulación, en tres meses';
end $$;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); o jsonb; v numeric; begin
  -- un ajuste genérico y su vuelta atrás
  v := public.pyg(e, 2026);
  o := erp.register_subsequent_event(jsonb_build_object('company_id', e, 'year', 2026, 'event_date', '2027-01-20', 'kind', 'adjusts', 'description', 'Descuento que ya estaba pactado',
         'estimated_effect', 100, 'debit_account_no', '62500001', 'credit_account_no', '40000001'));
  assert public.pyg(e, 2026) = v - 100, 'un ajuste genérico baja el resultado de 2026';
  assert public.falla(format('select erp.reverse_entry((select entry_ids[1] from erp.subsequent_events where id = %L), %L, %L)', o->>'id', '2026-12-31', 'x'), 'Subsequent events'), 'su asiento no se anula suelto';
  perform erp.undo_subsequent_event((o->>'id')::uuid);
  assert public.pyg(e, 2026) = v, 'y al deshacerlo, vuelve';
  assert public.falla(format('select erp.undo_subsequent_event(%L)', o->>'id'), 'already undone'), 'una sola vez';
end $$;

do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  -- los pasos de cierre, sin los hechos, para medir cuánto baja la PyG
  insert into public.num values ('antes', public.pyg(e, 2026));
  perform erp.case_continue(e, 1);
  assert public.saldo(e, '694', '2026-01-01', '2026-12-31') = 7490.00 and public.saldo(e, '490', '2026-01-01', '2026-12-31') = -7490.00, 'deterioro 694/490 = saldo del cliente';
  assert public.pyg(e, 2026) - (select v from public.num where k = 'antes')
         = -7490.00 - public.saldo(e, '68', '2026-12-31', '2026-12-31') - 280 + 105.73 + 400 + 67.34, 'la PyG de 2026 baja en el deterioro (y en los otros pasos de cierre)';
  assert not exists (select 1 from erp.journal_entries where company_id = e and description ilike '%incendio%'), 'el incendio no crea asiento';
  assert (select cardinality(entry_ids) from erp.subsequent_events where company_id = e and kind = 'disclosure') = 0, 'ni lo apunta';
  assert (select jsonb_array_length(erp.memory_data(e, 2026)->'subsequent')) = 2, 'los dos salen en la memoria';
  assert (select x->>'notes' || '/' || (x->>'effect') from jsonb_array_elements(erp.memory_data(e, 2026)->'subsequent') x where x->>'kind' = 'disclosure')
         = 'Cubierto en parte por el seguro./15000.00', 'el incendio: 15.000, cubierto en parte';
  assert public.falla(format('select erp.cancel_impairment((select impairment_ids[1] from erp.subsequent_events where company_id = %L and kind = %L and status = %L))', e, 'adjusts', 'active'), 'Subsequent events'), 'el deterioro no se anula suelto';
end $$;

-- Deshacer el concurso devuelve la PyG (y no se guarda)
begin;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); v numeric := public.pyg(e, 2026); begin
  perform erp.undo_subsequent_event((select id from erp.subsequent_events where company_id = e and kind = 'adjusts' and status = 'active'));
  assert public.pyg(e, 2026) = v + 7490.00 and public.saldo(e, '490', '2026-01-01', '2026-12-31') = 0, 'deshecho: la PyG recupera 7.490,00';
end $$;
rollback;
-- Con las cuentas formuladas y 2026 aún abierto, tampoco
begin;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); k text; begin
  perform erp.formulate_accounts(e, 2026, '2027-03-31');
  foreach k in array array['adjusts', 'disclosure'] loop
    assert public.falla(format('select erp.register_subsequent_event(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'event_date', '2027-03-31', 'kind', k, 'description', 'tarde', 'estimated_effect', 1)), 'already formulated'), 'formuladas: ' || k;
  end loop;
end $$;
rollback;

do $$ declare e uuid := (select v from public.ctx where k = 'E'); k text; begin
  -- antes de cerrar: ni error de otro año ni cambio de criterio sobre un ejercicio abierto
  assert public.falla(format('select erp.prior_period_adjustment(%L::jsonb)', jsonb_build_object('company_id', e, 'kind', 'error', 'affected_year', 2026, 'date', '2027-04-20', 'description', 'x', 'account_no', '480', 'amount', 100)), 'still open'), 'retroactivo sobre un ejercicio abierto: error';
  assert public.falla(format('select erp.inventory_method_change(%L, %L, %L)', e, '2027-01-01', 'fifo'), 'still open'), 'y el almacén, igual';
  perform erp.case_continue(e, 1);
  assert (select status from erp.fiscal_years where company_id = e and year = 2026) = 'closed', '2026, cerrado';
  assert public.pyg(e, 2026) = 36805.60, 'el resultado de 2026, después del impuesto: 36.805,60. Positivo: ' || public.pyg(e, 2026);
  assert (select formulated_on from erp.accounts_formulations where company_id = e and year = 2026) = '2027-03-31', 'formuladas el 31-03-2027';
  foreach k in array array['adjusts', 'disclosure'] loop
    assert public.falla(format('select erp.register_subsequent_event(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'event_date', '2027-03-15', 'kind', k, 'description', 'tarde', 'estimated_effect', 1)), 'is closed'), 'con 2026 cerrado: ' || k;
  end loop;
end $$;

-- ---------- 2 a 5. Lo que pasa en 2027 ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; m uuid; a uuid; begin
  r := erp.case_continue(e, 1);
  assert (r->>'done')::boolean, 'el caso, entero';
  -- el molino
  m := (select id from erp.fixed_assets where company_id = e and name = 'Molino');
  assert (select sum(amount) from erp.asset_depreciations where asset_id = m and period_end = '2027-01-31') = 720, 'enero de 2027: 720';
  assert (select sum(amount) from erp.asset_depreciations where asset_id = m and period_end <= '2026-12-31') = 4800, '2026 sigue en 4.800';
  assert (select string_agg(year || ':' || amount, ' ' order by year) from erp.depreciation_schedule(m))
         = '2026:4800.00 2027:8640.00 2028:8640.00 2029:8640.00 2030:8640.00 2031:8640.00', 'cuadro: 4.800 y cinco años de 8.640';
  assert (select net_value || '/' || old_monthly || '/' || new_monthly from erp.asset_estimate_changes where asset_id = m) = '43200.00/400.00/720.00', 'neto 43.200; 400 → 720';
  -- el almacén: de precio medio a FIFO
  assert public.lineas(e, '2027-01-01', 'Cambio de criterio%') = '31 D 29.14 · 113 H 21.85 · 4752 H 7.29', 'la diferencia, neta del 25 %, a la 113';
  assert (erp.stock_overview(e)#>>'{materials,0,balance_value}')::numeric = 1377.00, 'el almacén vale 1.377,00 (FIFO)';
  assert public.saldo(e, '310', '2026-01-01', '2027-12-31') = 1377.00, 'y la 310, lo mismo';
  assert (erp.stock_month(e, 2027, 1)#>>'{accounts,0,variation}')::numeric = 0, 'el cambio no pasa por la variación de existencias (611)';
  -- la vinculada
  assert public.lineas(e, '2027-02-05', 'Pimienta%') = '601 D 5000.00 · 113 D 1000.00 · 4721 D 420.00 · 4 H 6420.00', 'vinculada: 5.000, 1.000 a reservas, IGIC 420, 6.420';
  assert (select x->>'name' || '/' || (x->>'difference') || '/' || (x->>'over_threshold') from jsonb_array_elements(erp.memory_data(e, 2027)->'related') x)
         = 'Finca El Socio, S.L. (ficticia)/1000.00/false', 'su línea en la memoria, por debajo del umbral';
  assert not exists (select 1 from erp.corporate_tax_proposals(e, 2027) where origin = 'equity_costs'), 'el reparto al socio no se propone como gasto deducible';
  -- el error del seguro
  assert public.lineas(e, '2027-04-20', 'Corrección de un error%') = '48 D 2400.00 · 113 H 1800.00 · 4752 H 600.00', 'seguro: 480 = 2.400, 113 = +1.800, 4752 = 600';
  assert public.saldo(e, '625', '2027-01-01', '2027-04-30') = 800 and public.saldo(e, '480', '2027-01-01', '2027-04-30') = 1600, 'cuatro meses a 200';
  assert (select count(*) from erp.prior_period_releases where company_id = e and amount = 200) = 4, '200 cada mes';
  assert public.pyg(e, 2026) = 36805.60, 'la PyG de 2026 no cambia';
  a := (select id from erp.prior_period_adjustments where company_id = e and kind = 'error');
  assert (select warnings from erp.prior_period_adjustments where id = a) = '[]', 'sin avisos: en 2026 sí se pagó impuesto (v1.0.0)';
  assert jsonb_array_length(erp.memory_data(e, 2027)->'restatements') = 2 and jsonb_array_length(erp.memory_data(e, 2027)->'estimates') = 1, 'la memoria: dos reexpresiones y una estimación';
  assert (select count(*) from erp.case_progress(e) where n between 56 and 64 and status = 'done') = 9, 'los nueve pasos, hechos';
  assert not exists (select 1 from erp.run_audit_checks(e, 2027, '2027-04-30') where code in ('adjustments_ledger', 'controlled') and status <> 'ok'), 'la 480 cuadra y nada sale como asiento a mano';
  -- hasta diciembre: 2.400 en la 625 y la 480 a cero
  perform erp.prior_period_release(a, '2027-12-31');
  assert public.saldo(e, '625', '2027-01-01', '2027-12-31') = 2400 and public.saldo(e, '480', '2027-01-01', '2027-12-31') = 0, 'en diciembre: 2.400 imputados y la 480 a cero';
  assert public.falla(format('select erp.prior_period_release(%L, %L)', a, '2027-12-31'), 'No finished month'), 'no se imputa dos veces';
end $$;

-- El sentido contrario del almacén: de FIFO a precio medio (y no se guarda)
begin;
-- v1.21.11: la pimienta de febrero entra en el almacén; sin sus movimientos el cambio se puede deshacer
reset role;
delete from erp.stock_moves where move_date >= '2027-01-01' and company_id = (select v from public.ctx where k = 'E');
set role authenticated;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  perform erp.undo_prior_period_adjustment((select id from erp.prior_period_adjustments where company_id = e and kind = 'policy'));
  assert (erp.stock_overview(e)#>>'{materials,0,balance_value}')::numeric = 1347.86 and public.saldo(e, '310', '2026-01-01', '2027-12-31') = 1347.86, 'deshecho: vuelve a 1.347,86';
  assert not exists (select 1 from erp.stock_methods where company_id = e and year = 2027), 'y al método de antes';
end $$;
reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  update erp.stock_methods set method = 'fifo' where company_id = e;
  perform erp.stock_revalue(id) from erp.materials where company_id = e;
end $$;
set role authenticated;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; begin
  r := erp.inventory_method_change(e, '2027-01-01', 'average');
  assert (r->>'gross')::numeric = -29.14 and (r->>'net')::numeric = -21.85, 'FIFO → precio medio: −29,14 (−21,85 neto)';
  assert public.falla(format('select erp.inventory_method_preview(%L, %L, %L)', e, '2027-01-01', 'fifo'), 'already changed'), 'el método de un año se cambia una vez';
  assert (select string_agg(left(x->>'account_no', 4) || ' ' || (x->>'debit') || '/' || (x->>'credit'), ' · ') from jsonb_array_elements(r->'lines') x)
         = '3100 0.00/29.14 · 1130 21.85/0.00 · 4709 7.29/0.00', '113 D 21,85 · 4709 D 7,29 / 310 H 29,14';
end $$;
rollback;

-- Tras el cambio, los vales salen ya con el método nuevo y no se puede deshacer
begin;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; begin
  r := erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'ACEITE', 'kind', 'issue', 'date', '2027-01-10', 'qty', 55, 'center', '02'));
  assert (erp.stock_overview(e)#>>'{materials,0,balance_value}')::numeric = 1377.00 - 55 * 5.40, 'un vale de 55 kg sale a 5,40 (el lote de FIFO)';
  assert public.falla(format('select erp.undo_prior_period_adjustment((select id from erp.prior_period_adjustments where company_id = %L and kind = %L))', e, 'policy'), 'cannot be undone'), 'con movimientos nuevos no se deshace';
end $$;
rollback;

-- ---------- 4 bis. Vinculadas: por debajo, en ventas y en una rectificativa ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); p uuid; c uuid; f uuid; b jsonb; r record; begin
  p := (select partner_id from erp.related_party_operations where company_id = e);
  b := jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'document_kind', 'invoice', 'partner_id', p, 'invoice_date', '2027-03-01', 'related_party', true,
         'lines', '[{"account_no": "60100001", "amount": 100, "tax_code": "IGIC7"}, {"account_no": "62500001", "amount": 200, "tax_code": "IGIC7"}]'::jsonb);
  assert public.falla(format('select erp.post_invoice(%L::jsonb)', b || '{"external_document_no": "V-1", "fair_value": -5}'), 'cannot be negative'), 'valor razonable negativo: error';
  assert public.falla(format('select erp.post_invoice(%L::jsonb)', b || '{"external_document_no": "V-1", "fair_value": 0}'), 'negative or zero'), 'ni cero';
  assert public.falla(format('select erp.post_invoice(%L::jsonb)', b || '{"external_document_no": "V-1"}'), 'Write the fair value'), 'ni vacío';
  -- la vista previa y el asiento, iguales; 300 pactados que valen 450: el socio aporta 150
  assert (select string_agg(rtrim(left(account_no, 4), '0') || ' ' || debit || '/' || credit, ' · ' order by line_no) from erp.preview_invoice(b || '{"external_document_no": "V-1", "fair_value": 450}'))
         = '601 150.00/0 · 625 300.00/0 · 113 0/150.00 · 4721 21.00/0 · 4 0/321.00', 'vista previa: 450 de gasto, 150 a reservas, IGIC sobre 300';
  select * into r from erp.post_invoice(b || '{"external_document_no": "V-1", "fair_value": 450}');
  assert (select total_base || '/' || total_tax || '/' || total_amount from erp.invoices where id = r.invoice_id) = '300.00/21.00/321.00', 'la factura es la pactada: 300 + 21';
  assert (select effect || '/' || difference from erp.related_party_operations where invoice_id = r.invoice_id) = 'contribution/-150.00', 'aportación de 150';
  -- la rectificativa obliga a marcarla y da la vuelta a todo
  assert public.falla(format('select erp.post_invoice(%L::jsonb)', (b - 'related_party') || jsonb_build_object('document_kind', 'credit_memo', 'external_document_no', 'V-1R', 'corrected_invoice_id', r.invoice_id)), 'related party'), 'la rectificativa, también vinculada';
  select * into r from erp.post_invoice(b || jsonb_build_object('document_kind', 'credit_memo', 'external_document_no', 'V-1R', 'fair_value', 450, 'corrected_invoice_id', r.invoice_id));
  assert (select sum(difference) from erp.related_party_operations where company_id = e and price in (300, -300)) = 0, 'la rectificativa compensa la diferencia';
  assert public.saldo(e, '113', '2027-03-01', '2027-03-01') = 0, 'y la 113 vuelve a su sitio';
  -- una venta por debajo de mercado: 800 por lo que vale 1.000. Se ingresa 1.000 y los 200 son un reparto
  select partner_id into c from erp.create_partner(e, 'customer', 'Tienda del socio (ficticia)', 'B38999983');
  select invoice_id into f from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'document_kind', 'invoice', 'partner_id', c, 'invoice_date', '2027-03-02',
    'related_party', true, 'relation', 'shareholder', 'fair_value', 1000, 'lines', '[{"account_no": "70100001", "amount": 800, "tax_code": "IGIC7"}]'::jsonb));
  assert (select string_agg(rtrim(left(g.account_no, 4), '0') || ' ' || l.debit || '/' || l.credit, ' · ' order by l.line_no) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
          where l.entry_id = (select entry_id from erp.invoices where id = f)) = '701 0.00/1000.00 · 113 200.00/0.00 · 4771 0.00/56.00 · 43 856.00/0.00', 'venta: 701 a 1.000, 113 D 200, IGIC sobre 800';
  assert (select effect from erp.related_party_operations where invoice_id = f) = 'distribution', 'reparto';
  assert (select relation from erp.related_parties where partner_id = c) = 'shareholder', 'queda como socio';
  -- al valor razonable, ni una línea más; y una factura corriente no cambia
  assert (select count(*) from erp.preview_invoice(b || '{"fair_value": 300}')) = (select count(*) from erp.preview_invoice(b - 'related_party')), 'a precio de mercado, el asiento de siempre';
  assert public.falla(format('select erp.post_invoice(%L::jsonb)', jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'document_kind', 'invoice', 'partner_id', c, 'invoice_date', '2027-03-03',
    'lines', '[{"account_no": "11300001", "amount": 10, "tax_code": "IGIC7", "related_diff": 1}]'::jsonb)), 'not valid in an issued invoice'), 'la marca interna no se acepta desde fuera';
  -- el aviso del umbral
  perform erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'document_kind', 'invoice', 'partner_id', c, 'invoice_date', '2027-03-04',
    'related_party', true, 'fair_value', 250000, 'lines', '[{"account_no": "70100001", "amount": 250000, "tax_code": "IGIC7"}]'::jsonb));
  assert (select (x->>'over_threshold')::boolean from jsonb_array_elements(erp.related_party_summary(e, 2027)) x where x->>'partner_id' = c::text), 'más de 250.000 en el año: aviso';
end $$;

-- ---------- 6. Errores ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m uuid; b jsonb; begin
  m := (select id from erp.fixed_assets where company_id = e and name = 'Envasadora');
  b := jsonb_build_object('asset_id', m, 'date', '2027-02-01', 'new_life_months', 96, 'reason', 'x');
  assert public.falla(format('select erp.estimate_change(%L::jsonb)', b || '{"date": "2026-06-01"}'), 'never retroactive'), 'estimación con fecha anterior al último cierre: error';
  assert public.falla(format('select erp.estimate_change(%L::jsonb)', b || '{"date": "2027-01-15"}'), 'already depreciated'), 'ni en un mes ya amortizado';
  assert public.falla(format('select erp.estimate_change(%L::jsonb)', b || '{"date": "2027-04-01"}'), 'Post the depreciation'), 'ni con meses sin amortizar en medio';
  assert public.falla(format('select erp.estimate_change(%L::jsonb)', b || '{"new_life_months": 13}'), 'must be longer'), 'la vida nueva, más larga que lo ya usado';
  assert public.falla(format('select erp.estimate_change(%L::jsonb)', b || '{"new_residual": 60000}'), 'residual value'), 'el residual, por debajo del neto';
  assert public.falla(format('select erp.estimate_change(%L::jsonb)', b || '{"new_life_months": 120}'), 'Nothing changes'), 'algo tiene que cambiar';
  assert public.falla(format('select erp.estimate_change(%L::jsonb)', b - 'reason'), 'Explain why'), 'y hay que decir por qué';
  -- solo el valor residual: 60.000 − 6.500 amortizados = 53.500; menos 10.700 = 42.800 en 107 meses = 400
  assert (erp.estimate_change_preview(b - 'new_life_months' || '{"new_residual": 10700}')->>'new_monthly')::numeric = 400, 'cambio del valor residual: 400 al mes';
  b := jsonb_build_object('company_id', e, 'kind', 'error', 'affected_year', 2026, 'date', '2027-05-01', 'description', 'x', 'account_no', '480', 'amount', 100);
  assert public.falla(format('select erp.prior_period_adjustment(%L::jsonb)', b || '{"account_no": "62500001"}'), 'never goes to the income statement'), 'un error de otro año nunca va a la PyG';
  assert public.falla(format('select erp.prior_period_adjustment(%L::jsonb)', b || '{"account_no": "57200001"}'), 'cannot be corrected here'), 'ni al banco';
  assert public.falla(format('select erp.prior_period_adjustment(%L::jsonb)', b || '{"date": "2026-12-31"}'), 'is closed'), 'la fecha, en un ejercicio abierto';
  assert public.falla(format('select erp.prior_period_adjustment(%L::jsonb)', b || '{"affected_year": 2027}'), 'still open'), 'y el año corregido, cerrado';
  assert public.falla(format('select erp.prior_period_adjustment(%L::jsonb)', b || '{"tax_account": "4709"}'), 'according to its sign'), 'la 4709, solo para recuperar';
  assert public.falla(format('select erp.prior_period_adjustment(%L::jsonb)', b || '{"reserve": "100"}'), '113 or 121'), 'contra reservas: 113 o 121';
  assert public.falla(format('select erp.reopen_fiscal_year(%L, 2026)', e), 'undo them first'), '2026 no se reabre con correcciones hechas';
  assert public.falla(format('select erp.reverse_entry((select entry_id from erp.prior_period_adjustments where company_id = %L and kind = %L), %L, %L)', e, 'error', '2027-04-20', 'x'), 'Year-end adjustments'), 'su asiento no se anula suelto';
end $$;

-- A la 121, sin impuesto y con signo menos; y deshacer el error con lo imputado (no se guarda)
begin;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; begin
  r := erp.prior_period_adjustment(jsonb_build_object('company_id', e, 'kind', 'error', 'affected_year', 2026, 'date', '2027-05-01', 'description', 'Ingreso cobrado por adelantado', 'account_no', '485',
         'amount', -500, 'reserve', '121', 'tax_rate', 0));
  assert (select string_agg(left(x->>'account_no', 3) || ' ' || (x->>'debit') || '/' || (x->>'credit'), ' · ') from jsonb_array_elements(r->'lines') x) = '485 0.00/500.00 · 121 500.00/0.00', '121 D 500 / 485 H 500';
  perform erp.undo_prior_period_adjustment((select id from erp.prior_period_adjustments where company_id = e and kind = 'error' and code = 'AJR-0002'));
  assert public.saldo(e, '480', '2027-01-01', '2027-12-31') = 0 and public.saldo(e, '625', '2027-01-01', '2027-12-31') = 0, 'deshecho: ni 480 ni 625';
  assert public.saldo(e, '4752', '2027-01-01', '2027-12-31') = -7.29, 'y la 4752, solo con lo del almacén';
end $$;
rollback;
begin;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); c uuid; begin
  c := (select id from erp.asset_estimate_changes where company_id = e);
  assert public.falla(format('select erp.undo_estimate_change(%L)', c), 'cancel them first'), 'con enero amortizado, primero se anula enero';
end $$;
rollback;

-- ---------- 7. RLS y borrado ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); t text; n int; begin
  foreach t in array array['prior_period_adjustments', 'prior_period_releases', 'stock_method_changes', 'asset_estimate_changes', 'accounts_formulations', 'subsequent_events',
                           'related_parties', 'related_party_operations'] loop
    execute format('select count(*) from erp.%I where company_id = %L', t, e) into n;
    assert n = 0, 'RLS: otra empresa no ve ' || t;
    assert public.falla(format('delete from erp.%I', t), 'permission denied'), 'ni se escribe a mano: ' || t;
  end loop;
  assert erp.restatements_overview(e) is null and erp.related_party_summary(e, 2027) is null, 'ni los resúmenes';
  assert public.falla(format('select erp.subsequent_events_overview(%L, 2026)', e), 'Not allowed'), 'ni los hechos posteriores';
  assert public.falla(format('select erp.formulate_accounts(%L, 2027, %L)', e, '2028-03-01'), 'permission'), 'ni formula';
  assert public.falla(format('select erp.prior_period_adjustment(%L::jsonb)', jsonb_build_object('company_id', e, 'amount', 1)), 'permission'), 'ni corrige';
  assert public.falla(format('select erp.inventory_method_change(%L, %L, %L)', e, '2027-01-01', 'average'), 'permission'), 'ni cambia el método';
  assert public.falla(format('select erp.save_related_party(%L::jsonb)', jsonb_build_object('company_id', e)), 'permission'), 'ni marca vinculadas';
  assert public.falla(format('select erp.case_continue(%L, 1)', e), 'permission'), 'ni sigue el caso';
  assert public.falla(format('select erp.fin4_case_stage(%L, 1, %L)', e, 'full'), 'permission denied'), 'ni llama a la tanda suelta';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- «Hasta el cierre»: solo diciembre; el resto lo hace quien estudia
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'until_closing');
  e := (r->>'company_id')::uuid;
  assert (r->>'left')::int = 1, 'una tanda';
  assert (erp.case_continue(e, 3)->>'done')::boolean, 'y ya está';
  assert (select string_agg(n::text, ',' order by n) from erp.case_progress(e) where n >= 56 and status = 'pending') = '57,58,59,60,61,62,63,64', 'pendientes, del 57 al 64';
end $$;

reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); n int; t text; begin
  while erp.purge_company_step(e, 5000) > 0 loop end loop;
  perform erp.purge_company_step(e, 5000);
  foreach t in array array['prior_period_adjustments', 'prior_period_releases', 'stock_method_changes', 'asset_estimate_changes', 'accounts_formulations', 'subsequent_events',
                           'related_parties', 'related_party_operations', 'invoices', 'journal_entries'] loop
    execute format('select count(*) from erp.%I where company_id = %L', t, e) into n;
    assert n = 0, 'borrado: ' || t;
  end loop;
end $$;

\echo '=========== TODAS LAS PRUEBAS DE LA FASE 121 (FINANCIERA IV) PASARON ==========='
