-- =====================================================================
-- PRUEBAS FASE 128 · Turoperadores, tarjeta virtual e inversión del sujeto pasivo (migración 0144 · v1.8.0)
-- ---------------------------------------------------------------------
--   1. la carga como la web (8 s por llamada) y las cifras de la v0.93: la cuenta de resultados no cambia;
--   2. el cupo de julio: 1.395 noches, 1.196 vendidas, 199 liberadas; antes de la fecha de liberación no están libres y después sí;
--   3. las facturas del turoperador y sus vencimientos; la cuenta al 30-09, con el cobro parcial y la antigüedad;
--   4. las comisiones de 2026 con IGIC7_ISP: 735,46 en julio al debe y al haber, en el modelo 420 y sin tocar el resultado;
--   5. la estancia en prepago: 1.066,00 + 74,62, comisión del banco 17,11 y 1.123,51 en el banco;
--   6. la ficha del hotel; 7. la cuenta de un cliente de la asesoría; la factura del mes con una factura periódica;
--   8. contratos y estancias a mano, y errores; una agencia canaria no propone inversión; 9. permisos; 10. borrar el hotel.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'hotel@test.local'), ('00000000-0000-0000-0000-0000000000b1', 'otro@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'member', 9), ('00000000-0000-0000-0000-0000000000b1', 'member', 9)
on conflict (user_id) do update set max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid, n numeric, t text);
grant all on public.ctx to authenticated;
create or replace function public.e(k text) returns uuid language sql stable as $$ select c.v from public.ctx c where c.k = $1 $$;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin execute sql; return false;
exception when others then
  if sqlerrm not like '%' || texto || '%' then raise exception 'Error distinto del esperado (%): %', texto, sqlerrm; end if;
  return true;
end $$;
grant execute on function public.falla(text, text) to authenticated;
create or replace function public.kpi(k jsonb, c text) returns numeric language sql immutable as $$ select (x->>'value')::numeric from jsonb_array_elements(k->'kpis') x where x->>'code' = c $$;
create or replace function public.parte(k jsonb, c text, p text) returns numeric language sql immutable as $$ select (x->'parts'->>p)::numeric from jsonb_array_elements(k->'kpis') x where x->>'code' = c $$;
-- el resultado (haber − debe de los grupos 6 y 7) y el movimiento de una cuenta entre dos fechas
create or replace function public.pyg(e uuid, d1 date, d2 date) returns numeric language sql stable as $$
  select coalesce(sum(l.credit - l.debit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between d1 and d2 and g.account_no ~ '^[67]' $$;
create or replace function public.mov(e uuid, p text, d1 date, d2 date) returns numeric language sql stable as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between d1 and d2 and g.account_no like p || '%' $$;
create or replace function public.apunte(v_entry uuid, cuenta text) returns numeric language sql stable as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = v_entry and g.account_no like cuenta || '%' $$;

-- ---------- 1. La carga ----------
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
set statement_timeout = '8s';
insert into public.ctx select 'H', (erp.create_case_company('cardon_azul', 'full')->>'company_id')::uuid;
select erp.case_continue(public.e('H'), 3) \g /dev/null
do $$ begin assert erp.hotel_prepaid_state(public.e('H')) is null, 'a medio cargar, el paso del prepago no se ofrece'; end $$;
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 1) \g /dev/null
select erp.flash_case_setup(public.e('H')) \g /dev/null
select erp.flash_case_setup(public.e('H')) \g /dev/null
set statement_timeout = 0;
insert into public.ctx select 'TO', id from erp.business_partners where company_id = public.e('H') and vat_registration_no = 'B38221008';
insert into public.ctx select 'AG', id from erp.business_partners where company_id = public.e('H') and vat_registration_no = 'B38221016' and partner_type = 'creditor';
do $$ declare h uuid := public.e('H'); begin
  assert (select count(*) from erp.allotment_contracts where company_id = h) = 1, 'repetir la preparación no repite el contrato';
  -- la cuenta de resultados de la v0.93 (ADR 0104), sin mover un céntimo
  assert public.pyg(h, '2026-01-01', '2026-01-31') = 115809.21 and public.pyg(h, '2026-07-01', '2026-07-31') = 94182.16 and public.pyg(h, '2026-01-01', '2026-12-31') = 1099052.87,
    'el resultado de enero, de julio y del año: ' || public.pyg(h, '2026-01-01', '2026-12-31');
end $$;

-- ---------- 2. El cupo de julio ----------
do $$ declare h uuid := public.e('H'); s jsonb; o jsonb; c jsonb; begin
  s := erp.allotment_status(h, '2026-07-31', '2026-07-01'); c := s->'contracts'->0;
  assert (c->>'allotted', c->>'sold', c->>'released', c->>'held', c->>'use_pct') = ('1395', '1196', '199', '0', '85.73'), 'julio entero: ' || c;
  assert (c->>'rooms', c->>'release_days', c->>'first_release', c->>'last_release') = ('45', '14', '2026-06-17', '2026-07-17') and (c#>>'{lines,0,price}')::numeric = 180 and c#>>'{lines,0,bundle}' = 'TI', 'el contrato';
  assert jsonb_array_length(s->'days') = 31 and not exists (select 1 from jsonb_array_elements(s->'days') d where (d->>'sold')::int + (d->>'released')::int + (d->>'held')::int <> 45), 'cada noche suma 45';
  -- la noche del 1 de julio se libera el 17 de junio
  assert (erp.allotment_status(h, '2026-06-16', '2026-07-01')->'total'->>'released')::int = 0 and (erp.allotment_status(h, '2026-06-17', '2026-07-01')->'total'->>'released')::int = 6, 'el 16 de junio nada; el 17, la primera noche';
  assert (erp.allotment_status(h, '2026-07-16', '2026-07-01')->'total'->>'held')::int = 7 and (erp.allotment_status(h, '2026-07-17', '2026-07-01')->'total'->>'held')::int = 0, 'el 17 de julio ya no queda nada guardado';
  -- lo guardado no está libre; lo liberado, sí
  o := erp.on_the_books(h, '2026-06-15', '2026-07-01');
  assert (o->'allotment'->>'held')::int = 199 and (o->'allotment'->>'released')::int = 0 and (o->>'free')::numeric = 3100 - 2004 - 199, 'el 15 de junio, 897 libres: ' || (o->>'free');
  o := erp.on_the_books(h, '2026-07-01', '2026-07-01');
  assert (o->'allotment'->>'released')::int = 90 and (o->'allotment'->>'held')::int = 109 and (o->>'free')::numeric = 3100 - (o->'total'->>'firm')::numeric - 109, 'el 1 de julio, 90 ya liberadas';
  o := erp.on_the_books(h, '2026-07-15', '2026-08-01');
  assert o->'allotment' = 'null'::jsonb and (o->>'free')::numeric = 3100 - (o->'total'->>'firm')::numeric, 'agosto no tiene contrato';
  assert erp.allotment_screen(h)->>'month' = '2026-07-01' and erp.allotment_screen(h)->'total'->>'use_pct' = '85.73' and jsonb_array_length(erp.allotment_screen(h)->'all') = 1, 'la pantalla abre en el mes del contrato';
end $$;

-- ---------- 3. Las facturas y la cuenta del turoperador ----------
do $$ declare h uuid := public.e('H'); s jsonb; o jsonb; r record; begin
  for r in select * from (values (date '2026-06-30', 182880.00, 12801.60, 195681.60, date '2026-08-29', 1016), ('2026-07-31', 215280.00, 15069.60, 230349.60, '2026-09-29', 1196), ('2026-08-31', 223200.00, 15624.00, 238824.00, '2026-10-30', 1240)) v(d, b, t, a, venc, n) loop
    assert (select (i.total_base, i.total_tax, i.total_amount, i.due_date) = (r.b, r.t, r.a, r.venc) from erp.invoices i where i.company_id = h and i.partner_id = public.e('TO') and i.invoice_type = 'sale' and i.invoice_date = r.d), 'la factura del ' || r.d;
    assert (select sum(s2.rooms * (s2.check_out - s2.check_in)) from erp.stays s2 join erp.invoices i on i.id = s2.invoice_id where i.company_id = h and i.partner_id = public.e('TO') and i.invoice_date = r.d) = r.n, 'sus noches: ' || r.d;
  end loop;
  s := erp.partner_statement(h, public.e('TO'), '2026-09-30');
  assert (s->'open'->0->>'amount')::numeric = 230349.60 and (s->'open'->0->>'paid')::numeric = 200000 and (s->'open'->0->>'pending')::numeric = 30349.60 and (s->'open'->0->>'days_overdue')::int = 1, 'julio, cobrada a medias: ' || (s->'open'->0);
  assert (s->'open'->1->>'pending')::numeric = 238824.00, 'agosto, entera';
  -- el diseño da 269.173,60 y 238.824,00 sin vencer: es la cuenta SIN la factura de septiembre, que se emite ese mismo día 30
  assert (select (x->>'balance')::numeric from jsonb_array_elements(s->'lines') x where x->>'date' = '2026-09-29') = 269173.60, 'el saldo tras el cobro parcial: 269.173,60';
  assert (s->>'balance')::numeric - (s->'open'->2->>'pending')::numeric = 269173.60 and (s->'aging'->>'not_due')::numeric - (s->'open'->2->>'pending')::numeric = 238824.00, 'sin la factura de septiembre, lo del diseño';
  assert (s->>'balance')::numeric = 473137.00 and (s->>'account_balance')::numeric = 473137.00 and (s->>'overdue')::numeric = 30349.60, 'con ella, el saldo de la 430: 473.137,00';
  assert s->'aging' @> '{"d1_30": 30349.60, "d31_60": 0, "d61_90": 0, "d90_plus": 0, "not_due": 442787.40}', 'la antigüedad: ' || (s->'aging');
  assert (s->'collection'->>'dso')::numeric = 64.7 and erp.collection_days(473137.00, 673137.00, 92) = 64.7 and erp.collection_days(10, 0, 30) is null, 'el periodo medio de cobro';
  o := erp.partner_statement(h, public.e('TO'), '2026-09-28');
  assert (o->>'overdue')::numeric = 0 and (o->>'balance')::numeric = 469173.60, 'el día antes no debía nada vencido';
  o := erp.partner_statement(h, public.e('TO'), '2026-10-15');
  assert (o->>'overdue')::numeric = 0 and (o->>'balance')::numeric = 473137.00 - 30349.60, 'el 15 de octubre, tras reclamar, llega el resto';
  -- la suma del extracto es siempre la última línea y la 430
  assert not exists (select 1 from generate_series(date '2026-01-31', '2026-12-31', '1 month') d, lateral (select erp.partner_statement(h, public.e('TO'), (date_trunc('month', d) + interval '1 month')::date - 1) as x) q
    where (x->>'balance')::numeric <> (x->>'account_balance')::numeric or (x->>'balance')::numeric <> (select sum(v.value::numeric) from jsonb_each_text(x->'aging') v)), 'cada mes, extracto = 430 = antigüedad';
end $$;

-- ---------- 4. Las comisiones con inversión del sujeto pasivo ----------
do $$ declare h uuid := public.e('H'); i erp.invoices; r record; begin
  select x.* into i from erp.invoices x where x.company_id = h and x.partner_id = public.e('AG') and x.invoice_date between '2026-07-01' and '2026-07-31';
  assert i.total_base = 10506.60 and i.total_amount = 10506.60, 'la agencia factura 10.506,60, sin impuesto: ' || i.total_amount;
  assert public.apunte(i.entry_id, '472') = 735.46 and public.apunte(i.entry_id, '477') = -735.46 and public.apunte(i.entry_id, '623') = 10506.60 and public.apunte(i.entry_id, '410') = -10506.60, 'julio: 472 y 477, 735,46 cada una';
  select count(*) as n, sum(t.tax_amount) as c into r from erp.invoice_tax_lines t join erp.invoices x on x.id = t.invoice_id
    where x.company_id = h and x.partner_id = public.e('AG') and x.invoice_date between '2026-01-01' and '2026-12-31' and t.tax_code = 'IGIC7_ISP';
  assert (r.n, r.c) = (12, 8571.65), 'las doce del año: ' || r;
  assert not exists (select 1 from erp.invoice_tax_lines t join erp.invoices x on x.id = t.invoice_id where x.company_id = h and x.partner_id = public.e('AG') and x.invoice_date >= '2026-01-01' and t.tax_code <> 'IGIC7_ISP'), 'ninguna con el IGIC de siempre';
  -- el modelo 420 las lleva dos veces: devengado y deducible
  assert (select amount from erp.tax_form_boxes(h, 2026, 3) where box = '20') = 735.46 + 761.67 + 650.29, '420 del 3T, cuota con inversión';
  assert (select amount from erp.tax_form_boxes(h, 2026, 3) where box = '25') = 87351.78 and (select amount from erp.tax_form_boxes(h, 2026, 3) where box = '40') = 13964.35, 'devengado 87.351,78; deducible 13.964,35';
  assert erp.proposed_tax_code(h, public.e('AG'), 'purchase') = 'IGIC7_ISP' and erp.proposed_tax_code(h, public.e('AG'), 'sale') is null and erp.proposed_tax_code(h, public.e('TO'), 'purchase') is null, 'solo se propone al comprar a alguien de fuera';
end $$;

-- ---------- 5. La estancia en prepago ----------
do $$ declare c jsonb; begin
  c := erp.prepaid_compare(10, 130, 18, 7, 1.5);
  assert c->'virtual_card' @> '{"revenue": 1066.00, "tax": 74.62, "invoice": 1140.62, "fee": 17.11, "bank": 1123.51, "result": 1048.89}', 'con tarjeta: ' || (c->'virtual_card');
  assert c->'hotel' @> '{"revenue": 1300.00, "commission": 234.00, "tax": 91.00, "invoice": 1391.00, "bank": 1157.00, "result": 1066.00}', 'en el hotel: ' || (c->'hotel');
end $$;
insert into public.ctx select 'jul', null, public.pyg(public.e('H'), '2026-07-01', '2026-07-31');
insert into public.ctx select 'anio', null, public.pyg(public.e('H'), '2026-01-01', '2026-12-31');
set statement_timeout = '8s';
insert into public.ctx select 'pre', null, null, erp.hotel_prepaid_case(public.e('H'))::text;
set statement_timeout = 0;
do $$ declare h uuid := public.e('H'); x jsonb := (select t::jsonb from public.ctx where k = 'pre'); s erp.stays; i erp.invoices; v_entry uuid; p record; begin
  assert erp.hotel_prepaid_state(h) = 'done' and public.falla(format('select erp.hotel_prepaid_case(%L)', h), 'already in this company'), 'el paso se da una vez';
  select * into s from erp.stays where id = (x->>'stay_id')::uuid; select * into i from erp.invoices where id = s.invoice_id;
  assert (s.price, s.public_price, s.commission_pct, s.collect_model, s.status) = (106.60, 130.00, 18.00, 'virtual_card', 'invoiced'), 'la estancia guarda el neto y el precio del cliente';
  assert (i.total_base, i.total_tax, i.total_amount) = (1066.00, 74.62, 1140.62), 'la factura a la agencia';
  select e.id into v_entry from erp.journal_entries e where e.company_id = h and e.entry_no = (x->>'entry_no')::int and e.posting_date = '2026-07-28';
  assert (public.apunte(v_entry, '572'), public.apunte(v_entry, '626'), public.apunte(v_entry, '430')) = (1123.51, 17.11, -1140.62), 'el banco abona 1.123,51 y se queda 17,11';
  assert public.pyg(h, '2026-07-01', '2026-07-31') = (select n from public.ctx where k = 'jul') + 1066.00 - 17.11 and public.pyg(h, '2026-01-01', '2026-12-31') = (select n from public.ctx where k = 'anio') + 1048.89, 'julio gana 1.048,89 más y ningún otro mes cambia';
  assert public.kpi(erp.sector_kpis(h, 2026, 7), 'prepaid_share') = 2.18 and public.parte(erp.sector_kpis(h, 2026, 7), 'prepaid_share', 'at_hotel') = 449, 'convive con las que pagan en el hotel: 10 de 459';
  assert (erp.departmental_pl(h, 2026, 7)->'totals'->>'unassigned')::numeric = 0, 'la 626, en su departamento';
  -- el tercer trimestre se vuelve a liquidar con sus 74,62 y Hacienda queda a cero
  select count(*) filter (where status = 'posted') as n, sum(final_result) filter (where status = 'posted' and quarter = 3) - sum(final_result) filter (where status = 'cancelled' and quarter = 3) as d into p from erp.tax_settlements where company_id = h and year = 2026 and tax_type = 'IGIC';
  assert (p.n, p.d) = (4, 74.62), 'cuatro liquidaciones y 74,62 más: ' || p;
  assert public.mov(h, '477', '2026-07-01', '2026-09-30') = 0 and public.mov(h, '472', '2026-07-01', '2026-09-30') = 0, 'el IGIC del trimestre, liquidado';
  assert not exists (select 1 from erp.open_items(h, '2026-12-31') o where o.pending <> 0 and o.due_date < '2026-12-31'), 'nada vencido a fin de año';
  assert public.falla(format('select erp.charge_virtual_card(%L)', s.id), 'already collected'), 'la tarjeta se cobra una vez';
end $$;

-- ---------- 6. La ficha del hotel ----------
do $$ declare h uuid := public.e('H'); k jsonb := erp.sector_kpis(h, 2026, 9); j jsonb := erp.sector_kpis(h, 2026, 7); begin
  assert public.kpi(j, 'allotment_use') = 85.73 and public.kpi(j, 'released_nights') = 199, 'el cupo de julio';
  assert public.kpi(k, 'operator_dso') = 64.7 and public.kpi(k, 'operator_overdue') = 30349.60 and public.parte(k, 'operator_overdue', 'd1_30') = 30349.60 and public.parte(k, 'operator_overdue', 'not_due') = 442787.40, 'septiembre: cobro y vencido';
  assert public.kpi(k, 'allotment_use') is null and public.kpi(k, 'prepaid_share') = 0, 'septiembre no tiene cupo ni prepago';
end $$;

-- ---------- 7. La cuenta del cliente en otra empresa, y su factura del mes ----------
set statement_timeout = '8s';
insert into public.ctx select 'M', (erp.create_case_company('mareta_alta', 'until_closing')->>'company_id')::uuid;
select erp.case_continue(public.e('M'), 3) \g /dev/null
select erp.case_continue(public.e('M'), 3) \g /dev/null
select erp.case_continue(public.e('M'), 3) \g /dev/null
select erp.case_continue(public.e('M'), 3) \g /dev/null
set statement_timeout = 0;
do $$ declare m uuid := public.e('M'); b record; x jsonb; p jsonb; y int; mm int; f date; begin
  for b in select id from erp.business_partners where company_id = m and partner_type = 'customer' loop
    x := erp.partner_statement(m, b.id, '2026-09-30');
    assert (x->>'balance')::numeric = (x->>'account_balance')::numeric and (x->>'balance')::numeric = (select sum(v.value::numeric) from jsonb_each_text(x->'aging') v), 'asesoría: extracto = 430 = antigüedad: ' || (x - 'lines');
  end loop;
  assert exists (select 1 from erp.business_partners bp where bp.company_id = m and bp.partner_type = 'customer' and jsonb_array_length(erp.partner_statement(m, bp.id, '2026-09-30')->'lines') > 3), 'y tienen movimientos';
  -- una cuota periódica sin emitir sale por la misma puerta
  select r.partner_id into b from erp.recurring_invoices r where r.company_id = m and r.end_date is null order by r.id limit 1;
  assert b.partner_id is not null, 'la asesoría tiene cuotas';
  f := date '2027-01-01';
  if not exists (select 1 from erp.fiscal_years where company_id = m and f between starting_date and ending_date) then perform erp.create_fiscal_year(m, 2027); end if;
  p := erp.monthly_settlement_preview(m, b.partner_id, f);
  assert not (p->>'nothing')::boolean and jsonb_array_length(p->'recurring') > 0, 'enero de 2027, por facturar: ' || p;
  x := erp.monthly_settlement(m, b.partner_id, f);
  assert (x->>'total')::numeric = (p->>'total')::numeric and (x->>'base')::numeric = (p->>'base')::numeric, 'factura lo que enseñó: ' || x;
  assert public.falla(format('select erp.monthly_settlement(%L, %L, %L)', m, b.partner_id, f), 'nothing left to invoice'), 'y no se factura dos veces';
end $$;

-- ---------- 8. A mano: contratos, estancias, facturas y errores ----------
do $$ declare h uuid := public.e('H'); t uuid := public.e('TO'); base jsonb; c jsonb; s jsonb; x jsonb; v_can uuid; v_pen uuid; begin
  base := jsonb_build_object('company_id', h, 'partner_id', t, 'start_date', '2027-01-10', 'end_date', '2027-01-19', 'rooms', 5, 'release_days', 7, 'lines', '[{"bundle": "TI", "price": 150}]'::jsonb);
  c := erp.save_allotment_contract(base);
  assert (c->>'nights')::int = 50 and c->>'code' is not null, 'un contrato a mano: ' || c;
  c := erp.save_allotment_contract(base || jsonb_build_object('id', c->>'id', 'rooms', 6, 'code', c->>'code'));
  assert (c->>'nights')::int = 60 and (select count(*) from erp.allotment_contracts where company_id = h) = 2, 'cambiarlo no crea otro';
  assert public.falla(format('select erp.save_allotment_contract(%L)', base), 'already has the allotment') and public.falla(format('select erp.save_allotment_contract(%L)', base || '{"rooms": 0}'), 'how many rooms')
     and public.falla(format('select erp.save_allotment_contract(%L)', base || '{"end_date": "2027-01-01"}'), 'first and the last night') and public.falla(format('select erp.save_allotment_contract(%L)', base || '{"lines": []}'), 'at least one board')
     and public.falla(format('select erp.save_allotment_contract(%L)', base || '{"release_days": 400}'), 'from 0 to 365') and public.falla(format('select erp.save_allotment_contract(%L)', base || jsonb_build_object('partner_id', public.e('AG'))), 'Choose the customer')
     and public.falla(format('select erp.save_allotment_contract(%L)', base || '{"start_date": "2027-03-01", "end_date": "2027-03-02", "lines": [{"bundle": "TI", "price": 0}]}'), 'over zero'), 'errores del contrato';
  perform erp.delete_allotment_contract((c->>'id')::uuid);
  assert (select count(*) from erp.allotment_contracts where company_id = h) = 1, 'y borrarlo quita solo ese';
  perform erp.create_fiscal_year(h, 2027);
  -- las noches de enero de un cliente, en una factura con su plazo de cobro
  perform erp.save_stay(jsonb_build_object('company_id', h, 'code', 'TO-A', 'segment', 'tour_operator', 'bundle', 'TI', 'partner_id', t, 'check_in', '2027-01-10', 'check_out', '2027-01-15', 'rooms', 2, 'price', 180, 'booked_on', '2026-12-01'));
  perform erp.save_stay(jsonb_build_object('company_id', h, 'code', 'TO-B', 'segment', 'tour_operator', 'bundle', 'TI', 'partner_id', t, 'check_in', '2027-01-28', 'check_out', '2027-02-01', 'rooms', 1, 'price', 180, 'booked_on', '2026-12-01'));
  perform erp.save_stay(jsonb_build_object('company_id', h, 'code', 'TO-C', 'segment', 'tour_operator', 'bundle', 'TI', 'partner_id', t, 'check_in', '2027-01-30', 'check_out', '2027-02-03', 'rooms', 1, 'price', 180, 'booked_on', '2026-12-01'));
  x := erp.monthly_settlement_preview(h, t, '2027-01-01');
  assert (x->'stays'->>'nights')::int = 14 and (x->>'base')::numeric = 2520 and (x->>'total')::numeric = 2696.40 and (x->'later'->>'nights')::int = 2, 'la que cruza el mes se factura en febrero: ' || x;
  x := erp.monthly_settlement(h, t, '2027-01-01');
  assert (x->>'total')::numeric = 2696.40 and x#>>'{invoices,0,date}' = '2027-01-31' and x#>>'{invoices,0,due_date}' = '2027-04-01' and jsonb_array_length(x->'invoices') = 1, 'una factura, a 60 días: ' || x;
  assert public.falla(format('select erp.monthly_settlement(%L, %L, %L)', h, t, '2027-01-01'), 'nothing left to invoice'), 'solo una vez';
  -- la tarjeta virtual
  base := jsonb_build_object('company_id', h, 'code', 'VIR-X', 'segment', 'online_agency', 'bundle', 'SA', 'partner_id', t, 'check_in', '2027-02-10', 'check_out', '2027-02-12', 'price', 100, 'collect_model', 'virtual_card', 'commission_pct', 15);
  assert public.falla(format('select erp.save_stay(%L)', base || '{"commission_pct": null}'), 'commission of the agency') and public.falla(format('select erp.save_stay(%L)', base || '{"commission_pct": 100}'), 'commission of the agency')
     and public.falla(format('select erp.save_stay(%L)', base || '{"deposit": 50}'), 'no deposit') and public.falla(format('select erp.save_stay(%L)', base || '{"collect_model": "otro"}'), 'Invalid collection model'), 'errores de la estancia';
  s := erp.save_stay(base);
  assert public.falla(format('select erp.charge_virtual_card(%L, %L)', s->>'id', '2027-02-11'), 'charged from the check-out') and public.falla(format('select erp.charge_virtual_card(%L, %L, 100)', s->>'id', '2027-02-12'), 'bank fee goes')
     and public.falla(format('select erp.stay_checkout(%L)', jsonb_build_object('stay_id', s->>'id', 'date', '2027-02-12', 'collect', true)), 'charge the card instead'), 'errores del cobro';
  x := erp.virtual_card_preview((s->>'id')::uuid, 2);
  assert x#>>'{virtual_card,invoice}' = '181.90' and x#>>'{virtual_card,fee}' = '3.64' and not (x->>'charged')::boolean, 'lo que se va a cobrar: ' || x;
  x := erp.charge_virtual_card((s->>'id')::uuid, '2027-02-12', 2);
  assert (x->>'total', x->>'fee', x->>'bank') = ('181.90', '3.64', '178.26'), 'y lo que se cobra: ' || x;
  s := erp.save_stay(base || '{"code": "VIR-0", "check_in": "2027-02-14", "check_out": "2027-02-15"}');
  assert (erp.charge_virtual_card((s->>'id')::uuid, '2027-02-15', 0)->>'fee')::numeric = 0, 'sin comisión del banco no hay 626';
  assert public.falla(format('select erp.charge_virtual_card(%L)', (select id from erp.stays where company_id = h and code = 'DIR-2607-1')), 'not paid with a virtual card'), 'una estancia normal no se cobra así';
  -- una agencia canaria: IGIC normal. Una de la Península: se propone la inversión
  select q.partner_id into v_can from erp.create_partner(h, 'creditor', 'Agencia Canaria Ficticia SL', 'B38221990', 'canary_islands') q;
  select q.partner_id into v_pen from erp.create_partner(h, 'vendor', 'Proveedor Peninsular Ficticio SL', 'B28221992', 'mainland') q;
  assert erp.proposed_tax_code(h, v_can, 'purchase') is null and erp.proposed_tax_code(h, v_pen, 'purchase') = 'IGIC7_ISP', 'canaria no; peninsular sí';
  perform erp.post_invoice(jsonb_build_object('company_id', h, 'invoice_type', 'purchase', 'partner_id', v_can, 'external_document_no', 'CAN-1', 'invoice_date', '2027-02-28',
    'lines', '[{"account_no": "62300001", "amount": 100, "tax_code": "IGIC7"}]'::jsonb));
  assert (select total_amount from erp.invoices where company_id = h and external_document_no = 'CAN-1') = 107.00 and not exists (select 1 from erp.journal_lines l join erp.invoices i on i.entry_id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
    where i.company_id = h and i.external_document_no = 'CAN-1' and g.account_no like '477%'), 'su factura trae IGIC y no toca la 477';
end $$;

-- ---------- 9. Permisos ----------
insert into public.ctx select 'S', id from erp.stays where company_id = public.e('H') and code = 'VIR-2607-1';
insert into public.ctx select 'C', id from erp.allotment_contracts where company_id = public.e('H');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false) \gset
do $$ declare h uuid := public.e('H'); t text; n int; begin
  foreach t in array array['allotment_contracts', 'allotment_lines'] loop
    execute format('select count(*) from erp.%I', t) into n;
    assert n = 0, 'otra persona no ve ' || t;
    assert not has_table_privilege('authenticated', 'erp.' || t, 'insert, update, delete') and not has_table_privilege('anon', 'erp.' || t, 'select'), 'solo se escribe con funciones: ' || t;
    assert (select c.relrowsecurity from pg_class c where c.oid = ('erp.' || t)::regclass), 'con seguridad por filas: ' || t;
  end loop;
  assert public.falla(format('select erp.allotment_status(%L, %L, %L)', h, '2026-07-01', '2026-07-01'), 'no permission') and public.falla(format('select erp.allotment_screen(%L)', h), 'no permission')
     and public.falla(format('select erp.partner_statement(%L, %L, %L)', h, public.e('TO'), '2026-09-30'), 'no permission') and public.falla(format('select erp.monthly_settlement_preview(%L, %L, %L)', h, public.e('TO'), '2026-09-30'), 'no permission')
     and public.falla(format('select erp.virtual_card_preview(%L)', public.e('S')), 'Unknown stay'), 'ni lee nada';
  assert erp.proposed_tax_code(h, public.e('AG'), 'purchase') is null and erp.hotel_prepaid_state(h) is null, 'ni averigua nada';
  assert public.falla(format('select erp.save_allotment_contract(%L)', jsonb_build_object('company_id', h)), 'No permission') and public.falla(format('select erp.delete_allotment_contract(%L)', public.e('C')), 'No permission')
     and public.falla(format('select erp.monthly_settlement(%L, %L, %L)', h, public.e('TO'), '2027-02-01'), 'No permission') and public.falla(format('select erp.charge_virtual_card(%L)', public.e('S')), 'No permission')
     and public.falla(format('select erp.hotel_prepaid_case(%L)', h), 'No permission'), 'ni cambia nada';
  foreach t in array array['allotment_days(uuid, date, date)', 'recurring_issue(uuid, uuid, date)', 'partners_collection(uuid, uuid[], date)', 'hotel_case_bookings(uuid)'] loop
    assert not has_function_privilege('authenticated', 'erp.' || t, 'execute') and not has_function_privilege('anon', 'erp.' || t, 'execute'), 'las internas, cerradas: ' || t;
  end loop;
  foreach t in array array['partner_statement(uuid, uuid, date)', 'charge_virtual_card(uuid, date, numeric, text)', 'monthly_settlement(uuid, uuid, date)', 'save_allotment_contract(jsonb)', 'proposed_tax_code(uuid, uuid, text)'] loop
    assert not has_function_privilege('anon', 'erp.' || t, 'execute'), 'sin sesión, nada: ' || t;
  end loop;
  assert not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'erp' and p.proname ~ '^(allotment_|save_allotment|delete_allotment|monthly_settlement|partner_statement|partners_collection|charge_virtual|virtual_card|recurring_issue|proposed_tax|hotel_prepaid)'
    and (not p.prosecdef or p.proconfig is null or not exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%'))), 'todas con security definer y su search_path fijo';
end $$;

-- ---------- 10. El hotel se borra entero, con su contrato ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
do $$ declare h uuid := public.e('H'); left_ int; begin
  for i in 1..10 loop left_ := erp.delete_company_step(h); exit when left_ = 0; end loop;
  assert left_ = 0 and not exists (select 1 from erp.companies where id = h), 'el hotel no se borra';
end $$;
reset role;
do $$ begin
  assert not exists (select 1 from erp.allotment_contracts where company_id = public.e('H')) and not exists (select 1 from erp.allotment_lines where company_id = public.e('H')), 'quedan restos del cupo';
end $$;

\echo 'FASE 128 OK'
