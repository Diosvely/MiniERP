-- =====================================================================
-- PRUEBAS FASE 127 · Reservas en firme, previsión, anulaciones y cierre del día (migración 0143 · v1.7.0)
-- ---------------------------------------------------------------------
--   1. la carga como la web (8 s por llamada): las fechas de reserva no mueven ni un apunte, y las cifras de la v0.93 siguen igual;
--   2. lo que se sabía el 15-06 de julio: 2.004 noches en firme (64,65 %), ritmo 105, previsión 2.543 (82,03 %), 108,04 € de media;
--   3. con la mitad de ritmo, la previsión baja y se pone en ámbar;
--   4. la operación: 2.392 personas-día, 35.880 € de compras y 1.271,50 h de pisos; el plan diario y la capacidad, si se eligen;
--   5. las anulaciones: devuelto con su IGIC, retenido a la 759 y sin depósito; la tasa (2,68 %);
--   6. el cierre del 15-07: estancias, −50,00 € en la caja y 1.245,00 € en el banco. Y en un supermercado;
--   7. errores; 8. permisos.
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
create or replace function public.seg(o jsonb, s text) returns jsonb language sql immutable as $$ select x from jsonb_array_elements(o->'segments') x where x->>'segment' = s $$;
-- la huella de toda la contabilidad: cualquier apunte que cambie la cambia
create or replace function public.huella(e uuid) returns text language sql stable as $$
  select md5(string_agg(j.entry_no || '|' || j.posting_date || '|' || g.account_no || '|' || l.debit || '|' || l.credit, ';' order by j.entry_no, l.line_no))
  from erp.journal_entries j join erp.journal_lines l on l.entry_id = j.id join erp.gl_accounts g on g.id = l.gl_account_id where j.company_id = e $$;
-- el movimiento de una cuenta en un asiento
create or replace function public.apunte(v_entry uuid, cuenta text) returns numeric language sql stable as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = v_entry and g.account_no like cuenta || '%' $$;

-- ---------- 1. La carga ----------
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
set statement_timeout = '8s';
insert into public.ctx select 'H', (erp.create_case_company('cardon_azul', 'full')->>'company_id')::uuid;
select erp.case_continue(public.e('H'), 1) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
insert into public.ctx select 'antes', null, count(*), public.huella(public.e('H')) from erp.journal_entries where company_id = public.e('H');
insert into public.ctx select 'noches', null, sum(rooms * (check_out - check_in)), sum(rooms * (check_out - check_in) * price)::text from erp.stays where company_id = public.e('H');
select erp.flash_case_setup(public.e('H')) \g /dev/null
insert into public.ctx select 'filas', null, count(*) from erp.stays where company_id = public.e('H');
select erp.flash_case_setup(public.e('H')) \g /dev/null
set statement_timeout = 0;
do $$ declare h uuid := public.e('H'); begin
  assert public.huella(h) = (select t from public.ctx where k = 'antes'), 'poner las fechas de reserva no mueve ni un apunte';
  assert (select sum(rooms * (check_out - check_in)) || '|' || sum(rooms * (check_out - check_in) * price) from erp.stays where company_id = h) = (select n || '|' || t from public.ctx where k = 'noches'), 'las mismas noches y el mismo importe';
  assert (select count(*) from erp.stays where company_id = h) = (select n from public.ctx where k = 'filas'), 'repetirlo no parte nada otra vez';
  assert not exists (select 1 from erp.stays where company_id = h and (booked_on is null or booked_on > check_in)), 'todas con su fecha, y ninguna después de llegar';
  assert (select max(check_out - check_in) from erp.stays where company_id = h and status = 'invoiced') = 7, 'ya no hay bloques de un mes';
  assert (select sum(deposit) from erp.stays where company_id = h and code like 'DIR-2607-%') = 25000.00 and not exists (select 1 from erp.stays where company_id = h and booked_on > deposit_date), 'el depósito, repartido entre lo ya reservado';
  -- cada noche de julio duermen las mismas habitaciones que con los bloques
  assert not exists (select 1 from generate_series(date '2026-07-01', '2026-07-15', '1 day') d where (select sum(rooms) from erp.stays where company_id = h and check_in <= d and check_out > d and status <> 'no_show') <> 83), 'del 1 al 15, 83 habitaciones';
  -- la caja de julio: cambia el reparto por días, no el total ni lo vendido hasta el 14
  assert (select sum(total_base) || '|' || sum(total_tax) from erp.daily_sales where company_id = h and sale_date between '2026-07-01' and '2026-07-31') = '17364.71|1215.51', 'el bar de julio, como en la v0.93';
  assert (select sum(total_base) from erp.daily_sales where company_id = h and sale_date between '2026-07-01' and '2026-07-14') = 14 * 560.15, 'y hasta el 14, también';
  assert public.kpi(erp.hotel_kpis(h, 2026, 7), 'occupancy') = 82.00 and public.kpi(erp.hotel_kpis(h, 2026, 7), 'adr') = 110.97 and public.kpi(erp.hotel_kpis(h, 2026, 7), 'rooms_hour') = 1.89, 'la ficha de siempre';
end $$;

-- ---------- 2. Lo que se sabía el 15 de junio ----------
do $$ declare h uuid := public.e('H'); o jsonb; s jsonb; k jsonb; t0 timestamptz := clock_timestamp(); begin
  o := erp.on_the_books(h, '2026-06-15', '2026-07-01');
  assert clock_timestamp() - t0 < interval '1 second', 'en menos de un segundo';
  s := public.seg(o, 'tour_operator'); assert (s->>'final', s->>'firm', s->>'pace', s->>'forecast') = ('1196', '1196', '0', '1196') and (s->>'pct')::numeric = 100, 'turoperador: ' || s;
  s := public.seg(o, 'direct'); assert (s->>'final', s->>'firm', s->>'pace', s->>'forecast') = ('897', '628', '60', '897') and (s->>'pct')::numeric = 70, 'directo: ' || s;
  s := public.seg(o, 'online_agency'); assert (s->>'final', s->>'firm', s->>'pace', s->>'forecast') = ('449', '180', '45', '450') and (s->>'pct')::numeric = 40, 'agencia: ' || s;
  s := o->'total';
  assert (s->>'final', s->>'firm', s->>'pace', s->>'forecast') = ('2542', '2004', '105', '2543'), 'total: ' || s;
  assert (s->>'firm_pct')::numeric = 64.65 and (s->>'forecast_pct')::numeric = 82.03 and (s->>'final_pct')::numeric = 82.00 and (o->>'available')::numeric = 3100, 'la ocupación';
  assert (s->>'adr')::numeric = 108.04 and (s->>'rooms_revenue')::numeric = 216515.00, 'el precio medio en firme';
  assert (o->>'plan')::numeric = 2542 and (o->>'ratio')::numeric = 100.04 and o->>'light' = 'green' and not (o->>'open')::boolean, 'frente al presupuesto';
  assert (select sum((x->>'nights')::numeric) from jsonb_array_elements(o->'arrivals') x) = 2004 and (select sum((x->>'pace')::numeric) from jsonb_array_elements(o->'arrivals') x) = 105, 'por día de llegada suma lo mismo';
  -- otros días: el 1 de julio ya está casi todo; seis meses antes, casi nada
  assert (erp.on_the_books(h, '2026-07-01', '2026-07-01')->'total'->>'firm')::numeric between 2005 and 2541, 'más cerca, más reservas';
  assert (erp.on_the_books(h, '2026-01-01', '2026-07-01')->'total'->>'firm')::numeric = 0, 'en enero no había nada de julio';
  k := erp.hotel_kpis(h, 2026, 7);
  assert public.kpi(k, 'books_occupancy') = 64.65 and public.kpi(k, 'forecast_occupancy') = 82.03 and public.kpi(k, 'cancel_rate') = 0, 'y en la ficha';
  assert public.kpi(k, 'avg_stay') = 5.16 and public.kpi(k, 'lead_time') = 65.9, 'estancia media y antelación (ADR 0118)';
  assert public.kpi(erp.sector_kpis(h, 2026, 6), 'books_occupancy') is not null, 'también por la ficha del sector';
end $$;

-- ---------- 3. Con la mitad de ritmo ----------
reset role;
begin;
-- la mitad de lo que entró en la última semana (30 noches directas y 22 de la agencia) entra una semana después. Para moverlas
-- justas, esas reservas se parten en noches sueltas
do $$ declare h uuid := public.e('H'); begin
  create temp table ritmo as select * from erp.stays where company_id = h and check_in between '2026-07-01' and '2026-07-31' and booked_on between '2026-06-08' and '2026-06-14';
  delete from erp.stays where id in (select id from ritmo);
  insert into erp.stays (company_id, code, segment, bundle_id, partner_id, check_in, check_out, price, tax_code, status, invoice_id, booked_on)
  select q.company_id, 'V-' || q.segment || q.pos, q.segment, q.bundle_id, q.partner_id, q.check_in, q.check_in + 1, q.price, q.tax_code, q.status, q.invoice_id,
         case when q.pos <= case q.segment when 'direct' then 30 else 22 end then date '2026-06-16' else q.booked_on end
  from (select r.*, row_number() over (partition by r.segment order by r.code, g) as pos from ritmo r cross join lateral generate_series(1, r.rooms * (r.check_out - r.check_in)) g) q;
end $$;
set local role authenticated;
do $$ declare o jsonb := erp.on_the_books(public.e('H'), '2026-06-15', '2026-07-01'); begin
  assert (public.seg(o, 'direct')->>'firm', public.seg(o, 'direct')->>'pace', public.seg(o, 'direct')->>'forecast') = ('598', '30', '854'), 'directo, con menos ritmo';
  assert (public.seg(o, 'online_agency')->>'firm', public.seg(o, 'online_agency')->>'pace', public.seg(o, 'online_agency')->>'forecast') = ('158', '23', '395'), 'agencia, con menos ritmo';
  assert o->'total'->>'forecast' = '2445' and (o->>'ratio')::numeric = 96.18 and o->>'light' = 'amber', 'la previsión baja y se pone en ámbar: ' || (o->'total');
end $$;
rollback;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 4. La operación ----------
do $$ declare h uuid := public.e('H'); x jsonb; v jsonb; c jsonb; p1 jsonb; p2 jsonb; v_who uuid; begin
  x := erp.forecast_to_operations(h, '2026-06-15', '2026-07-01');
  assert (x#>>'{kitchen,0,units}')::numeric = 2392 and (x#>>'{kitchen,0,cost}')::numeric = 15 and (x#>>'{kitchen,0,purchases}')::numeric = 35880.00, 'las compras de cocina: ' || (x->'kitchen');
  assert (x#>>'{housekeeping,hours}')::numeric = 1271.50 and (x#>>'{housekeeping,real_hours}')::numeric = 1344 and (x#>>'{housekeeping,real_rate}')::numeric = 1.89 and (x#>>'{housekeeping,diff}')::numeric = -72.50, 'pisos: ' || (x->'housekeeping');
  -- guardarla sin tocar el plan diario
  p1 := erp.daily_plan(h, '2026-07-10');
  perform erp.save_operation_forecast(jsonb_build_object('company_id', h, 'cut', '2026-06-15', 'month', '2026-07-01'));
  assert erp.daily_plan(h, '2026-07-10') = p1, 'el plan diario sigue saliendo del presupuesto';
  c := erp.capacity_balance(h, '2026-07-01');
  assert c->>'missing' = 'people' and (c#>>'{need,0,hours}')::numeric = 1271.50 and (c#>>'{need,0,units}')::numeric = 2543, 'la capacidad ya sabe las horas de pisos: ' || c;
  -- con la opción, los ingresos y los costes variables van con las 2.543 noches
  perform erp.save_operation_forecast(jsonb_build_object('company_id', h, 'cut', '2026-06-15', 'month', '2026-07-01', 'use_in_plan', true));
  p2 := erp.daily_plan(h, '2026-07-10');
  assert (select (y->>'plan')::numeric from jsonb_array_elements(p1->'rows') y where y->>'metric' = 'nights') = 2542 and (select (y->>'plan')::numeric from jsonb_array_elements(p2->'rows') y where y->>'metric' = 'nights') = 2543, 'el plan diario, con la previsión';
  assert (select sum((y->>'plan')::numeric) from jsonb_array_elements(p1->'rows') y where y->>'metric' = 'fixed') = (select sum((y->>'plan')::numeric) from jsonb_array_elements(p2->'rows') y where y->>'metric' = 'fixed'), 'los fijos no cambian';
  assert (erp.on_the_books(h, '2026-06-15', '2026-07-01')->>'plan')::numeric = 2542, 'la previsión se sigue comparando con el presupuesto';
  -- con una persona en el puesto de pisos, el balance de capacidad da la cuenta entera
  perform erp.save_employee(jsonb_build_object('company_id', h, 'name', 'Persona de pisos (ficticia)', 'hire_date', '2026-01-01', 'monthly_salary', 1500));
  perform erp.save_workforce_person(jsonb_build_object('company_id', h, 'employee_id', (select id from erp.employees where company_id = h), 'post', 'Pisos', 'hours_day', 8));
  c := erp.capacity_balance(h, '2026-07-01');
  assert (c->>'ready')::boolean and c->>'unit' = 'night' and (c#>>'{posts,0,norm,hours}')::numeric = 1271.50 and (c#>>'{posts,0,capacity}')::numeric = 31 * 8, 'el balance de capacidad: ' || c;
  assert erp.capacity_options(h, '2026-07-01') is not null, 'y sus opciones';
  perform erp.delete_operation_forecast(h, '2026-07-01');
  assert erp.daily_plan(h, '2026-07-10') = p1, 'quitarla deja el plan como estaba';
  assert public.huella(h) = (select t from public.ctx where k = 'antes'), 'ninguna previsión crea asientos';
end $$;

-- ---------- 5. Las anulaciones ----------
insert into public.ctx select 'resultado', null, sum(l.credit - l.debit) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id where j.company_id = public.e('H') and g.account_no ~ '^[67]' and j.posting_date between '2026-07-01' and '2026-07-31';
set statement_timeout = '8s';
do $$ declare v jsonb := erp.hotel_front_case(public.e('H')); begin assert (v->>'cancelled')::int = 7 and (v->>'till')::boolean, v::text; end $$;
set statement_timeout = 0;
do $$ declare h uuid := public.e('H'); k jsonb; o jsonb; r record; begin
  -- devueltas: 3 estancias, 24 noches
  select count(*) as n, sum(rooms * (check_out - check_in)) as nights, sum(deposit) as dep, sum(public.apunte(cancel_entry_id, '438')) as c438, sum(public.apunte(cancel_entry_id, '477')) as c477,
         sum(public.apunte(cancel_entry_id, '572')) as c572, sum(public.apunte(cancel_entry_id, '759')) as c759, sum(i.total_base) as rb, sum(i.total_tax) as rt into r
  from erp.stays s join erp.invoices i on i.id = s.cancel_invoice_id where s.company_id = h and s.cancellation = 'refunded';
  assert (r.n, r.nights, r.dep, r.c438, r.c477, r.c572, r.c759, r.rb, r.rt) = (3, 24, 1008.00, 1008.00, 70.56, -1078.56, 0, -1008.00, -70.56), 'devueltas: ' || r;
  -- retenidas: 2 estancias, 16 noches. La indemnización no lleva impuesto
  select count(*) as n, sum(rooms * (check_out - check_in)) as nights, sum(public.apunte(cancel_entry_id, '438')) as c438, sum(public.apunte(cancel_entry_id, '477')) as c477,
         sum(public.apunte(cancel_entry_id, '572')) as c572, sum(public.apunte(cancel_entry_id, '759')) as c759, sum(i.total_tax) as rt into r
  from erp.stays s join erp.invoices i on i.id = s.cancel_invoice_id where s.company_id = h and s.cancellation = 'retained';
  assert (r.n, r.nights, r.c438, r.c477, r.c572, r.c759, r.rt) = (2, 16, 672.00, 47.04, -47.04, -672.00, -47.04), 'retenidas: ' || r;
  -- las de la agencia: ni depósito ni asiento
  assert (select sum(rooms * (check_out - check_in)) from erp.stays where company_id = h and cancellation = 'free' and cancel_entry_id is null and cancel_invoice_id is null) = 30, 'las de la agencia no tocan la contabilidad';
  k := erp.hotel_kpis(h, 2026, 7);
  assert public.kpi(k, 'cancel_rate') = 2.68 and public.kpi(k, 'occupancy') = 82.00, 'la tasa: 70 ÷ (2.542 + 70)';
  assert erp.on_the_books(h, '2026-06-15', '2026-07-01')->'total'->>'firm' = '2004', 'lo que se sabía el 15-06 no cambia';
  o := erp.on_the_books(h, '2026-07-01', '2026-07-01')->'total';
  assert (o->>'firm')::numeric > (select sum(rooms * (check_out - check_in)) from erp.stays where company_id = h and status = 'invoiced' and check_in between '2026-07-01' and '2026-07-31' and booked_on < '2026-07-01'), 'y el 1 de julio, las que luego se anularon aún contaban';
  assert not exists (select 1 from erp.open_items(h, '2026-12-31') x join erp.business_partners p on p.id = x.partner_id where p.name like 'Clientes%' and x.pending <> 0), 'nadie debe ni se le debe nada';
  assert (select sum(erp.advance_pending(s.deposit_invoice_id)) from erp.stays s where s.company_id = h and s.status = 'cancelled' and s.deposit > 0) = 0, 'ni queda anticipo por descontar';
  assert (select sum(t.tax_amount) from erp.invoice_tax_lines t join erp.invoices i on i.id = t.invoice_id where i.company_id = h and (i.invoice_type = 'sale' or t.tax_code = 'IGIC7_ISP') and i.posting_date between '2026-07-01' and '2026-09-30')   -- v1.8.0: y el de las comisiones con inversión
       = (select sum(l.credit - l.debit) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id where j.company_id = h and g.account_no like '477%' and j.posting_date between '2026-07-01' and '2026-09-30' and not exists (select 1 from erp.tax_settlements z where z.entry_id = j.id)), 'el libro de facturas y la 477 del trimestre cuadran';
  assert (select sum(l.debit - l.credit) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id where j.company_id = h and g.account_no like '477%' and j.posting_date <= '2026-09-30') = 0, 'y el trimestre liquidado sigue a cero';
  assert (select sum(l.credit - l.debit) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id where j.company_id = h and g.account_no ~ '^[67]' and j.posting_date between '2026-07-01' and '2026-07-31')
       = (select c.n from public.ctx c where c.k = 'resultado') + 672 - 50 - 5, 'el resultado de julio: +672 de indemnización, −50 de caja y −5 de comisión';
  assert (erp.departmental_pl(h, 2026, 7)->'totals'->>'unassigned')::numeric = 0, 'cada cuenta nueva, en su departamento';
  assert public.falla(format('select erp.hotel_front_case(%L)', h), 'already in this company'), 'el paso se da una vez';
end $$;

reset role;   -- entry_is_manual es interna
do $$ declare h uuid := public.e('H'); begin
  assert not exists (select 1 from erp.stays s where s.company_id = h and s.cancel_entry_id is not null and erp.entry_is_manual(s.cancel_entry_id)) and not exists (select 1 from erp.daily_closes d, unnest(d.entry_ids) x where d.company_id = h and erp.entry_is_manual(x)), 'no son asientos manuales';
end $$;
set role authenticated;

-- ---------- 6. El cierre del día ----------
do $$ declare h uuid := public.e('H'); x jsonb; v_n int; begin
  x := erp.daily_close(h, '2026-07-15');
  assert x#>>'{stays,light}' = 'green' and x#>>'{stays,nights}' = '83' and x#>>'{stays,posted}' = '83' and (x#>>'{stays,amount}') = (x#>>'{stays,posted_amount}'), 'estancias: ' || (x->'stays');
  assert (x#>>'{till,base}', x#>>'{till,tax}', x#>>'{till,total}', x#>>'{till,counted}', x#>>'{till,card}', x#>>'{till,difference}', x#>>'{till,account}', x#>>'{till,light}') = ('620.00', '43.40', '663.40', '213.40', '400.00', '-50.00', '678', 'red'), 'caja: ' || (x->'till');
  assert (x#>>'{bank,date}', x#>>'{bank,card}', x#>>'{bank,fee}', x#>>'{bank,expected}', x#>>'{bank,received}', x#>>'{bank,light}') = ('2026-07-14', '1250.00', '5.00', '1245.00', '1245.00', 'green'), 'banco: ' || (x->'bank');
  assert x->>'light' = 'red', 'manda el peor';
  x := erp.daily_close(h, '2026-07-16');
  assert x#>>'{till,light}' = 'green' and x#>>'{bank,light}' = 'none' and (x#>>'{bank,expected}')::numeric = 400 and x->>'light' = 'green', 'el 16: falta escribir lo que entró en el banco, y se dice';
  -- escribir lo del banco no crea asientos; si no coincide, rojo
  select count(*) into v_n from erp.journal_entries where company_id = h;
  x := erp.save_daily_close(jsonb_build_object('company_id', h, 'date', '2026-07-16', 'bank_received', 390, 'note', 'Faltan 10: se reclama al banco'));
  assert x#>>'{bank,light}' = 'red' and (x#>>'{bank,difference}')::numeric = -10 and x->>'entry_no' is null and (select count(*) from erp.journal_entries where company_id = h) = v_n, 'sin asiento';
  -- volver a contar: aparece el billete y se corrige solo la diferencia
  x := erp.save_daily_close(jsonb_build_object('company_id', h, 'date', '2026-07-15', 'cash_counted', 263.40));
  assert x#>>'{till,light}' = 'green' and (select public.apunte(d.entry_ids[2], '570') = 50 and public.apunte(d.entry_ids[2], '678') = -50 and array_length(d.entry_ids, 1) = 2 from erp.daily_closes d where d.company_id = h and d.close_date = '2026-07-15'), 'el billete aparece';
  x := erp.save_daily_close(jsonb_build_object('company_id', h, 'date', '2026-07-15', 'cash_counted', 270));
  assert (x#>>'{till,difference}')::numeric = 6.60 and x#>>'{till,account}' = '778', 'si sobra, a la 778';
  assert erp.save_daily_close(jsonb_build_object('company_id', h, 'date', '2026-07-15', 'cash_counted', 270))->>'entry_no' is null, 'guardar lo mismo no hace nada';
end $$;
-- en un supermercado: las estancias no se miran; la caja del 19 de enero cuadra y la del 20 no
insert into public.ctx select 'S', (erp.create_case_company('tajinaste_rojo', 'until_closing')->>'company_id')::uuid;
do $$ declare s uuid := public.e('S'); x jsonb; v numeric; begin
  x := erp.daily_close(s, '2026-01-19');
  assert x#>>'{stays,light}' = 'none' and x#>>'{till,light}' = 'green' and (x#>>'{till,collected}')::numeric = (x#>>'{till,total}')::numeric, 'la caja cuadra: ' || x;
  v := (x#>>'{bank,expected}')::numeric;
  assert v = (select card - card_fee from erp.daily_sales where company_id = s and sale_date < '2026-01-19' order by sale_date desc limit 1), 'y se sabe lo que tiene que entrar en el banco';
  assert erp.save_daily_close(jsonb_build_object('company_id', s, 'date', '2026-01-19', 'bank_received', v))->>'light' = 'green', 'el día entero cuadra';
  x := erp.daily_close(s, '2026-01-20');
  assert x#>>'{till,light}' = 'red' and (x#>>'{till,difference}')::numeric = -10, 'faltan 10 euros';
  assert (erp.on_the_books(s, '2025-12-15', '2026-01-01')->'total'->>'firm')::numeric = 0, 'sin estancias, un libro vacío';
  assert erp.daily_close(s, '2026-01-19')->>'case' is null, 'y no ofrece el paso del hotel';
  assert erp.daily_close(public.e('H'))->>'date' = '2026-07-15' and erp.booking_screen(public.e('H'))->>'cut' = '2026-06-15', 'sin fecha, el 15 de julio y su corte del 15 de junio';
end $$;

-- ---------- 7. Errores ----------
do $$ declare h uuid := public.e('H'); s uuid; j jsonb; begin
  select id into s from erp.stays where company_id = h and status = 'invoiced' limit 1;
  assert public.falla(format('select erp.stay_cancel(%L, %L)', s, '2026-07-01'), 'already invoiced'), 'una facturada no se anula';
  select id into s from erp.stays where company_id = h and status = 'cancelled' limit 1;
  assert public.falla(format('select erp.stay_cancel(%L, %L)', s, '2026-07-01'), 'already cancelled'), 'ni dos veces';
  select id into s from erp.stays where company_id = h and status = 'no_show' limit 1;
  assert public.falla(format('select erp.stay_cancel(%L, %L)', s, '2026-01-05'), 'already a no-show'), 'ni un no-show';
  select id into s from erp.stays where company_id = h and code = 'DIR-2701-1';
  assert public.falla(format('select erp.stay_cancel(%L, %L)', s, '2026-12-01'), 'earlier than the booking'), 'antes de reservar';
  assert public.falla(format('select erp.stay_cancel(%L, %L)', s, '2027-01-02'), 'it is a no-show'), 'después de llegar es un no-show';
  j := erp.stay_cancel_preview(s, '2026-12-24');
  assert j->>'cancellation' = 'refunded' and (j->>'days_left')::int = 8 and (j->>'refund')::numeric = 26750.00, 'con 8 días, se devuelve';
  j := erp.stay_cancel_preview(s, '2026-12-25');
  assert j->>'cancellation' = 'retained' and (j->>'days_left')::int = 7 and (j->>'retained')::numeric = 25000.00 and (j->>'refund')::numeric = 1750.00, 'con 7 justos, se retiene';
  perform erp.save_stay_policy(jsonb_build_object('company_id', h, 'refund_days', 3));
  assert erp.stay_cancel_preview(s, '2026-12-25')->>'cancellation' = 'refunded', 'el plazo es de cada empresa';
  perform erp.save_stay_policy(jsonb_build_object('company_id', h, 'refund_days', 7));
  assert public.falla(format('select erp.stay_cancel(%L, %L)', s, '2026-12-25'), 'already settled'), 'en un trimestre liquidado no se toca el IGIC';
  assert (select status from erp.stays where id = s) = 'reserved', 'y la reserva sigue';
  assert public.falla(format('select erp.on_the_books(%L, %L, %L)', h, '2026-07-02', '2026-07-01'), 'before the first arrivals'), 'una fecha de corte posterior a la llegada';
  assert public.falla(format('select erp.on_the_books(%L, null, %L)', h, '2026-07-01'), 'Choose the cut-off date'), 'sin fecha';
  assert public.falla(format('select erp.save_operation_forecast(%L)', jsonb_build_object('company_id', h, 'cut', '2026-12-15', 'month', '2027-06-01')), 'no bookings'), 'un mes sin reservas';
  assert public.falla(format('select erp.save_booking_curve(%L)', jsonb_build_object('company_id', h, 'days_before', 16, 'segments', '[{"segment": "direct", "pct": 0}]'::jsonb)), 'more than 0 to 100'), 'proporción cero';
  assert public.falla(format('select erp.save_daily_close(%L)', jsonb_build_object('company_id', h, 'date', '2027-01-05', 'cash_counted', 5)), 'no sales on'), 'un día sin caja';
  assert public.falla(format('select erp.save_daily_close(%L)', jsonb_build_object('company_id', h, 'date', '2026-07-15', 'card', 9999)), 'cannot be more than'), 'más tarjeta que ventas';
  assert public.falla(format('select erp.save_daily_close(%L)', jsonb_build_object('company_id', h, 'date', '2026-07-15', 'bank_received', -1)), 'cannot be negative'), 'negativo';
  assert public.falla(format('select erp.save_stay(%L)', jsonb_build_object('company_id', h, 'check_in', '2026-12-20', 'check_out', '2026-12-22', 'price', 100, 'bundle', 'AD', 'booked_on', '2026-12-21',
    'partner_id', (select partner_id from erp.stays where id = s))), 'cannot be after check-in'), 'reservar después de llegar';
  perform erp.create_fiscal_year(h, 2027);
  j := erp.save_stay(jsonb_build_object('company_id', h, 'code', 'NUEVA', 'check_in', '2027-02-10', 'check_out', '2027-02-12', 'price', 100, 'bundle', 'AD', 'booked_on', '2027-01-04', 'deposit', 60, 'deposit_date', '2027-01-04',
    'partner_id', (select partner_id from erp.stays where id = s)));
  j := erp.stay_cancel((j->>'id')::uuid, '2027-01-10');
  assert (j->>'refund')::numeric = 64.20 and j->>'invoice_no' = 'R-2027-0001', 'y una reserva de verdad, de principio a fin: ' || j;
end $$;

-- ---------- 8. Permisos ----------
insert into public.ctx select 'E', id from erp.stays where company_id = public.e('H') and code = 'DIR-2701-1';
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false) \gset
do $$ declare h uuid := public.e('H'); t text; n int; begin
  foreach t in array array['booking_curves', 'stay_policies', 'operation_forecasts', 'daily_closes', 'stays'] loop
    execute format('select count(*) from erp.%I', t) into n;
    assert n = 0, 'otra persona no ve ' || t;
    assert not has_table_privilege('authenticated', 'erp.' || t, 'insert, update, delete') and not has_table_privilege('anon', 'erp.' || t, 'select'), 'solo se escribe con funciones: ' || t;
  end loop;
  assert public.falla(format('select erp.on_the_books(%L, %L, %L)', h, '2026-06-15', '2026-07-01'), 'no permission') and public.falla(format('select erp.booking_screen(%L, %L, %L)', h, '2026-06-15', '2026-07-01'), 'no permission')
     and public.falla(format('select erp.forecast_to_operations(%L, %L, %L)', h, '2026-06-15', '2026-07-01'), 'no permission') and public.falla(format('select erp.daily_close(%L, %L)', h, '2026-07-15'), 'no permission')
     and public.falla(format('select erp.stay_cancel_preview(%L, %L)', public.e('E'), '2026-12-25'), 'Unknown stay'), 'ni lee nada';
  assert public.falla(format('select erp.stay_cancel(%L, %L)', public.e('E'), '2026-12-25'), 'No permission') and public.falla(format('select erp.save_operation_forecast(%L)', jsonb_build_object('company_id', h, 'cut', '2026-06-15', 'month', '2026-07-01')), 'No permission')
     and public.falla(format('select erp.save_daily_close(%L)', jsonb_build_object('company_id', h, 'date', '2026-07-15', 'bank_received', 1)), 'No permission') and public.falla(format('select erp.save_booking_curve(%L)', jsonb_build_object('company_id', h)), 'No permission')
     and public.falla(format('select erp.save_stay_policy(%L)', jsonb_build_object('company_id', h, 'refund_days', 1)), 'No permission') and public.falla(format('select erp.hotel_front_case(%L)', h), 'No permission')
     and public.falla(format('select erp.delete_operation_forecast(%L, %L)', h, '2026-07-01'), 'No permission'), 'ni cambia nada';
  assert not has_function_privilege('authenticated', 'erp.hotel_case_bookings(uuid)', 'execute') and not has_function_privilege('authenticated', 'erp.stay_policy_of(uuid)', 'execute') and not has_function_privilege('authenticated', 'erp.plan_nights(uuid, int, int)', 'execute'), 'las internas, cerradas';
  assert not has_function_privilege('anon', 'erp.stay_cancel(uuid, date)', 'execute') and not has_function_privilege('anon', 'erp.on_the_books(uuid, date, date)', 'execute'), 'sin sesión, nada';
end $$;

-- ---------- 9. El hotel se puede borrar entero, con sus anticipos descontados, sus anulaciones y sus cierres ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
do $$ declare h uuid := public.e('H'); left_ int; begin
  for i in 1..10 loop left_ := erp.delete_company_step(h); exit when left_ = 0; end loop;
  assert left_ = 0 and not exists (select 1 from erp.companies where id = h), 'el hotel no se borra';
end $$;
reset role;
do $$ declare h uuid := public.e('H'); begin
  assert not exists (select 1 from erp.stays where company_id = h) and not exists (select 1 from erp.daily_closes where company_id = h)
     and not exists (select 1 from erp.invoices where company_id = h), 'quedan restos del hotel';
end $$;

\echo 'FASE 127 OK'
