-- =====================================================================
-- 0143 · v1.7.0 · HOTEL II-b: RESERVAS FUTURAS, PREVISIÓN, ANULACIONES Y CIERRE DEL DÍA (ADR 0118)
-- ---------------------------------------------------------------------
-- Diseño «Hotel II-b» (25-12-2026). Todos los criterios, pendientes de validar por Diosvely.
--   · LA FECHA DE LA RESERVA Y LA DE ANULACIÓN (erp.stays.booked_on, cancelled_on): con ellas se sabe qué había en el libro
--     de reservas en cualquier día del pasado.
--   · RESERVAS EN FIRME (erp.on_the_books): noches reservadas antes de la fecha y no anuladas, por segmento y día de llegada; el
--     ritmo de los últimos 7 días, y la previsión: en firme ÷ proporción que suele estar ya reservada (erp.booking_curves).
--   · ANULAR (erp.stay_cancel, erp.stay_cancel_preview): con tiempo se devuelve el depósito y se rectifica su impuesto; tarde, se
--     retiene como indemnización (759, sin impuesto) y se rectifica el impuesto del anticipo. El plazo es de la empresa
--     (erp.stay_policies).
--   · LLEVAR A LA OPERACIÓN (erp.forecast_to_operations, erp.save_operation_forecast): compras de cocina, horas de pisos y, si se
--     quiere, el plan diario y el balance de capacidad.
--   · EL CIERRE DEL DÍA (erp.daily_close, erp.save_daily_close): tres cuadres: las estancias, la caja y lo que entra en el banco.
--   · LA FICHA DEL HOTEL: estancia media, antelación, anulaciones, ocupación en firme y ocupación prevista.
-- Ninguna previsión crea asientos. Solo los crean una anulación con depósito y la corrección de la caja al cerrar el día.
-- Pruebas: fase 127. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
alter table erp.stays add column if not exists booked_on date;
alter table erp.stays add column if not exists cancelled_on date;
alter table erp.stays add column if not exists cancellation text check (cancellation in ('refunded', 'retained', 'free'));
alter table erp.stays add column if not exists cancel_entry_id uuid references erp.journal_entries (id) on delete cascade;
alter table erp.stays add column if not exists cancel_invoice_id uuid references erp.invoices (id) on delete cascade;
comment on column erp.stays.booked_on is 'Day the booking was made (on-the-books reports look at it)';
comment on column erp.stays.cancelled_on is 'Day the booking was cancelled';
comment on column erp.stays.cancellation is 'What happened to the deposit: refunded, retained or free (there was no deposit)';
create index if not exists stays_cancel_entry_idx on erp.stays (cancel_entry_id);
create index if not exists stays_cancel_invoice_idx on erp.stays (cancel_invoice_id);

-- Qué parte de lo que acabará viniendo suele estar ya reservada a tantos días de la llegada
create table if not exists erp.booking_curves (
  company_id   uuid not null references erp.companies (id) on delete cascade,
  segment      text not null check (segment in ('tour_operator', 'direct', 'online_agency', 'other')),
  days_before  int not null check (days_before between 0 and 730),
  pct          numeric(6, 2) not null check (pct > 0 and pct <= 100),
  primary key (company_id, segment, days_before)
);
comment on table erp.booking_curves is 'Share of the final nights usually booked so many days before the month starts, by segment';

-- Las condiciones de anulación son de cada empresa
create table if not exists erp.stay_policies (
  company_id   uuid primary key references erp.companies (id) on delete cascade,
  refund_days  int not null default 7 check (refund_days between 0 and 365),
  deposit_pct  numeric(5, 2) not null default 30 check (deposit_pct >= 0 and deposit_pct < 100)
);
comment on table erp.stay_policies is 'Cancellation terms: the deposit is refunded with more than refund_days left';

-- La previsión que se llevó a la operación
create table if not exists erp.operation_forecasts (
  company_id   uuid not null references erp.companies (id) on delete cascade,
  month        date not null check (extract(day from month) = 1),
  cut_date     date not null,
  nights       numeric(12, 2) not null check (nights >= 0),
  plan_nights  numeric(12, 2) check (plan_nights > 0),
  segments     jsonb not null default '[]',
  use_in_plan  boolean not null default false,      -- el plan diario sale de la previsión y no del presupuesto
  created_by   uuid default auth.uid(),
  created_at   timestamptz not null default now(),
  primary key (company_id, month)
);
comment on table erp.operation_forecasts is 'Occupancy forecast handed over to operations (management, no entries)';
create index if not exists operation_forecasts_user_idx on erp.operation_forecasts (created_by);

-- El cierre de cada día: lo que entró en el banco y las correcciones de la caja
create table if not exists erp.daily_closes (
  company_id     uuid not null references erp.companies (id) on delete cascade,
  close_date     date not null,
  bank_received  numeric(15, 2) check (bank_received >= 0),
  note           text check (length(note) <= 200),
  entry_ids      uuid[] not null default '{}',
  created_by     uuid default auth.uid(),
  created_at     timestamptz not null default now(),
  primary key (company_id, close_date)
);
comment on table erp.daily_closes is 'End-of-day close: card money received by the bank and corrections of the till';
create index if not exists daily_closes_user_idx on erp.daily_closes (created_by);

do $$ declare t text; begin
  foreach t in array array['booking_curves', 'stay_policies', 'operation_forecasts', 'daily_closes'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- Las reservas que ya existían: la fecha del depósito o el día en que se apuntaron. Las del caso las pone erp.hotel_case_bookings
update erp.stays s set booked_on = least(coalesce(s.deposit_date, s.created_at::date), s.check_in)
from erp.companies c where c.id = s.company_id and s.booked_on is null and c.case_key is distinct from 'cardon_azul';

-- ---------------------------------------------------------------------
-- 2) La reserva guarda su fecha
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION erp.save_stay(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_in date := nullif(btrim(p->>'check_in'), '')::date;
  v_out date := nullif(btrim(p->>'check_out'), '')::date;
  v_rooms int := coalesce(nullif(btrim(p->>'rooms'), '')::int, 1);
  v_price numeric := round(nullif(btrim(p->>'price'), '')::numeric, 2);
  v_dep numeric := round(coalesce(nullif(btrim(p->>'deposit'), '')::numeric, 0), 2);
  v_dep_date date := nullif(btrim(p->>'deposit_date'), '')::date;
  v_seg text := coalesce(nullif(btrim(p->>'segment'), ''), 'direct');
  v_code text := nullif(btrim(p->>'code'), '');
  v_booked date := nullif(btrim(p->>'booked_on'), '')::date;   -- v1.7.0: el día en que se hizo la reserva
  v_tax text := upper(nullif(btrim(p->>'tax_code'), ''));
  v_bundle erp.bundles; v_partner erp.business_partners; v_fy erp.fiscal_years; v_tt text;
  v_entry uuid; v_id uuid; v_no int; v_dep_inv uuid; v_dep_total numeric := v_dep; v_dep_acc uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register stays in this company'; end if;
  if v_in is null or v_out is null then raise exception 'Write the check-in and check-out dates'; end if;
  if v_out <= v_in then raise exception 'Check-out must be after check-in (at least one night)'; end if;
  if v_rooms <= 0 then raise exception 'The stay needs at least one room'; end if;
  if v_price is null or v_price <= 0 then raise exception 'Write the price per room and night (without tax)'; end if;
  if v_seg not in ('tour_operator', 'direct', 'online_agency', 'other') then raise exception 'Invalid segment: %', v_seg; end if;
  select * into v_bundle from erp.bundles where company_id = v_company
    and (code = upper(btrim(p->>'bundle')) or id::text = btrim(p->>'bundle'));
  if v_bundle.id is null then raise exception 'Choose the board of the stay (a bundle)'; end if;
  select * into v_partner from erp.business_partners where id = nullif(p->>'partner_id', '')::uuid and company_id = v_company;
  if v_partner.id is null or v_partner.partner_type not in ('customer', 'both') then raise exception 'Choose the customer of the stay'; end if;
  select case when tax_territory = 'canary_islands' then 'IGIC' else 'VAT' end into v_tt from erp.companies where id = v_company;
  v_tax := coalesce(v_tax, case v_tt when 'IGIC' then 'IGIC7' else 'IVA10' end);
  if not exists (select 1 from erp.tax_codes t where t.code = v_tax and t.tax_type = v_tt) then raise exception 'Choose a % rate', v_tt; end if;
  if v_dep < 0 then raise exception 'The deposit cannot be negative'; end if;
  if v_dep >= v_rooms * (v_out - v_in) * v_price then raise exception 'The deposit must be less than the stay'; end if;
  if v_dep_date is not null and v_dep_date > v_in then raise exception 'The deposit is collected before check-in'; end if;
  v_booked := coalesce(v_booked, least(v_dep_date, current_date, v_in));
  if v_booked > v_in then raise exception 'The booking date cannot be after check-in'; end if;
  if v_booked > v_dep_date then raise exception 'The booking date cannot be after the deposit'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || v_company));
  if v_code is null then
    select 'E-' || lpad((count(*) + 1)::text, 4, '0') into v_code from erp.stays where company_id = v_company;
  end if;
  if exists (select 1 from erp.stays where company_id = v_company and code = v_code) then raise exception 'Stay % already exists', v_code; end if;
  if v_dep > 0 and v_dep_date is not null then
    -- 0133 · AF-138: el cobro anticipado devenga el IGIC (como en el ADR 0069): factura de anticipo, 438 + 477, y su cobro
    v_fy := erp.open_year_of(v_company, v_dep_date);
    v_dep_acc := erp.adjust_account(v_company, '438', 'Anticipos de clientes');
    select x.invoice_id, x.entry_no into v_dep_inv, v_no from erp.post_invoice(jsonb_build_object('company_id', v_company, 'invoice_type', 'sale',
      'document_kind', 'invoice', 'is_advance', true, 'partner_id', v_partner.id, 'invoice_date', v_dep_date,
      'description', 'Depósito de la reserva ' || v_code || ' · ' || v_partner.name,
      'lines', jsonb_build_array(jsonb_build_object('account_no',
        (select g.account_no from erp.gl_accounts g where g.id = v_dep_acc),
        'amount', v_dep, 'tax_code', v_tax, 'description', 'Depósito de la reserva (anticipo)')))) x;
    select iv.entry_id, iv.total_amount into v_entry, v_dep_total from erp.invoices iv where iv.id = v_dep_inv;
    perform erp.post_payment(jsonb_build_object('company_id', v_company, 'payment_type', 'collection', 'partner_id', v_partner.id,
      'payment_date', v_dep_date, 'cash_account_no', erp.bank_account_of(v_company, p->>'bank_account_no'),
      'applications', jsonb_build_array(jsonb_build_object('invoice_id', v_dep_inv, 'amount', v_dep_total))));
  end if;
  insert into erp.stays (company_id, code, segment, bundle_id, partner_id, check_in, check_out, rooms, price, tax_code, deposit,
                         deposit_date, deposit_entry_id, deposit_invoice_id, note, booked_on)
  values (v_company, v_code, v_seg, v_bundle.id, v_partner.id, v_in, v_out, v_rooms, v_price, v_tax, v_dep, v_dep_date, v_entry, v_dep_inv,
          nullif(btrim(p->>'note'), ''), v_booked)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'code', v_code, 'nights', v_rooms * (v_out - v_in), 'amount', v_rooms * (v_out - v_in) * v_price,
    'deposit', v_dep, 'deposit_collected', case when v_dep_inv is null then 0 else v_dep_total end, 'entry_no', v_no);
end $function$;

-- ---------------------------------------------------------------------
-- 3) Reservas en firme, ritmo y previsión
-- ---------------------------------------------------------------------
-- La proporción que se aplica: la del día más cercano de la curva. Sin curva no hay previsión: vale lo que está en firme
create or replace function erp.booking_curve_at(p_company uuid, p_segment text, p_days int)
returns table (pct numeric, days_before int) language sql stable security definer set search_path = erp, public as $$
  select c.pct, c.days_before from erp.booking_curves c where c.company_id = p_company and c.segment = p_segment
  order by abs(c.days_before - p_days), c.days_before desc limit 1;
$$;

create or replace function erp.booking_forecast(p_firm numeric, p_pct numeric)
returns numeric language sql immutable set search_path = erp, public as $$ select round(p_firm * 100 / coalesce(nullif(p_pct, 0), 100), 0) $$;

-- Lo que había en el libro de reservas al empezar el día p_cut. Una noche anulada cuenta hasta el día antes de anularse
create or replace function erp.on_the_books(p_company uuid, p_cut date, p_month date)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare f date := date_trunc('month', p_month)::date; t date; v_days int; v_av numeric; v_plan numeric; v_seg jsonb; v_tot jsonb; v_days_j jsonb; v_open boolean; v_fc numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_cut is null or p_month is null then raise exception 'Choose the cut-off date and the month'; end if;
  if p_cut > f then raise exception 'The cut-off date goes before the first arrivals of the month (%)', to_char(f, 'DD/MM/YYYY'); end if;
  t := (f + interval '1 month')::date - 1; v_days := f - p_cut;
  select coalesce(b.available_nights, b.rooms * (t - f + 1)) into v_av from erp.business_facts b where b.company_id = p_company and b.year = extract(year from f) and b.month = extract(month from f);
  -- sin la ficha de ese mes, las habitaciones de la última que haya
  if v_av is null then select b.rooms * (t - f + 1) into v_av from erp.business_facts b where b.company_id = p_company and b.rooms > 0 order by b.year desc, b.month desc limit 1; end if;
  v_plan := erp.plan_nights(p_company, extract(year from f)::int, extract(month from f)::int);
  with s as (
    select y.segment, y.check_in, y.price, y.rooms * erp.stay_nights_in(y.check_in, y.check_out, f, t) as n, y.status, y.booked_on, y.cancelled_on, y.bundle_id,
           coalesce(y.booked_on, y.check_in) < p_cut and (y.cancelled_on is null or y.cancelled_on >= p_cut) as firm,
           coalesce(y.booked_on, y.check_in) between p_cut - 7 and p_cut - 1 and (y.cancelled_on is null or y.cancelled_on >= p_cut) as pace
    from erp.stays y where y.company_id = p_company and y.status <> 'no_show' and y.check_in <= t and y.check_out > f),
  sh as (select b.id, coalesce(sum(y.standalone_price) filter (where q.role = 'rooms') / nullif(sum(y.standalone_price), 0), 1) as share
         from erp.bundles b join erp.bundle_parts y on y.bundle_id = b.id left join erp.account_departments ad on ad.company_id = p_company and ad.gl_account_id = y.account_id
         left join erp.departments q on q.id = ad.department_id where b.company_id = p_company group by b.id),
  g as (select s.segment, coalesce(sum(s.n) filter (where s.status <> 'cancelled'), 0) as final, coalesce(sum(s.n) filter (where s.firm), 0) as firm, coalesce(sum(s.n) filter (where s.pace), 0) as pace,
               coalesce(sum(s.n * s.price * coalesce(sh.share, 1)) filter (where s.firm), 0) as rooms_revenue, coalesce(sum(s.n * s.price) filter (where s.firm), 0) as revenue
        from s left join sh on sh.id = s.bundle_id group by s.segment),
  x as (select g.*, c.pct, c.days_before, erp.booking_forecast(g.firm, c.pct) as forecast from g left join lateral erp.booking_curve_at(p_company, g.segment, v_days) c on true),
  d as (select s.check_in, s.segment, sum(s.n) as n, sum(s.n) filter (where s.pace) as pace from s where s.firm and s.n > 0 group by 1, 2),
  a as (select greatest(d.check_in, f) as day, sum(d.n) as n, coalesce(sum(d.pace), 0) as pace, jsonb_object_agg(d.segment, d.n) as segs from d group by 1)
  select (select jsonb_agg(jsonb_build_object('segment', x.segment, 'final', x.final, 'firm', x.firm, 'pace', x.pace, 'pct', x.pct, 'curve_days', x.days_before, 'forecast', x.forecast,
            'share', round(100 * x.firm / nullif(x.final, 0), 2)) order by array_position(array['tour_operator', 'direct', 'online_agency', 'other'], x.segment)) from x),
         (select jsonb_build_object('final', coalesce(sum(x.final), 0), 'firm', coalesce(sum(x.firm), 0), 'pace', coalesce(sum(x.pace), 0), 'forecast', coalesce(sum(x.forecast), 0),
            'rooms_revenue', round(coalesce(sum(x.rooms_revenue), 0), 2), 'revenue', round(coalesce(sum(x.revenue), 0), 2), 'adr', round(sum(x.rooms_revenue) / nullif(sum(x.firm), 0), 2)) from x),
         (select jsonb_agg(jsonb_build_object('day', a.day, 'nights', a.n, 'pace', a.pace, 'segments', a.segs) order by a.day) from a),
         (select coalesce(bool_or(s.status in ('reserved', 'in_house')), true) from s)
    into v_seg, v_tot, v_days_j, v_open;
  v_fc := (v_tot->>'forecast')::numeric;
  return jsonb_build_object('cut', p_cut, 'month', f, 'month_end', t, 'days_before', v_days, 'available', v_av, 'segments', coalesce(v_seg, '[]'), 'arrivals', coalesce(v_days_j, '[]'), 'open', v_open,
    'total', v_tot || jsonb_build_object('firm_pct', round(100 * (v_tot->>'firm')::numeric / nullif(v_av, 0), 2), 'pace_pct', round(100 * (v_tot->>'pace')::numeric / nullif(v_av, 0), 2),
      'forecast_pct', round(100 * v_fc / nullif(v_av, 0), 2), 'final_pct', round(100 * (v_tot->>'final')::numeric / nullif(v_av, 0), 2)),
    'plan', v_plan, 'ratio', round(100 * v_fc / nullif(v_plan, 0), 2), 'light', erp.flash_light('up', round(100 * v_fc / nullif(v_plan, 0), 2)),
    'no_curve', (select coalesce(jsonb_agg(y->>'segment'), '[]') from jsonb_array_elements(coalesce(v_seg, '[]')) y where y->>'pct' is null));
end $$;

-- Las noches del presupuesto del mes: ingresos por habitaciones ÷ precio medio previsto
create or replace function erp.plan_nights(p_company uuid, p_year int, p_month int)
returns numeric language sql stable security definer set search_path = erp, public as $$
  select round(sum(l.amount) / nullif(erp.budget_at(b.assumptions->'adr', p_month), 0), 0)
  from erp.budget_models b join erp.budget_model_lines l on l.model_id = b.id
  where b.company_id = p_company and b.year = p_year and b.engine = 'hotel' and l.month = p_month and l.section = 'income' and l.concept = 'rooms' group by b.id, b.assumptions;
$$;

-- La pantalla: el informe, las proporciones, las condiciones y lo que ya se llevó a la operación
-- Sin mes, el de la fecha con la que abre «Hoy»; sin fecha de corte, el día 15 del mes anterior
create or replace function erp.booking_screen(p_company uuid, p_cut date default null, p_month date default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare f date;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  f := date_trunc('month', coalesce(p_month, erp.flash_default_date(p_company)))::date; p_month := f; p_cut := coalesce(p_cut, (f - interval '1 month')::date + 14);
  return erp.on_the_books(p_company, p_cut, p_month) || jsonb_build_object(
    'operations', erp.forecast_to_operations(p_company, p_cut, p_month), 'policy', erp.stay_policy_of(p_company),
    'curves', (select coalesce(jsonb_agg(jsonb_build_object('segment', c.segment, 'days_before', c.days_before, 'pct', c.pct) order by c.segment, c.days_before desc), '[]') from erp.booking_curves c where c.company_id = p_company),
    'saved', (select jsonb_build_object('cut', o.cut_date, 'nights', o.nights, 'use_in_plan', o.use_in_plan) from erp.operation_forecasts o where o.company_id = p_company and o.month = f),
    'cancelled', (select jsonb_build_object('nights', coalesce(sum(q.n) filter (where q.status = 'cancelled'), 0), 'rate', coalesce(round(100.0 * sum(q.n) filter (where q.status = 'cancelled') / nullif(sum(q.n), 0), 2), 0))
      from (select s.status, s.rooms * erp.stay_nights_in(s.check_in, s.check_out, f, (f + interval '1 month')::date - 1) as n from erp.stays s where s.company_id = p_company and s.status <> 'no_show') q),
    'case', erp.hotel_front_state(p_company));
end $$;

create or replace function erp.save_booking_curve(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_company uuid := (p->>'company_id')::uuid; v_days int := nullif(btrim(p->>'days_before'), '')::int; x record; n int := 0;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to change the booking proportions of this company'; end if;
  if v_days is null or v_days not between 0 and 730 then raise exception 'Write how many days before the month (from 0 to 730)'; end if;
  if jsonb_typeof(p->'segments') is distinct from 'array' or jsonb_array_length(p->'segments') = 0 then raise exception 'Write the proportion of each segment'; end if;
  for x in select y->>'segment' as segment, round(nullif(btrim(y->>'pct'), '')::numeric, 2) as pct from jsonb_array_elements(p->'segments') y loop
    if x.segment is null or x.segment not in ('tour_operator', 'direct', 'online_agency', 'other') then raise exception 'Invalid segment: %', x.segment; end if;
    if x.pct is null or x.pct <= 0 or x.pct > 100 then raise exception 'The proportion goes from more than 0 to 100'; end if;
    insert into erp.booking_curves (company_id, segment, days_before, pct) values (v_company, x.segment, v_days, x.pct)
    on conflict (company_id, segment, days_before) do update set pct = excluded.pct;
    n := n + 1;
  end loop;
  return jsonb_build_object('saved', n);
end $$;

-- ---------------------------------------------------------------------
-- 4) Anular una reserva
-- ---------------------------------------------------------------------
create or replace function erp.stay_policy_of(p_company uuid)
returns jsonb language sql stable security definer set search_path = erp, public as $$
  select jsonb_build_object('refund_days', coalesce(max(y.refund_days), 7), 'deposit_pct', coalesce(max(y.deposit_pct), 30)) from erp.stay_policies y where y.company_id = p_company;
$$;

create or replace function erp.save_stay_policy(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_company uuid := (p->>'company_id')::uuid; v_days int := nullif(btrim(p->>'refund_days'), '')::int; v_pct numeric := round(coalesce(nullif(btrim(p->>'deposit_pct'), '')::numeric, 30), 2);
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to change the cancellation terms of this company'; end if;
  if v_days is null or v_days not between 0 and 365 then raise exception 'The days to cancel go from 0 to 365'; end if;
  if v_pct < 0 or v_pct >= 100 then raise exception 'The deposit goes from 0 to less than 100 %%'; end if;
  insert into erp.stay_policies (company_id, refund_days, deposit_pct) values (v_company, v_days, v_pct)
  on conflict (company_id) do update set refund_days = excluded.refund_days, deposit_pct = excluded.deposit_pct;
  return erp.stay_policy_of(v_company);
end $$;

-- Qué pasa con el depósito si se anula ese día. Es lo que enseña la pantalla antes de confirmar y lo que usa erp.stay_cancel
create or replace function erp.stay_cancel_preview(p_stay uuid, p_date date)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare s erp.stays; k jsonb; v_left int; v_kind text; v_tax numeric := 0; v_taxed boolean; v_dep numeric;
begin
  select * into s from erp.stays where id = p_stay;
  if s.id is null or not erp.can_read(s.company_id) then raise exception 'Unknown stay'; end if;
  if s.status = 'cancelled' then raise exception 'Stay % is already cancelled', s.code; end if;
  if s.status = 'invoiced' then raise exception 'Stay % is already invoiced: it cannot be cancelled', s.code; end if;
  if s.status = 'no_show' then raise exception 'Stay % is already a no-show', s.code; end if;
  if s.status <> 'reserved' then raise exception 'Only a reservation can be cancelled (stay % is %)', s.code, s.status; end if;
  if p_date is null then raise exception 'Choose the date of the cancellation'; end if;
  if p_date < coalesce(s.booked_on, p_date) then raise exception 'The cancellation cannot be earlier than the booking (%)', to_char(s.booked_on, 'DD/MM/YYYY'); end if;
  if p_date < s.deposit_date then raise exception 'The cancellation cannot be earlier than the deposit (%)', to_char(s.deposit_date, 'DD/MM/YYYY'); end if;
  if p_date > s.check_in then raise exception 'From the check-in date on it is a no-show, not a cancellation (%)', to_char(s.check_in, 'DD/MM/YYYY'); end if;
  k := erp.stay_policy_of(s.company_id); v_left := s.check_in - p_date; v_dep := s.deposit;
  -- el depósito cobrado antes de la v0.94.0 entró sin impuesto: no hay nada que rectificar
  v_taxed := s.deposit_invoice_id is not null or s.deposit_entry_id is null;
  if v_dep > 0 and v_taxed then select round(v_dep * c.rate_pct / 100, 2) into v_tax from erp.tax_codes c where c.code = s.tax_code; end if;
  v_kind := case when v_dep = 0 then 'free' when v_left > (k->>'refund_days')::int then 'refunded' else 'retained' end;
  return jsonb_build_object('stay_id', s.id, 'code', s.code, 'segment', s.segment, 'date', p_date, 'check_in', s.check_in, 'days_left', v_left, 'refund_days', (k->>'refund_days')::int,
    'nights', s.rooms * (s.check_out - s.check_in), 'cancellation', v_kind, 'deposit', v_dep, 'tax', v_tax, 'taxed', v_taxed,
    'retained', case when v_kind = 'retained' then v_dep else 0 end, 'refund', case v_kind when 'refunded' then v_dep + v_tax when 'retained' then v_tax else 0 end);
end $$;

create or replace function erp.stay_cancel(p_stay uuid, p_date date)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare s erp.stays; x jsonb; v_fy erp.fiscal_years; v_entry uuid; v_inv uuid; v_inv_no text; v_no int; v_n int := 1; v_seq int; v_dep numeric; v_tax numeric; v_refund numeric; v_desc text; v_dep_acc uuid; v_tax_acc uuid;
begin
  select * into s from erp.stays where id = p_stay;
  if s.id is null or not erp.can_write(s.company_id) then raise exception 'No permission to register stays in this company'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || s.company_id));
  select * into s from erp.stays where id = p_stay;
  x := erp.stay_cancel_preview(p_stay, p_date);
  v_dep := (x->>'deposit')::numeric; v_tax := (x->>'tax')::numeric; v_refund := (x->>'refund')::numeric;
  if v_dep > 0 then
    v_fy := erp.open_year_of(s.company_id, p_date);
    v_dep_acc := erp.adjust_account(s.company_id, '438', 'Anticipos de clientes');
    v_desc := 'Anulación de la reserva ' || s.code || case x->>'cancellation' when 'refunded' then ': se devuelve el depósito' else ': se retiene el depósito' end;
    if v_tax > 0 then
      perform pg_advisory_xact_lock(hashtext('invoice/' || s.company_id || '/R/' || v_fy.year));
      select coalesce(max(split_part(iv.invoice_no, '-', 3)::int), 0) + 1 into v_seq from erp.invoices iv
      where iv.company_id = s.company_id and iv.invoice_type = 'sale' and iv.invoice_no like 'R-' || v_fy.year || '-%';
      v_inv_no := 'R-' || v_fy.year || '-' || lpad(v_seq::text, 4, '0');
      select ts.output_account_id into v_tax_acc from erp.tax_setup ts where ts.company_id = s.company_id and ts.tax_code = s.tax_code;
      if v_tax_acc is null then raise exception 'Set up the output account of % first', s.tax_code; end if;
    end if;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (s.company_id, v_fy.id, p_date, v_desc, coalesce(v_inv_no, s.code)) returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
    values (v_entry, s.company_id, 1, v_dep_acc, v_dep, 0, s.partner_id, 'Se usa el depósito de la reserva');
    if v_tax > 0 then
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, tax_code, tax_base, description)
      values (v_entry, s.company_id, v_n, v_tax_acc, v_tax, 0, s.partner_id, s.tax_code, -v_dep, 'Impuesto del anticipo que se rectifica');
    end if;
    if (x->>'retained')::numeric > 0 then
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
      values (v_entry, s.company_id, v_n, erp.adjust_account(s.company_id, '759', 'Ingresos por servicios diversos (no-show)'), 0, v_dep, s.partner_id, 'Indemnización por anular tarde (sin impuesto)');
    end if;
    if v_refund > 0 then
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
      values (v_entry, s.company_id, v_n, erp.retail_account(s.company_id, erp.bank_account_of(s.company_id, null), '572', 'Banco'), 0, v_refund,
              case x->>'cancellation' when 'refunded' then 'Se devuelve el depósito con su impuesto' else 'Se devuelve el impuesto del anticipo' end);
    end if;
    v_no := erp.post_entry(v_entry);
    if v_tax > 0 then
      -- la rectificativa del anticipo, en el libro de facturas expedidas (mismo patrón que erp.post_return)
      perform set_config('erp.invoice_engine', 'on', true);
      insert into erp.invoices (company_id, fiscal_year_id, invoice_type, document_kind, invoice_no, partner_id, invoice_date, posting_date, description, corrected_reference,
                                total_base, total_tax, total_amount, entry_id, due_date)
      values (s.company_id, v_fy.id, 'sale', 'credit_memo', v_inv_no, s.partner_id, p_date, p_date, v_desc,
              coalesce((select i.invoice_no from erp.invoices i where i.id = s.deposit_invoice_id), 'Anticipo de la reserva ' || s.code), -v_dep, -v_tax, -(v_dep + v_tax), v_entry, p_date) returning id into v_inv;
      insert into erp.invoice_lines (invoice_id, company_id, line_no, gl_account_id, description, amount, tax_code, sign)
      values (v_inv, s.company_id, 1, v_dep_acc, 'Depósito de la reserva ' || s.code, v_dep, s.tax_code, -1);
      insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, deductible, deductible_amount)
      values (v_inv, s.company_id, s.tax_code, -v_dep, -v_tax, true, 0);
      perform set_config('erp.invoice_engine', 'off', true);
    end if;
  end if;
  update erp.stays set status = 'cancelled', cancelled_on = p_date, cancellation = x->>'cancellation', cancel_entry_id = v_entry, cancel_invoice_id = v_inv where id = s.id;
  return x || jsonb_build_object('entry_no', v_no, 'invoice_no', v_inv_no);
end $$;

CREATE OR REPLACE FUNCTION erp.advance_pending(p_invoice uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select i.total_base
       - coalesce((select sum(il.amount) from erp.invoice_lines il where il.advance_invoice_id = i.id), 0)
       - coalesce((select sum(il.amount) from erp.invoice_lines il join erp.invoices c on c.id = il.invoice_id
                   where c.corrected_invoice_id = i.id and c.document_kind = 'credit_memo'), 0)
       -- 0133 · AF-138: el depósito que se queda el hotel por un no-show ya no se descuenta de nada. v1.7.0: ni el de una reserva anulada
       - coalesce((select sum(st.deposit) from erp.stays st where st.deposit_invoice_id = i.id and st.status in ('no_show', 'cancelled')), 0)
  from erp.invoices i where i.id = p_invoice;
$function$;
CREATE OR REPLACE FUNCTION erp.entry_is_manual(p_entry uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select e.entry_type = 'normal' and e.reversal_of is null and e.reversed_by is null and e.import_batch_id is null
     and not exists (select 1 from erp.invoices i where i.entry_id = e.id)
     and not exists (select 1 from erp.tax_settlements s where s.entry_id = e.id)
     and not exists (select 1 from erp.pro_rata p where p.entry_id = e.id)
     and not exists (select 1 from erp.year_closings c where e.id in (c.closing_pl_entry_id, c.closing_entry_id, c.opening_entry_id))
     and not exists (select 1 from erp.payments py where py.entry_id = e.id and not py.linked)
     and not exists (select 1 from erp.asset_depreciations d where d.entry_id = e.id)
     and not exists (select 1 from erp.fixed_assets fa where fa.disposal_entry_id = e.id)
     and not exists (select 1 from erp.asset_events ae where ae.entry_id = e.id)   -- v0.37.0
     -- v0.36.0: periodificaciones y deterioros
     and not exists (select 1 from erp.accruals ac where e.id in (ac.entry_id, ac.reversal_entry_id))
     and not exists (select 1 from erp.receivable_impairments ri where e.id in (ri.entry_id, ri.end_entry_id))
     -- v0.37.0: provisiones
     and not exists (select 1 from erp.provision_movements pm where pm.entry_id = e.id)
     and not exists (select 1 from erp.inventory_counts ic where ic.entry_id = e.id)   -- v0.37.0: inventario
     and not exists (select 1 from erp.payroll_runs pr where e.id in (pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id))   -- v0.38.0
     and not exists (select 1 from erp.corporate_tax_returns ct where e.id in (ct.current_entry_id, ct.deferred_entry_id))   -- v0.41.0
     and not exists (select 1 from erp.equity_operations eo where e.id = any (eo.entry_ids))   -- v0.42.0
     and not exists (select 1 from erp.loan_events le where le.entry_id = e.id)   -- v0.43.0
     and not exists (select 1 from erp.grant_events ge where ge.entry_id = e.id)   -- v0.44.0
     and not exists (select 1 from erp.bill_events be where be.entry_id = e.id)     -- v0.64.0: efectos
     and not exists (select 1 from erp.bill_remittances br where br.entry_id = e.id)
     and not exists (select 1 from erp.cost_months cm where e.id in (cm.close_entry_id, cm.wip_entry_id))   -- v0.72.0 y v0.73.0: costes
     and not exists (select 1 from erp.stock_months sm where sm.entry_id = e.id)   -- v0.81.0: cierre de almacén
     and not exists (select 1 from erp.order_months om where om.entry_id = e.id)   -- v0.82.0: cierre de pedidos
     and not exists (select 1 from erp.asset_operations ao where e.id = any (ao.entry_ids))   -- v0.90.0: permuta y compra de un negocio
     and not exists (select 1 from erp.invoice_fx_revaluations fx where fx.entry_id = e.id)   -- v0.91.0: diferencias de cambio del cierre
     and not exists (select 1 from erp.goods_counts gc where e.id in (gc.entry_id, gc.undo_entry_id))   -- v0.92.0: recuento mensual del comercio
     and not exists (select 1 from erp.stays st where e.id in (st.deposit_entry_id, st.no_show_entry_id, st.cancel_entry_id))   -- v0.93.0: depósitos y no-shows; v1.7.0: anulaciones
     and not exists (select 1 from erp.daily_closes dc where e.id = any (dc.entry_ids))   -- v1.7.0: corrección de la caja al cerrar el día
     and not exists (select 1 from erp.stay_accruals sa where e.id in (sa.entry_id, sa.reversal_entry_id))   -- v0.93.0: devengo de noches
     and not exists (select 1 from erp.internal_consumptions ic2 where ic2.entry_id = e.id)   -- v0.93.0: consumo interno de cocina
     and not exists (select 1 from erp.settlements sl where sl.entry_id = e.id)   -- v0.94.0: liquidaciones de intermediarios
     and not exists (select 1 from erp.sales_returns sr where e.id in (sr.entry_id, sr.stock_entry_id))   -- v0.94.0: devoluciones
     and not exists (select 1 from erp.return_months rm where e.id = any (rm.entry_ids))   -- v0.94.0: devoluciones esperadas
     and not exists (select 1 from erp.contract_months cm2 where e.id = any (cm2.entry_ids))   -- v0.95.0: grado de avance de los contratos
     and not exists (select 1 from erp.retention_moves rmv where rmv.entry_id = e.id)   -- v0.95.0: retenciones de garantía
     and not exists (select 1 from erp.job_months jm where e.id = any (jm.entry_ids))   -- v0.96.0: trabajo en curso por horas
     and not exists (select 1 from erp.outlays ol where ol.entry_id = e.id)   -- v0.96.0: suplidos
     and not exists (select 1 from erp.prior_period_adjustments pa where pa.entry_id = e.id)   -- v0.98.0: errores y cambios de criterio
     and not exists (select 1 from erp.prior_period_releases pr2 where pr2.entry_id = e.id)
     and not exists (select 1 from erp.subsequent_events se where e.id = any (se.entry_ids))   -- v0.98.0: hechos posteriores
  from erp.journal_entries e where e.id = p_entry;
$function$;
CREATE OR REPLACE FUNCTION erp.run_audit_checks(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date)
 RETURNS TABLE(code text, sort integer, area text, status text, title text, title_en text, why text, why_en text, fix text, fix_en text, screen text, book numeric, ledger numeric, difference numeric, items integer, details jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_to     date := coalesce(p_to_date, (select f.ending_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year));
  v_type   text := (select case c.tax_territory when 'canary_islands' then 'IGIC' else 'VAT' end from erp.companies c where c.id = p_company);
  r        record;
  v_sev    text;
  v_prefix text;
  v_sign   int;
  v_err    boolean;
  v_book numeric; v_ledger numeric; v_items int; v_det jsonb;
  v_al     erp.audit_line[];   -- v0.52.3: los apuntes del ejercicio con su origen, calculados UNA vez para todas
  v_rules  jsonb;   -- v0.52.2: reglas de las cuentas controladas de la empresa
begin
  -- v0.52.3: el permiso, una vez (erp.can_report, como la seguridad fila a fila) y no en cada fila de cada consulta;
  -- todas las consultas de abajo filtran por la empresa
  if not erp.can_report(p_company) then return; end if;
  if v_type is null or v_to is null then return; end if;
  -- v0.52.4: solo los apuntes que usan las comprobaciones (cuentas 47, con impuesto y asientos manuales)
  select array_agg(x) into v_al from erp.audit_lines_checks(p_company, p_year, v_to) x;
  v_al := coalesce(v_al, '{}');     -- empresa o ejercicio que no existe (o no se puede ver)

  for r in select * from erp.audit_checks c order by c.sort loop
    v_book := null; v_ledger := null; v_items := 0; v_det := '[]'; v_sev := r.severity;

    if r.code in ('vat_input', 'vat_output') then
      -- 472 al Debe (soportado) · 477 al Haber (repercutido); sin liquidación ni prorrata
      v_prefix := case r.code when 'vat_input' then '472' else '477' end;
      v_sign   := case r.code when 'vat_input' then 1 else -1 end;
      select coalesce(sum(v_sign * (a.debit - a.credit)) filter (where a.source = 'invoice'), 0),
             coalesce(sum(v_sign * (a.debit - a.credit)), 0)
      into v_book, v_ledger
      from unnest(v_al) a
      where a.account_no like v_prefix || '%' and a.source not in ('settlement', 'pro_rata');
      -- Detalle: asientos manuales o importados (cada uno junto con su contraasiento: si se anularon, no salen)
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, sum(v_sign * (a.debit - a.credit)) as amount
        from unnest(v_al) a
        where a.account_no like v_prefix || '%' and a.source in ('manual', 'import')
        group by a.k, a.source having sum(a.debit - a.credit) <> 0
      ), n as (
        select g.*, e.entry_no, e.posting_date, row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'tax_quota' then
      -- v0.33.1: apuntes manuales o importados en 472 / 477 con base y tipo, cuya cuota no es base × tipo
      --   (tolerancia de 1 céntimo por redondeo; un asiento ya anulado no cuenta)
      with x as (
        select e.id as entry_id, e.entry_no, e.posting_date,
               case when e.import_batch_id is not null then 'import' else 'manual' end as source,
               g.account_no, l.tax_code, c.rate_pct, l.tax_base,
               abs(l.debit - l.credit) as amount, round(abs(l.tax_base) * c.rate_pct / 100, 2) as expected
        from erp.journal_lines l
        join erp.journal_entries e on e.id = l.entry_id
        join erp.fiscal_years fy on fy.id = e.fiscal_year_id
        join erp.gl_accounts g on g.id = l.gl_account_id
        join erp.tax_codes c on c.code = l.tax_code
        where e.company_id = p_company and fy.year = p_year and e.status = 'posted' and e.entry_type = 'normal'
          and l.company_id = p_company and g.company_id = p_company and fy.company_id = p_company   -- v0.52.3
          and e.posting_date <= v_to and e.reversal_of is null
          and not exists (select 1 from erp.journal_entries rv
                          where rv.reversal_of = e.id and rv.status = 'posted' and rv.posting_date <= v_to)
          and not exists (select 1 from erp.invoices i where i.entry_id = e.id)
          and (g.account_no like '472%' or g.account_no like '477%')
          and coalesce(l.tax_base, 0) <> 0
      ), n as (
        select x.*, row_number() over (order by x.posting_date, x.entry_no) as rn
        from x where abs(x.amount - x.expected) > 0.01
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.entry_id, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'tax_code', n.tax_code,
                                                   'rate_pct', n.rate_pct, 'tax_base', n.tax_base,
                                                   'amount', n.amount, 'expected', n.expected)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'withholdings' then
      -- Libro: retenciones practicadas en facturas recibidas (modelos 111 / 115)
      select coalesce(sum(w.withholding_amount), 0) into v_book
      from erp.v_withholding_register w
      where w.company_id = p_company and w.fiscal_year = p_year and w.side = 'withheld' and w.posting_date <= v_to;
      -- v0.38.0: más el IRPF de las nóminas (también va al modelo 111, casillas 01 a 03)
      v_book := v_book + coalesce((select sum(s.irpf) from erp.payslips s
                                   join erp.payroll_runs pr on pr.id = s.run_id
                                   join erp.journal_entries je on je.id = pr.entry_id
                                   join erp.fiscal_years f on f.id = je.fiscal_year_id
                                   where pr.company_id = p_company and pr.status = 'posted' and f.year = p_year and pr.period <= v_to), 0);
      -- Contabilidad: asientos que ABONAN la 4751 (las retenciones). Los que la cargan son el ingreso en Hacienda.
      -- Un contraasiento va con su original (por eso se agrupa por k y el signo es el del original).
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, sum(a.credit - a.debit) as amount,
               (select sum(l.credit - l.debit) from erp.journal_lines l join erp.gl_accounts ga on ga.id = l.gl_account_id
                where l.entry_id = a.k and ga.account_no like '4751%' and ga.account_no not like '47512%') as original
        from unnest(v_al) a
        where a.account_no like '4751%' and a.account_no not like '47512%'   -- v0.42.0: la 47512 (dividendos) va al modelo 123
        group by a.k, a.source
      ), n as (
        select g.*, e.entry_no, e.posting_date,
               row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
        where g.original > 0
      )
      select coalesce(sum(n.amount), 0),
             count(*) filter (where n.source in ('manual', 'import') and n.amount <> 0)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'amount', n.amount)
                                order by n.rn) filter (where n.source in ('manual', 'import') and n.amount <> 0), '[]')
      into v_ledger, v_items, v_det
      from n;

    elsif r.code = 'tax_forms_settlements' then
      -- v0.39.0 · el resultado de cada modelo trimestral (303 / 420, desde el libro registro) frente a su liquidación
      --   contabilizada (desde la contabilidad): un trimestre liquidado aceptando una diferencia
      with q as (
        select g.q, erp.quarter_end(p_year, g.q) as q_end,
               (select b.amount from erp.tax_form_boxes(p_company, p_year, g.q) b where b.box = case v_type when 'VAT' then '46' else '41' end) as form_result,
               (select s.output_tax - s.input_tax from erp.tax_settlements s where s.company_id = p_company and s.tax_type = v_type
                  and s.year = p_year and s.quarter = g.q and s.status = 'posted') as settled
        from generate_series(1, 4) g(q)
        where erp.quarter_end(p_year, g.q) <= v_to
      ), n as (   -- solo los trimestres liquidados (los que faltan por liquidar los avisa el asistente de cierre)
        select q.*, row_number() over (order by q.q) as rn from q
        where q.settled is not null and q.settled <> q.form_result
      )
      select (select coalesce(sum(form_result), 0) from q where settled is not null), (select coalesce(sum(settled), 0) from q), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('quarter', n.q, 'form', case v_type when 'VAT' then '303' else '420' end,
                                                   'form_result', n.form_result, 'settled', n.settled, 'amount', coalesce(n.settled, 0) - n.form_result)
                                order by n.rn), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'form347_missing_vat' then
      -- v0.39.0 · terceros que hay que declarar en el 347 (más de 3.005,06 € en el año) y no tienen NIF
      with n as (select f.*, row_number() over (order by f.partner_name) as rn from erp.form_347(p_company, p_year) f where f.missing_vat_no)
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('partner_id', n.partner_id, 'partner_name', n.partner_name, 'op_key', n.op_key,
                                                   'amount', n.total) order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'sources_review' then
      -- v0.39.0 · fuentes oficiales sin revisar en más de un año (las normas y las instrucciones cambian)
      with n as (select s.*, row_number() over (order by s.checked, s.key) as rn from erp.sources s where s.checked < current_date - interval '1 year')
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('key', n.key, 'name', n.title, 'issuer', n.issuer, 'checked', n.checked) order by n.rn), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'partners' then
      with x as (
        select 'purchase' as t, a.* from erp.aging(p_company, 'purchase', v_to) a
        union all
        select 'sale', a.* from erp.aging(p_company, 'sale', v_to) a
      ), d as (
        select x.*, row_number() over (order by abs(x.account_balance - x.total) desc, x.partner_name) as rn
        from x where x.account_balance <> x.total
      )
      select coalesce(sum(d.total), 0), coalesce(sum(d.account_balance), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('partner_id', d.partner_id, 'partner_name', d.partner_name,
                                                   'account_no', d.partner_account_no, 'invoice_type', d.t,
                                                   'pending', d.total, 'balance', d.account_balance,
                                                   'amount', d.account_balance - d.total)
                                order by d.rn) filter (where d.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from d;

    elsif r.code = 'anomalies' then
      select count(*)::int, bool_or(b.severity = 'error'),
             coalesce(jsonb_agg(jsonb_build_object('account_no', b.account_no, 'account_name', b.name, 'expected', b.expected,
                                                   'amount', b.balance, 'reclass_to', b.reclass_to, 'severity', b.severity,
                                                   'note', b.note, 'note_en', b.note_en)), '[]')
      into v_items, v_err, v_det
      from erp.balance_anomalies(p_company, p_year, null, v_to) b;
      if v_err then v_sev := 'error'; end if;
      v_det := coalesce((select jsonb_agg(j.d) from jsonb_array_elements(v_det) with ordinality j(d, n) where j.n <= 50), '[]');

    elsif r.code = 'tax_territory' then
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, min(a.tax_code) as tax_code, sum(a.debit - a.credit) as amount
        from unnest(v_al) a join erp.tax_codes c on c.code = a.tax_code
        where c.tax_type <> v_type
        group by a.k, a.source
        having count(*) filter (where a.entry_id = a.k) > count(*) filter (where a.entry_id <> a.k)  -- sin anular
      ), n as (
        select g.*, e.entry_no, e.posting_date, row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'tax_code', n.tax_code,
                                                   'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'controlled' then
      -- Manuales sin anular que tocan una cuenta controlada; no cuentan los vinculados a un pago (ya están conciliados)
      -- v0.52.2: en bloque (antes, erp.entry_controlled_lines asiento por asiento: 20 s con muchos asientos manuales).
      -- Las reglas de las cuentas de la empresa, en un mapa { cuenta: { modules, side } } (una búsqueda por cuenta), y
      -- cada asiento se queda con su primera línea (por su orden) que toca una cuenta controlada por el lado que controla.
      select coalesce(jsonb_object_agg(d.account_no, jsonb_build_object('modules', to_jsonb(x.modules), 'side', x.side)), '{}')
      into v_rules
      from (select g.account_no from erp.gl_accounts g where g.company_id = p_company) d
      cross join lateral erp.control_rule_for(d.account_no) x
      where x.account_prefix is not null and cardinality(x.modules) > 0;

      with m as (
        select distinct a.entry_id, a.entry_no, a.posting_date
        from unnest(v_al) a
        where a.source = 'manual' and a.entry_id = a.k
      ), hit as (
        select distinct on (m.entry_id) m.entry_id, m.entry_no, m.posting_date, g.account_no,
               v_rules -> g.account_no -> 'modules' as modules
        from m
        join erp.journal_lines l on l.entry_id = m.entry_id
        join erp.gl_accounts g on g.id = l.gl_account_id
        where v_rules ? g.account_no
          and (v_rules -> g.account_no ->> 'side' = 'both'
               or (v_rules -> g.account_no ->> 'side' = 'debit'  and coalesce(l.debit, 0) > 0)
               or (v_rules -> g.account_no ->> 'side' = 'credit' and coalesce(l.credit, 0) > 0))
          and not exists (select 1 from erp.journal_entries x
                          where x.reversal_of = m.entry_id and x.status = 'posted' and x.posting_date <= v_to)
          and not exists (select 1 from erp.payments py where py.entry_id = m.entry_id and py.linked and py.cancelled_on is null)
        order by m.entry_id, l.line_no
      ), n as (
        select hit.*, row_number() over (order by hit.posting_date, hit.entry_no) as rn from hit
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.entry_id, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'account_no', n.account_no, 'modules', n.modules)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'assets_ledger' then
      -- v0.35.0 · cada cuenta de inmovilizado (coste de los activos en uso) y de amortización acumulada (lo amortizado)
      --   frente a su saldo contable a la fecha (sin terrenos 210 / 220, que no tienen ficha amortizable)
      with f as (
        select a.asset_account_id as acc, sum(a.cost) as book from erp.fixed_assets a
        where a.company_id = p_company and (a.status = 'active' or a.disposal_date > v_to) and a.acquisition_date <= v_to
        group by 1
        union all
        select a.depreciation_account_id, -sum(d.amount) from erp.fixed_assets a
        join erp.asset_depreciations d on d.asset_id = a.id and d.period_end <= v_to
        where a.company_id = p_company and (a.status = 'active' or a.disposal_date > v_to)
        group by 1
        union all
        -- v0.37.0 · el deterioro (29x) frente al deterioro neto de las fichas
        select (select jl.gl_account_id from erp.journal_lines jl join erp.gl_accounts g2 on g2.id = jl.gl_account_id
                where jl.entry_id = ev.entry_id and g2.account_no like '29%' limit 1),
               -sum(case ev.kind when 'impairment' then ev.amount else -ev.amount end)
        from erp.asset_events ev join erp.fixed_assets a on a.id = ev.asset_id
        where ev.company_id = p_company and ev.kind in ('impairment', 'reversal') and ev.event_date <= v_to
          and (a.status = 'active' or a.disposal_date > v_to)
        group by 1
      ), l as (
        -- saldo acumulado a la fecha: todos los ejercicios, sin los asientos de cierre ni las aperturas del propio ERP
        -- (repetirían saldos); una apertura IMPORTADA sí cuenta
        select g.id as acc, sum(jl.debit - jl.credit) as ledger
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and (left(g.account_no, 2) in ('20', '21', '22', '28') or left(g.account_no, 3) in ('290', '291', '292'))
          and left(g.account_no, 3) not in ('210', '220')
        group by 1
      ), x as (
        select coalesce(f.acc, l.acc) as acc, coalesce(sum(f.book), 0) as book, coalesce(max(l.ledger), 0) as ledger
        from f full join l on l.acc = f.acc group by coalesce(f.acc, l.acc)
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'assets_pending' then
      -- v0.35.0 · activos con amortización pendiente hasta el último fin de mes de la fecha de corte
      -- (último fin de mes: la propia fecha si es fin de mes; si no, el del mes anterior)
      with c as (select (date_trunc('month', v_to + 1) - interval '1 day')::date as cut),
      p as (
        select a.id, a.code, a.name, a.start_date,
               erp.asset_depr_at(a.id, c.cut) - erp.asset_posted(a.id) as pending,
               (select max(d.period_end) from erp.asset_depreciations d where d.asset_id = a.id) as last_period
        from erp.fixed_assets a cross join c
        where a.company_id = p_company and a.status = 'active'
      ), n as (select p.*, row_number() over (order by p.code) as rn from p where p.pending > 0)
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('asset_id', n.id, 'code', n.code, 'name', n.name, 'amount', n.pending,
                                                   'last_period', n.last_period) order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'adjustments_ledger' then
      -- v0.36.0 · 480 / 485 / 4009 / 4309 frente a las periodificaciones vivas y 490 frente a los deterioros vivos, a la fecha
      --   (viva: contabilizada hasta la fecha y aún sin revertir, aplicar ni anular a esa fecha)
      with f as (
        select a.balance_account_id as acc,
               sum(case when a.kind in ('prepaid_expense', 'accrued_income') then a.amount else -a.amount end) as book
        from erp.accruals a
        where a.company_id = p_company and a.cutoff_date <= v_to
          and (a.reversal_date is null or a.reversal_date > v_to)
          and (a.cancel_entry_id is null or (select ce.posting_date from erp.journal_entries ce where ce.id = a.cancel_entry_id) > v_to)
        group by 1
        union all
        select (select g.id from erp.gl_accounts g join erp.journal_lines jl on jl.gl_account_id = g.id
                where jl.entry_id = i.entry_id and g.account_no like '490%' limit 1), -sum(i.amount)
        from erp.receivable_impairments i
        where i.company_id = p_company and i.impair_date <= v_to
          and (i.end_date is null or i.end_date > v_to)
          and (i.cancel_entry_id is null or (select ce.posting_date from erp.journal_entries ce where ce.id = i.cancel_entry_id) > v_to)
        group by 1
        union all
        -- 0134 · v0.95.0: lo pendiente de certificar de cada contrato (ingreso apuntado − certificado + lo que ya está en el pasivo)
        select k.asset_account_id, coalesce(cm.income, 0) + greatest(-coalesce(cm.balance, 0), 0)
               - coalesce((select sum(il.amount * il.sign) from erp.invoices ci join erp.invoice_lines il on il.invoice_id = ci.id and il.gl_account_id = k.asset_account_id
                           where ci.contract_id = k.id and ci.invoice_type = 'sale' and ci.posting_date <= v_to), 0)
        from erp.contracts k left join lateral (select m.income, m.balance from erp.contract_months m where m.contract_id = k.id
          and (make_date(m.year, m.month, 1) + interval '1 month')::date - 1 <= v_to order by m.year desc, m.month desc limit 1) cm on true
        where k.company_id = p_company
        union all
        -- 0137 · v0.98.0: lo corregido de otro año en esas cuentas, menos lo ya imputado
        select pa.account_id, pa.gross - sign(pa.gross) * coalesce((select sum(r2.amount) from erp.prior_period_releases r2 join erp.journal_entries e2 on e2.id = r2.entry_id
               where r2.adjustment_id = pa.id and e2.posting_date <= v_to), 0)
        from erp.prior_period_adjustments pa join erp.gl_accounts pg on pg.id = pa.account_id
        where pa.company_id = p_company and pa.status = 'active' and pa.adjustment_date <= v_to and pg.account_no ~ '^(480|485|4009|4309|490)'
        union all
        -- 0135 · v0.96.0: el trabajo hecho y sin facturar de cada trabajo por horas (lo apuntado − lo que ya salió en sus facturas)
        select sj.asset_account_id,
               coalesce((select sum(jm.move) from erp.job_months jm where jm.job_id = sj.id and (make_date(jm.year, jm.month, 1) + interval '1 month')::date - 1 <= v_to), 0)
               - coalesce((select sum(jb.wip_amount) from erp.job_bills jb where jb.job_id = sj.id and jb.bill_date <= v_to), 0)
        from erp.service_jobs sj where sj.company_id = p_company and sj.kind = 'hourly'
      ), l as (
        -- saldo acumulado a la fecha (todos los ejercicios, sin cierres ni aperturas del propio ERP), como assets_ledger
        select g.id as acc, sum(jl.debit - jl.credit) as ledger
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and (g.account_no like '480%' or g.account_no like '485%' or g.account_no like '4009%'
               or g.account_no like '4309%' or g.account_no like '490%')
        group by 1
      ), x as (
        select coalesce(f.acc, l.acc) as acc, coalesce(sum(f.book), 0) as book, coalesce(max(l.ledger), 0) as ledger
        from f full join l on l.acc = f.acc group by coalesce(f.acc, l.acc)
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'accruals_unreversed' then
      -- v0.36.0 · periodificaciones de un ejercicio anterior que siguen sin revertir en este
      with fy as (select f.starting_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year),
      n as (
        select a.id, a.code, a.description, a.cutoff_date, a.amount, row_number() over (order by a.code) as rn
        from erp.accruals a cross join fy
        where a.company_id = p_company and a.status = 'active' and a.cutoff_date < fy.starting_date and fy.starting_date <= v_to
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('accrual_id', n.id, 'code', n.code, 'name', n.description,
                                                   'cutoff_date', n.cutoff_date, 'amount', n.amount) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code in ('provisions_ledger', 'inventory_ledger', 'payroll_ledger', 'financing_ledger', 'grants_ledger', 'advances_ledger') then
      -- v0.37.0 · las cuentas de provisiones (141 / 142 / 5292 / 5293 / 499) y de existencias (30-36 / 39) frente a lo
      --   que han contabilizado sus módulos: la diferencia es un asiento manual o un saldo importado sin su ficha
      with lm as (
        select g.id as acc, sum(jl.debit - jl.credit) as amount,
               bool_or(exists (select 1 from erp.provision_movements pm where pm.entry_id = e.id)
                       or exists (select 1 from erp.inventory_counts ic where ic.entry_id = e.id and ic.status = 'posted')
                       -- v0.38.0: la nómina y sus pagos
                       or exists (select 1 from erp.payroll_runs pr where e.id in (pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id))
                       -- v0.43.0: los préstamos y el leasing (también la factura de la cuota)
                       or exists (select 1 from erp.loan_events le where le.entry_id = e.id and le.status = 'posted')
                       -- v0.44.0: las subvenciones, y la regularización de los grupos 8 y 9 contra la 130 del cierre
                       or exists (select 1 from erp.grant_events ge where ge.entry_id = e.id and ge.status = 'posted')
                       or e.entry_type = 'closing_pl'
                       -- v0.62.0: las facturas de anticipo y las que lo descuentan (438 / 407)
                       or exists (select 1 from erp.invoices iv where iv.entry_id = e.id
                                  and (iv.is_advance or exists (select 1 from erp.invoice_lines il
                                                                where il.invoice_id = iv.id and il.advance_invoice_id is not null)))
                       -- v0.93.0: los depósitos de las estancias (cobro, aplicación en la factura y no-show)
                       or exists (select 1 from erp.stays st where e.id in (st.deposit_entry_id, st.no_show_entry_id, st.cancel_entry_id))
                       or exists (select 1 from erp.stays st join erp.payments sp on sp.id = st.applied_payment_id where sp.entry_id = e.id)
                       -- v0.94.0: la factura de salida que descuenta un depósito, las devoluciones y su ajuste de fin de mes
                       or exists (select 1 from erp.stays st join erp.invoices si on si.id = st.invoice_id where si.entry_id = e.id and st.deposit > 0)
                       or exists (select 1 from erp.goods_counts gc where e.id in (gc.entry_id, gc.undo_entry_id))
                       or exists (select 1 from erp.sales_returns sr where e.id in (sr.entry_id, sr.stock_entry_id))
                       or exists (select 1 from erp.return_months rm where e.id = any (rm.entry_ids))
                       -- v0.98.0: el cambio de método del almacén (31) y las correcciones de otro año
                       or exists (select 1 from erp.prior_period_adjustments pa where pa.entry_id in (e.id, e.reversal_of))
                       -- v0.95.0: el grado de avance de los contratos (4999 y 4994)
                       or exists (select 1 from erp.contract_months cm where e.id = any (cm.entry_ids))) as module
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and case r.code when 'provisions_ledger' then g.account_no ~ '^(141|142|5292|5293|499)'
                          when 'payroll_ledger' then g.account_no ~ '^(465|476)'   -- v0.38.0
                          when 'financing_ledger' then g.account_no ~ '^(170|171|174|520|521|524|527|528)'   -- v0.43.0
                          when 'grants_ledger' then g.account_no ~ '^(13[0-2]|172|522|4708|8|9)'   -- v0.44.0
                          when 'advances_ledger' then g.account_no ~ '^(407|438|239|209)'   -- v0.62.0 · 0105: AF-51
                          else g.account_no ~ '^3[0-6]|^39' end
          -- un movimiento anulado y su contraasiento se compensan: ninguno de los dos cuenta como del módulo
          and not (e.reversal_of is not null or e.reversed_by is not null)
        group by g.id, e.id
      ), x as (
        select acc, coalesce(sum(amount) filter (where module), 0) as book, sum(amount) as ledger from lm group by acc
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'provisions_review' then
      -- v0.37.0 · al cierre, provisiones vivas sin revisar en el ejercicio (NRV 15.ª: se revisan en cada cierre)
      with fy as (select f.starting_date, f.ending_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year),
      n as (
        select pv.id, pv.code, pv.description, erp.provision_balance(pv.id) as balance,
               (select max(m.movement_date) from erp.provision_movements m where m.provision_id = pv.id) as last_date,
               row_number() over (order by pv.code) as rn
        from erp.provisions pv cross join fy
        where pv.company_id = p_company and pv.status = 'active' and v_to >= fy.ending_date
          and exists (select 1 from erp.provision_movements m where m.provision_id = pv.id and m.movement_date < fy.starting_date)
          and not exists (select 1 from erp.provision_movements m where m.provision_id = pv.id
                          and m.movement_date between fy.starting_date and fy.ending_date)
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('provision_id', n.id, 'code', n.code, 'name', n.description,
                                                   'amount', n.balance, 'last_date', n.last_date) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'bank_reconciliation' then
      -- 0105 · K5: un banco con movimientos en los dos últimos meses y sin conciliación cerrada en ese tiempo
      with n as (
        select g.account_no, g.name,
               (select max(s.period_to) from erp.bank_statements s where s.gl_account_id = g.id and s.status = 'closed') as last_rec,
               row_number() over (order by g.account_no) as rn
        from erp.cash_accounts ca join erp.gl_accounts g on g.id = ca.gl_account_id
        where ca.company_id = p_company and ca.kind = 'bank' and ca.active
          and exists (select 1 from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
                      where jl.gl_account_id = g.id and e.status = 'posted' and e.posting_date between v_to - 60 and v_to
                        and e.entry_type not in ('closing', 'closing_pl'))
          and coalesce((select max(s.period_to) from erp.bank_statements s where s.gl_account_id = g.id and s.status = 'closed'),
                       '-infinity'::date) < v_to - 60
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'last_date', n.last_rec)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'bills_overdue' then
      -- 0107 · efectos vencidos (a la fecha) que siguen en cartera, en el banco, descontados o cedidos
      with n as (
        select b.bill_no, b.instrument, b.status, b.due_date, b.amount, bp.name as partner_name,
               row_number() over (order by b.due_date, b.bill_no) as rn
        from erp.bills b join erp.business_partners bp on bp.id = b.partner_id
        where b.company_id = p_company and b.status in ('portfolio', 'collection', 'discounted', 'factored')
          and b.due_date < v_to and b.issue_date <= v_to
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('bill_no', n.bill_no, 'instrument', n.instrument, 'status', n.status,
                                                   'due_date', n.due_date, 'partner_name', n.partner_name, 'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'impairments_collected' then
      -- v0.36.0 · deterioro individual vivo de una factura que ya no tiene nada pendiente (cobrada o rectificada)
      with n as (
        select i.id, i.code, i.amount, o.invoice_no, o.partner_name, row_number() over (order by i.code) as rn
        from erp.receivable_impairments i
        join erp.open_items(p_company, v_to) o on o.invoice_id = i.invoice_id
        where i.company_id = p_company and i.method = 'individual' and i.status = 'active' and i.impair_date <= v_to
          and o.pending <= 0
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('impairment_id', n.id, 'code', n.code, 'invoice_no', n.invoice_no,
                                                   'partner_name', n.partner_name, 'amount', n.amount) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;
    end if;

    code := r.code; sort := r.sort; area := r.area;
    status := case when coalesce(v_ledger, 0) = coalesce(v_book, 0) and v_items = 0 then 'ok' else v_sev end;
    title := r.title; title_en := r.title_en; why := r.why; why_en := r.why_en; fix := r.fix; fix_en := r.fix_en;
    screen := r.screen; book := v_book; ledger := v_ledger;
    difference := case when v_book is null then null else v_ledger - v_book end;
    items := v_items; details := v_det;
    return next;
  end loop;
end $function$;

-- La lista de estancias enseña cuándo se reservó y qué pasó al anular
CREATE OR REPLACE FUNCTION erp.stay_nights(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_from date; v_to date; v_facts erp.business_facts;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  select * into v_facts from erp.business_facts where company_id = p_company and year = p_year and month = p_month;
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', v_to - v_from + 1, 'rooms', v_facts.rooms,
    'available', coalesce(v_facts.available_nights, v_facts.rooms * (v_to - v_from + 1)),
    'stays', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'code', s.code, 'segment', s.segment, 'bundle', b.code,
                 'bundle_name', b.name, 'bundle_name_en', b.name_en, 'partner', bp.name, 'check_in', s.check_in, 'check_out', s.check_out,
                 'rooms', s.rooms, 'price', s.price, 'nights', s.rooms * (s.check_out - s.check_in),
                 'nights_month', s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to),
                 'amount', s.rooms * (s.check_out - s.check_in) * s.price, 'deposit', s.deposit, 'status', s.status,
                 'booked_on', s.booked_on, 'cancelled_on', s.cancelled_on, 'cancellation', s.cancellation,   -- v1.7.0
                 'invoice_no', i.invoice_no, 'invoice_date', i.invoice_date,
                 'accrued', (select a.amount from erp.stay_accruals a where a.stay_id = s.id and a.year = p_year and a.month = p_month),
                 'accrual_reversed', (select a.reversal_entry_id is not null from erp.stay_accruals a where a.stay_id = s.id and a.year = p_year and a.month = p_month))
                 order by s.check_in, s.code)
               from erp.stays s join erp.bundles b on b.id = s.bundle_id join erp.business_partners bp on bp.id = s.partner_id
               left join erp.invoices i on i.id = s.invoice_id
               where s.company_id = p_company and s.check_in <= v_to and (s.check_out > v_from
                 or (s.invoice_id is not null and i.invoice_date between v_from and v_to))), '[]'::jsonb),
    'by_segment', coalesce((select jsonb_agg(jsonb_build_object('segment', x.segment, 'nights', x.nights, 'amount', x.amount) order by x.segment)
               from (select s.segment, sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)) as nights,
                            sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to) * s.price) as amount
                     from erp.stays s where s.company_id = p_company and s.status not in ('no_show', 'cancelled')
                       and erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to) > 0 group by s.segment) x), '[]'::jsonb),
    'occupied', (select coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)), 0) from erp.stays s
                 where s.company_id = p_company and s.status not in ('no_show', 'cancelled')),
    'no_shows', (select jsonb_build_object('count', count(*), 'retained', coalesce(sum(s.deposit), 0)) from erp.stays s
                 where s.company_id = p_company and s.status = 'no_show' and s.check_in between v_from and v_to),
    'cancelled', (select jsonb_build_object('count', count(*), 'nights', coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)), 0),   -- v1.7.0
                   'retained', coalesce(sum(s.deposit) filter (where s.cancellation = 'retained'), 0), 'refunded', coalesce(sum(s.deposit) filter (where s.cancellation = 'refunded'), 0)) from erp.stays s
                 where s.company_id = p_company and s.status = 'cancelled' and s.check_in <= v_to and s.check_out > v_from),
    -- v1.7.0: las reservas que aún no han llegado, sea cual sea el mes: desde aquí se anulan
    'upcoming', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'code', s.code, 'segment', s.segment, 'partner', bp.name, 'check_in', s.check_in, 'check_out', s.check_out, 'rooms', s.rooms,
                   'nights', s.rooms * (s.check_out - s.check_in), 'amount', s.rooms * (s.check_out - s.check_in) * s.price, 'deposit', s.deposit, 'booked_on', s.booked_on) order by s.check_in, s.code)
                 from erp.stays s join erp.business_partners bp on bp.id = s.partner_id where s.company_id = p_company and s.status = 'reserved'), '[]'::jsonb),
    'deposits_balance', (select coalesce(sum(l.credit - l.debit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
                 join erp.gl_accounts g on g.id = l.gl_account_id
                 where j.company_id = p_company and j.status = 'posted' and j.posting_date <= v_to and j.entry_type in ('normal', 'opening')
                   and g.account_no like '438%' and j.fiscal_year_id = (select id from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date)),
    'accrued_balance', (select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
                 join erp.gl_accounts g on g.id = l.gl_account_id
                 where j.company_id = p_company and j.status = 'posted' and j.posting_date <= v_to and j.entry_type in ('normal', 'opening')
                   and g.account_no like '4309%' and j.fiscal_year_id = (select id from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date)),
    'month_end_done', exists (select 1 from erp.stay_accruals a where a.company_id = p_company and a.year = p_year and a.month = p_month));
end $function$;

-- ---------------------------------------------------------------------
-- 5) De la previsión a la operación
-- ---------------------------------------------------------------------
create or replace function erp.forecast_to_operations(p_company uuid, p_cut date, p_month date)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare o jsonb; f date := date_trunc('month', p_month)::date; t date; v_nights numeric; v_kitchen jsonb; n record; v_facts erp.business_facts; v_plan numeric; v_staff jsonb; m jsonb;
begin
  o := erp.on_the_books(p_company, p_cut, p_month); t := (f + interval '1 month')::date - 1;
  v_nights := (o->'total'->>'forecast')::numeric; v_plan := (o->>'plan')::numeric;
  select * into v_facts from erp.business_facts b where b.company_id = p_company and b.year = extract(year from f) and b.month = extract(month from f);
  -- cocina: las noches previstas de cada segmento, repartidas por el paquete que ya tienen reservado; por persona, el escandallo
  with s as (select y.segment, y.bundle_id, sum(y.rooms * erp.stay_nights_in(y.check_in, y.check_out, f, t)) as n from erp.stays y
             where y.company_id = p_company and y.status <> 'no_show' and coalesce(y.booked_on, y.check_in) < p_cut and (y.cancelled_on is null or y.cancelled_on >= p_cut) and y.check_in <= t and y.check_out > f group by 1, 2),
  q as (select s.bundle_id, sum((g->>'forecast')::numeric * s.n / nullif((g->>'firm')::numeric, 0)) as n from s join jsonb_array_elements(o->'segments') g on g->>'segment' = s.segment group by 1),
  r as (select c.code, c.name, c.name_en, round(q.n, 2) as nights, c.people_per_unit as people, round(q.n * c.people_per_unit, 2) as units, erp.recipe_cost(c.id) as cost
        from erp.recipes c join q on q.bundle_id = c.bundle_id where c.company_id = p_company and c.service_unit = 'person_day')
  select jsonb_agg(jsonb_build_object('code', r.code, 'name', r.name, 'name_en', r.name_en, 'nights', r.nights, 'people', r.people, 'units', r.units, 'cost', r.cost, 'purchases', round(r.units * r.cost, 2)) order by r.code) into v_kitchen from r;
  select p.post, p.units_per_hour into n from erp.productivity_norms p where p.company_id = p_company and p.product_id is null and lower(p.post) in ('pisos', 'housekeeping') order by p.post desc limit 1;
  if n.post is not null then
    v_staff := jsonb_build_object('post', n.post, 'norm', n.units_per_hour, 'hours', round(v_nights / n.units_per_hour, 2), 'real_hours', v_facts.housekeeping_hours,
      'real_rate', round((o->'total'->>'final')::numeric / v_facts.housekeeping_hours, 2), 'diff', round(v_nights / n.units_per_hour, 2) - v_facts.housekeeping_hours);
  end if;
  select jsonb_object_agg(l.concept, round(l.a * case when l.section = 'fixed' then 1 else v_nights / nullif(v_plan, 0) end, 2)) into m
  from (select l.section, case l.section when 'fixed' then 'fixed' else l.concept end as concept, sum(l.amount) as a from erp.budget_models b join erp.budget_model_lines l on l.model_id = b.id
        where b.company_id = p_company and b.year = extract(year from f) and b.engine = 'hotel' and l.month = extract(month from f) and l.section in ('income', 'variable', 'fixed') group by 1, 2) l;
  return jsonb_build_object('cut', p_cut, 'month', f, 'nights', v_nights, 'plan_nights', v_plan, 'kitchen', coalesce(v_kitchen, '[]'), 'housekeeping', v_staff, 'plan_lines', m);
end $$;

-- «Llevar a la operación»: se guarda la previsión del mes. Con use_in_plan, el plan diario sale de ella
create or replace function erp.save_operation_forecast(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_company uuid := (p->>'company_id')::uuid; v_cut date := nullif(p->>'cut', '')::date; f date := date_trunc('month', nullif(p->>'month', '')::date)::date; v_use boolean := coalesce((p->>'use_in_plan')::boolean, false); o jsonb;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to change the operating plan of this company'; end if;
  o := erp.on_the_books(v_company, v_cut, f);
  if (o->'total'->>'forecast')::numeric <= 0 then raise exception 'There are no bookings for that month yet'; end if;
  if v_use and o->>'plan' is null then raise exception 'There is no plan for %: the daily plan comes from the monthly one', to_char(f, 'MM/YYYY'); end if;
  insert into erp.operation_forecasts (company_id, month, cut_date, nights, plan_nights, segments, use_in_plan)
  values (v_company, f, v_cut, (o->'total'->>'forecast')::numeric, (o->>'plan')::numeric, o->'segments', v_use)
  on conflict (company_id, month) do update set cut_date = excluded.cut_date, nights = excluded.nights, plan_nights = excluded.plan_nights, segments = excluded.segments, use_in_plan = excluded.use_in_plan, created_by = auth.uid(), created_at = now();
  return jsonb_build_object('month', f, 'cut', v_cut, 'nights', o->'total'->'forecast', 'use_in_plan', v_use);
end $$;

create or replace function erp.delete_operation_forecast(p_company uuid, p_month date)
returns void language plpgsql security definer set search_path = erp, public as $$
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to change the operating plan of this company'; end if;
  delete from erp.operation_forecasts where company_id = p_company and month = date_trunc('month', p_month)::date;
end $$;

-- El plan diario del hotel: si se eligió la previsión, los ingresos y los costes variables van con sus noches
CREATE OR REPLACE FUNCTION erp.flash_model_lines(p_company uuid, p_year integer, p_month integer)
 RETURNS TABLE(section text, concept text, label text, label_en text, sort integer, amount numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select l.section, l.concept, l.label, max(l.label_en), min(l.sort),
         -- v1.7.0: con la previsión llevada a la operación, lo que depende de las noches va con ellas (los fijos, no)
         round(sum(l.amount) * case when l.section <> 'fixed' and max(o.nights) is not null then max(o.nights) / max(o.plan_nights) else 1 end, 2)
  from erp.budget_models b join erp.budget_model_lines l on l.model_id = b.id
  left join erp.operation_forecasts o on o.company_id = b.company_id and o.use_in_plan and b.engine = 'hotel' and o.month = make_date(p_year, p_month, 1)
  where b.company_id = p_company and b.year = p_year and l.month = p_month and l.section in ('income', 'variable', 'fixed') group by 1, 2, 3;
$function$;
-- El balance de capacidad (v1.0.0) también sirve para pisos
CREATE OR REPLACE FUNCTION erp.capacity_load(p_company uuid, p_engine text, f date, d date)
 RETURNS TABLE(post text, post_name text, post_name_en text, post_sort integer, item text, label text, label_en text, sort integer, plan numeric, done numeric, left_units numeric, hours_unit numeric, std numeric, used numeric, margin numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_y int := extract(year from f); v_m int := extract(month from f);
begin
  if p_engine = 'factory' then
    return query
    with p as (select * from erp.flash_factory_plan(p_company, v_y, v_m)),
    r as (select z.product_id, sum(z.boxes) as boxes, sum(z.hours) as hours from erp.production_reports z where z.company_id = p_company and z.report_date between f and d group by z.product_id),
    x as (select n.post, b.product_id, b.concept, b.concept_en, b.sort, b.qty, coalesce(r.boxes, 0) as boxes, 1 / n.units_per_hour as h,
                 b.price - coalesce((select sum(m.qty * m.price) from p m where m.kind in ('material', 'variable') and (m.product_id is null or m.product_id = b.product_id)), 0) as mg
          from p b join (select distinct w.post from erp.workforce_people w where w.company_id = p_company) w on true
          join lateral (select q.post, q.units_per_hour from erp.productivity_norms q where q.company_id = p_company and q.post = w.post and (q.product_id = b.product_id or q.product_id is null) order by q.product_id nulls last limit 1) n on true
          left join r on r.product_id = b.product_id where b.kind = 'product'),
    k as (select (select sum(r.hours) from r) / nullif(sum(x.boxes * x.h), 0) as factor from x)
    select x.post, x.post, null::text, 0, x.product_id::text, x.concept, x.concept_en, x.sort, x.qty, x.boxes, greatest(x.qty - x.boxes, 0), x.h, x.boxes * x.h, x.boxes * x.h * k.factor, x.mg from x cross join k;
  elsif p_engine = 'services' then
    return query
    with g as (select distinct on (c.code) c.code, c.name, c.name_en, c.sort, (erp.rate_at(p_company, c.code, greatest(d, f))).standard_rate as rate from erp.rate_cards c where c.company_id = p_company order by c.code, c.valid_from desc),
    b as (select m.daily->'grades' as grades from erp.budget_models m where m.company_id = p_company and m.year = v_y)
    select g.code, g.name, g.name_en, g.sort, g.code, g.name, g.name_en, g.sort, q.plan, q.done, greatest(q.plan - q.done, 0), 1 / n.units_per_hour, q.done / n.units_per_hour,
           case when d >= f then (select sum(w.days * w.hours_day) from erp.capacity_people(p_company, f, d, d) w where w.post = g.code) end, g.rate
    from g cross join b join erp.productivity_norms n on n.company_id = p_company and n.post = g.code and n.product_id is null
    cross join lateral (select (b.grades->g.code->>(v_m - 1))::numeric as plan, coalesce((select sum(t.hours) from erp.timesheets t join erp.service_staff s on s.id = t.staff_id
      where t.company_id = p_company and s.grade = g.code and t.billable and t.work_date between f and d), 0) as done) q
    where q.plan is not null and exists (select 1 from erp.workforce_people w where w.company_id = p_company and w.post = g.code);
  elsif p_engine = 'hotel' then
    -- v1.7.0: habitaciones por limpiar. Las del mes salen de la previsión llevada a la operación; sin ella, del presupuesto
    return query
    with n as (select q.post, q.units_per_hour from erp.productivity_norms q where q.company_id = p_company and q.product_id is null),
    q as (select coalesce((select o.nights from erp.operation_forecasts o where o.company_id = p_company and o.month = f), erp.plan_nights(p_company, v_y, v_m)) as plan,
                 (select coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, f, d)), 0)::numeric from erp.stays s where s.company_id = p_company and s.status not in ('no_show', 'cancelled')) as done)
    select n.post, n.post, case when lower(n.post) = 'pisos' then 'Housekeeping' end, 0, 'nights', 'Noches', 'Nights', 0, q.plan, q.done, greatest(q.plan - q.done, 0), 1 / n.units_per_hour, q.done / n.units_per_hour,
           case when d >= f then (select sum(w.days * w.hours_day) from erp.capacity_people(p_company, f, d, d) w where w.post = n.post) end,
           (select sum(case l.section when 'income' then l.amount else -l.amount end) from erp.flash_model_lines(p_company, v_y, v_m) l where l.section <> 'fixed') / nullif(q.plan, 0)
    from n cross join q where q.plan is not null;
  end if;
end $function$;
CREATE OR REPLACE FUNCTION erp.capacity_core(p_company uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date; t date; v_engine text; v_missing text; v_posts jsonb; v_items jsonb; v_people jsonb; v_days int; v_share numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_date is null then raise exception 'Choose the day'; end if;
  f := date_trunc('month', p_date)::date; t := (f + interval '1 month')::date - 1; v_engine := erp.flash_engine_of(p_company, extract(year from f)::int);
  v_missing := case when v_engine not in ('factory', 'services', 'hotel') then 'engine'
    when v_engine = 'factory' and not exists (select 1 from erp.flash_factory_plan(p_company, extract(year from f)::int, extract(month from f)::int) x where x.kind = 'product') then 'plan'
    when v_engine = 'services' and not exists (select 1 from erp.budget_models b where b.company_id = p_company and b.year = extract(year from f) and b.daily ? 'grades') then 'plan'
    when v_engine = 'hotel' and not exists (select 1 from erp.capacity_load(p_company, v_engine, f, p_date - 1)) then 'norms'   -- v1.7.0
    when not exists (select 1 from erp.workforce_people where company_id = p_company) then 'people'
    when not exists (select 1 from erp.capacity_load(p_company, v_engine, f, p_date - 1)) then 'norms' end;
  if v_missing is not null then return jsonb_build_object('ready', false, 'missing', v_missing, 'date', p_date, 'month', f, 'engine', v_engine)
      -- v1.7.0: en un hotel sin turnos, al menos las horas que pide la previsión
      || case when v_engine = 'hotel' and v_missing = 'people' then (select jsonb_build_object('need', jsonb_agg(jsonb_build_object('post', x.post, 'label', x.post_name, 'label_en', x.post_name_en, 'units', x.plan, 'hours', round(x.plan * x.hours_unit, 2),
           'real_hours', (select b.housekeeping_hours from erp.business_facts b where b.company_id = p_company and b.year = extract(year from f) and b.month = extract(month from f))) order by x.post)) from erp.capacity_load(p_company, v_engine, f, p_date - 1) x) else '{}'::jsonb end; end if;
  select count(*) filter (where c.weight > 0 and c.day >= p_date), coalesce(sum(c.weight) filter (where c.day < p_date), 0) / nullif(sum(c.weight), 0) into v_days, v_share from erp.calendar_days(p_company, f, t) c;
  select jsonb_agg(to_jsonb(w) || jsonb_build_object('capacity', w.days * w.hours_day) order by w.post, w.name) into v_people from erp.capacity_people(p_company, p_date, t, p_date) w;
  with l as (select * from erp.capacity_load(p_company, v_engine, f, p_date - 1)),
  g as (select l.post, max(l.post_name) as name, max(l.post_name_en) as name_en, min(l.post_sort) as sort, sum(l.left_units) as left_units, sum(l.done) as done, sum(l.left_units * l.hours_unit) as norm,
               sum(l.left_units * l.hours_unit) * case when sum(l.std) > 0 then sum(l.used) / sum(l.std) end as real, sum(l.std) as std, sum(l.used) as used, max(l.margin) as margin from l group by l.post)
  select jsonb_agg(jsonb_build_object('post', g.post, 'label', g.name, 'label_en', g.name_en, 'left', g.left_units, 'done', g.done, 'norm', g.norm, 'real', g.real, 'std', g.std, 'used', g.used, 'margin', g.margin,
      'capacity', coalesce(w.capacity, 0), 'people', coalesce(w.people, 0), 'total', coalesce(w.total, 0)) order by g.sort, g.post) into v_posts
  from g left join lateral (select sum((x->>'capacity')::numeric) as capacity, count(*) filter (where (x->>'days')::int > 0) as people, count(*) as total from jsonb_array_elements(v_people) x where x->>'post' = g.post) w on true;
  -- lo que falta de cada producto. Si no llega, se queda sin hacer primero lo que va más retrasado sobre su plan
  if v_engine = 'factory' then
    select jsonb_agg(jsonb_build_object('item', q.item, 'label', q.label, 'label_en', q.label_en, 'left', q.left_units, 'margin', q.margin) order by q.pace nulls last, q.margin, q.sort) into v_items
    from (select distinct on (l.item) l.*, l.done / nullif(l.plan * v_share, 0) as pace from erp.capacity_load(p_company, v_engine, f, p_date - 1) l order by l.item) q;
  end if;
  return jsonb_build_object('ready', true, 'date', p_date, 'data_date', p_date - 1, 'month', f, 'month_end', t, 'engine', v_engine, 'unit', case v_engine when 'factory' then 'box' when 'hotel' then 'night' else 'billable_hour' end,
    'days_left', v_days, 'posts', v_posts, 'items', v_items, 'people', coalesce(v_people, '[]'));
end $function$;

-- ---------------------------------------------------------------------
-- 6) El cierre del día
-- ---------------------------------------------------------------------
create or replace function erp.daily_close(p_company uuid, p_date date default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_stays jsonb; v_till jsonb; v_bank jsonb; d erp.daily_sales; b erp.daily_sales; z erp.daily_closes; v_expected numeric; v_received numeric; v_source text; r record; v_light text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  p_date := coalesce(p_date, erp.flash_default_date(p_company));
  select * into z from erp.daily_closes where company_id = p_company and close_date = p_date;
  -- 1. Las estancias: las noches dormidas hoy, frente a las que la contabilidad ya reconoce (facturadas o devengadas)
  if exists (select 1 from erp.stays where company_id = p_company) then
    select coalesce(sum(s.rooms), 0) as nights, coalesce(sum(s.rooms * s.price), 0) as amount, coalesce(sum(s.rooms) filter (where q.ok), 0) as posted, coalesce(sum(s.rooms * s.price) filter (where q.ok), 0) as posted_amount into r
    from erp.stays s cross join lateral (select s.status = 'invoiced' or exists (select 1 from erp.stay_accruals a where a.stay_id = s.id and a.reversal_entry_id is null and a.year = extract(year from p_date) and a.month = extract(month from p_date)) as ok) q
    where s.company_id = p_company and s.status not in ('no_show', 'cancelled') and s.check_in <= p_date and s.check_out > p_date;
    v_stays := jsonb_build_object('light', case when r.nights = r.posted then 'green' else 'amber' end, 'nights', r.nights, 'amount', r.amount, 'posted', r.posted, 'posted_amount', r.posted_amount, 'difference', r.nights - r.posted);
  else v_stays := jsonb_build_object('light', 'none', 'reason', 'no_stays'); end if;
  -- 2. La caja: lo vendido, frente a lo contado, la tarjeta y los intermediarios
  select * into d from erp.daily_sales where company_id = p_company and sale_date = p_date;
  if d.id is null then v_till := jsonb_build_object('light', 'none', 'reason', 'no_sales');
  else v_till := jsonb_build_object('light', case when d.cash_difference = 0 then 'green' else 'red' end, 'base', d.total_base, 'tax', d.total_tax, 'total', d.total, 'cash', d.cash, 'counted', d.cash_counted, 'card', d.card,
      'card_fee', d.card_fee, 'intermediary', d.intermediary, 'collected', d.cash_counted + d.card + d.intermediary, 'difference', d.cash_difference, 'account', case when d.cash_difference < 0 then '678' when d.cash_difference > 0 then '778' end); end if;
  -- 3. El banco: la tarjeta del día anterior con ventas, menos la comisión, es lo que entra hoy
  select * into b from erp.daily_sales where company_id = p_company and sale_date < p_date and sale_date >= p_date - 4 order by sale_date desc limit 1;
  if b.id is null or b.card = 0 then v_bank := jsonb_build_object('light', 'none', 'reason', 'no_card');
  else
    v_expected := b.card - b.card_fee; v_received := z.bank_received; v_source := 'typed';
    if v_received is null then
      select l.amount into v_received from erp.bank_statement_lines l where l.company_id = p_company and l.booking_date = p_date and l.amount = v_expected limit 1;
      v_source := 'statement';
    end if;
    v_bank := jsonb_build_object('light', case when v_received is null then 'none' when v_received = v_expected then 'green' else 'red' end, 'reason', case when v_received is null then 'not_written' end,
      'date', b.sale_date, 'card', b.card, 'fee', b.card_fee, 'expected', v_expected, 'received', v_received, 'difference', v_received - v_expected, 'source', case when v_received is not null then v_source end);
  end if;
  select x.k into v_light from unnest(array['red', 'amber', 'green', 'none']) with ordinality x(k, o) where x.k in (v_stays->>'light', v_till->>'light', v_bank->>'light') order by x.o limit 1;
  return jsonb_build_object('date', p_date, 'light', v_light, 'stays', v_stays, 'till', v_till, 'bank', v_bank, 'saved', z.close_date is not null, 'note', z.note,
    'last_date', (select max(sale_date) from erp.daily_sales where company_id = p_company), 'case', erp.hotel_front_state(p_company));
end $$;

-- Guardar el cierre: lo que entró en el banco no crea asiento. Si se vuelve a contar la caja, un asiento corrige solo la diferencia
create or replace function erp.save_daily_close(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_company uuid := (p->>'company_id')::uuid; v_date date := nullif(btrim(p->>'date'), '')::date; v_bank numeric := round(nullif(btrim(p->>'bank_received'), '')::numeric, 2); v_note text := nullif(btrim(p->>'note'), '');
  v_counted numeric := round(nullif(btrim(p->>'cash_counted'), '')::numeric, 2); v_card numeric := round(nullif(btrim(p->>'card'), '')::numeric, 2); v_pct numeric := nullif(btrim(p->>'card_fee_pct'), '')::numeric;
  d erp.daily_sales; v_cash numeric; v_fee numeric; v_diff numeric; v_fy erp.fiscal_years; v_entry uuid; v_no int; v_n int := 0; x record;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to close the day in this company'; end if;
  if v_date is null then raise exception 'Choose the day'; end if;
  if v_bank < 0 or v_counted < 0 or v_card < 0 then raise exception 'The amounts of the close cannot be negative'; end if;
  if length(v_note) > 200 then raise exception 'The note is too long (200 characters)'; end if;
  perform pg_advisory_xact_lock(hashtext('daily_sales/' || v_company));
  if v_counted is not null or v_card is not null or v_pct is not null then
    select * into d from erp.daily_sales where company_id = v_company and sale_date = v_date;
    if d.id is null then raise exception 'There are no sales on %: register the till first', to_char(v_date, 'DD/MM/YYYY'); end if;
    if v_pct < 0 or v_pct >= 10 then raise exception 'The card fee goes from 0 to less than 10 %%'; end if;
    v_card := coalesce(v_card, d.card); v_cash := d.total - d.intermediary - v_card;
    if v_cash < 0 then raise exception 'The card cannot be more than the sales of the day (%)', d.total - d.intermediary; end if;
    v_counted := coalesce(v_counted, v_cash + d.cash_difference); v_pct := coalesce(v_pct, d.card_fee_pct);
    v_fee := case when v_card = d.card and v_pct = d.card_fee_pct then d.card_fee else round(v_card * v_pct / 100 + d.card_fee_fixed * coalesce(d.card_operations, 0), 2) end;
    v_diff := v_counted - v_cash;
    if (v_card, v_counted, v_fee, v_diff) is distinct from (d.card, d.cash_counted, d.card_fee, d.cash_difference) then
      v_fy := erp.open_year_of(v_company, v_date);
      insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
      values (v_company, v_fy.id, v_date, 'Cierre del día ' || to_char(v_date, 'DD/MM/YYYY') || ': se corrige el cobro de la caja', 'C-' || to_char(v_date, 'YYYY-MMDD')) returning id into v_entry;
      for x in select q.* from (values
          ('570', 'Caja', v_counted - d.cash_counted, 'Efectivo contado'),
          ('572', 'Banco', (v_card - v_fee) - (d.card - d.card_fee), 'Tarjeta, menos la comisión'),
          ('626', 'Servicios bancarios (comisiones de tarjeta)', v_fee - d.card_fee, 'Comisión de la tarjeta'),
          ('678', 'Gastos excepcionales (descuadres de caja)', greatest(-v_diff, 0) - greatest(-d.cash_difference, 0), 'Descuadre de caja: falta dinero'),
          ('778', 'Ingresos excepcionales (descuadres de caja)', greatest(d.cash_difference, 0) - greatest(v_diff, 0), 'Descuadre de caja: sobra dinero')) q(prefix, name, amount, line) where q.amount <> 0 order by q.amount < 0, q.prefix loop
        v_n := v_n + 1;
        insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
        values (v_entry, v_company, v_n, coalesce((select l.gl_account_id from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = d.entry_id and g.account_no like x.prefix || '%' order by l.line_no limit 1),
                  erp.adjust_account(v_company, x.prefix, x.name)), greatest(x.amount, 0), greatest(-x.amount, 0), x.line);
      end loop;
      v_no := erp.post_entry(v_entry);
      update erp.daily_sales set cash = v_cash, card = v_card, card_fee_pct = v_pct, card_fee = v_fee, cash_counted = v_counted, cash_difference = v_diff where id = d.id;
    end if;
  end if;
  insert into erp.daily_closes (company_id, close_date, bank_received, note, entry_ids) values (v_company, v_date, v_bank, v_note, case when v_entry is null then '{}'::uuid[] else array[v_entry] end)
  on conflict (company_id, close_date) do update set bank_received = coalesce(excluded.bank_received, erp.daily_closes.bank_received), note = coalesce(excluded.note, erp.daily_closes.note), entry_ids = erp.daily_closes.entry_ids || excluded.entry_ids;
  return erp.daily_close(v_company, v_date) || jsonb_build_object('entry_no', v_no);
end $$;

-- ---------------------------------------------------------------------
-- 7) La ficha del hotel
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION erp.hotel_kpis(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_from date; v_to date; v_days int; v_facts erp.business_facts; v_av numeric; v_occ numeric; d jsonb; t jsonb;
  v_rooms_rev numeric := 0; v_fb_rev numeric := 0; v_fb_cost numeric := 0; v_staff numeric := 0; v_comm numeric := 0;
  v_rev numeric; v_gop numeric; v_rooms_cost numeric; v_undist numeric; v_ru numeric; v_rs numeric; v_rr numeric; v_ds numeric; v_dr numeric; v_norm numeric;   -- v1.6.0
  v_as numeric; v_an numeric; v_lead numeric; v_cn numeric; v_cut date; o jsonb;   -- v1.7.0
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1; v_days := v_to - v_from + 1;
  select * into v_facts from erp.business_facts where company_id = p_company and year = p_year and month = p_month;
  v_av := coalesce(v_facts.available_nights, v_facts.rooms * v_days);
  v_occ := coalesce(v_facts.occupied_nights, (select coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)), 0)
             from erp.stays s where s.company_id = p_company and s.status not in ('no_show', 'cancelled')));
  d := erp.departmental_pl(p_company, p_year, p_month); t := d->'totals';
  v_rev := (t->>'operating_revenue')::numeric; v_gop := (t->>'gop')::numeric;
  select coalesce(sum((x->>'revenue')::numeric) filter (where x->>'role' = 'rooms'), 0),
         coalesce(sum((x->>'revenue')::numeric) filter (where x->>'role' = 'food_beverage'), 0)
    into v_rooms_rev, v_fb_rev from jsonb_array_elements(d->'departments') x;
  -- coste de lo vendido en alimentos y bebidas: compras y variación de existencias (60 y 61) del departamento
  select coalesce(sum((l->>'cost')::numeric), 0) into v_fb_cost from jsonb_array_elements(d->'departments') x,
    jsonb_array_elements(x->'lines') l where x->>'role' = 'food_beverage' and l->>'account_no' ~ '^6[01]';
  -- personal: sueldos, indemnizaciones y Seguridad Social de la empresa (640 a 644; las comidas de personal, 649, no)
  select coalesce(sum((l->>'cost')::numeric), 0) into v_staff from jsonb_array_elements(d->'departments') x,
    jsonb_array_elements(x->'lines') l where l->>'account_no' ~ '^64[0-4]';
  select coalesce(sum((l->>'cost')::numeric), 0) into v_comm from jsonb_array_elements(d->'departments') x,
    jsonb_array_elements(x->'lines') l where x->>'role' = 'rooms' and l->>'account_no' ~ '^623';
  -- v1.6.0 · los costes de Habitaciones y los no distribuidos; el escandallo de los paquetes con comida; la norma de pisos (ADR 0117)
  select coalesce(sum((x->>'costs')::numeric) filter (where x->>'role' = 'rooms'), 0) into v_rooms_cost from jsonb_array_elements(d->'departments') x;
  v_undist := -(t->>'undistributed')::numeric;
  select sum((q.v->>'units')::numeric), sum((q.v->>'standard')::numeric), sum((q.v->>'real')::numeric), sum((q.v->>'drink_standard')::numeric), sum((q.v->>'drink_real')::numeric) into v_ru, v_rs, v_rr, v_ds, v_dr
  from (select erp.recipe_variance(p_company, v_from, r.id) as v from erp.recipes r where r.company_id = p_company and r.bundle_id is not null and r.service_unit = 'person_day') q where (q.v->>'units')::numeric > 0;
  select n.units_per_hour into v_norm from erp.productivity_norms n where n.company_id = p_company and n.product_id is null and lower(n.post) in ('pisos', 'housekeeping') order by n.post desc limit 1;
  -- v1.7.0 · las reservas: estancia media y antelación (de lo que llega en el mes), anulaciones y lo que se veía el día 15 del mes anterior (ADR 0118)
  select sum(s.rooms), sum(s.rooms * (s.check_out - s.check_in)), sum(s.rooms * (s.check_in - s.booked_on)) into v_as, v_an, v_lead
  from erp.stays s where s.company_id = p_company and s.status not in ('no_show', 'cancelled') and s.check_in between v_from and v_to;
  select coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)), 0) into v_cn from erp.stays s where s.company_id = p_company and s.status = 'cancelled';
  v_cut := (v_from - interval '1 month')::date + 14; o := erp.on_the_books(p_company, v_cut, v_from);
  if (o->'total'->>'firm')::numeric = 0 then o := null; end if;
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', v_days, 'template', 'hotel', 'counted', true,
    'facts', jsonb_build_object('rooms', v_facts.rooms, 'available', v_av, 'occupied', v_occ, 'revenue', v_rev, 'gop', v_gop,
                                'rooms_revenue', v_rooms_rev, 'fb_revenue', v_fb_rev, 'housekeeping_hours', v_facts.housekeeping_hours),
    'kpis', jsonb_build_array(
      jsonb_build_object('code', 'occupancy', 'unit', 'pct', 'value', case when v_av > 0 then round(v_occ / v_av * 100, 2) end,
        'parts', jsonb_build_object('occupied', v_occ, 'available', v_av)),
      jsonb_build_object('code', 'adr', 'unit', 'eur', 'value', case when v_occ > 0 then round(v_rooms_rev / v_occ, 2) end,
        'parts', jsonb_build_object('rooms_revenue', v_rooms_rev, 'occupied', v_occ)),
      jsonb_build_object('code', 'revpar', 'unit', 'eur', 'value', case when v_av > 0 then round(v_rooms_rev / v_av, 2) end,
        'parts', jsonb_build_object('rooms_revenue', v_rooms_rev, 'available', v_av)),
      jsonb_build_object('code', 'goppar', 'unit', 'eur', 'value', case when v_av > 0 then round(v_gop / v_av, 2) end,
        'parts', jsonb_build_object('gop', v_gop, 'available', v_av)),
      jsonb_build_object('code', 'gop_margin', 'unit', 'pct', 'value', case when v_rev > 0 then round(v_gop / v_rev * 100, 2) end,
        'parts', jsonb_build_object('gop', v_gop, 'revenue', v_rev)),
      jsonb_build_object('code', 'fb_cost', 'unit', 'pct', 'value', case when v_fb_rev > 0 then round(v_fb_cost / v_fb_rev * 100, 2) end,
        'parts', jsonb_build_object('fb_cost', v_fb_cost, 'fb_revenue', v_fb_rev)),
      jsonb_build_object('code', 'staff_cost', 'unit', 'pct', 'value', case when v_rev > 0 then round(v_staff / v_rev * 100, 2) end,
        'parts', jsonb_build_object('staff', v_staff, 'revenue', v_rev)),
      jsonb_build_object('code', 'commissions', 'unit', 'pct', 'value', case when v_rooms_rev > 0 then round(v_comm / v_rooms_rev * 100, 2) end,
        'parts', jsonb_build_object('commissions', v_comm, 'rooms_revenue', v_rooms_rev)),
      jsonb_build_object('code', 'trevpar', 'unit', 'eur', 'value', case when v_av > 0 then round(v_rev / v_av, 2) end,
        'parts', jsonb_build_object('revenue', v_rev, 'available', v_av)),
      jsonb_build_object('code', 'cpor', 'unit', 'eur', 'value', case when v_occ > 0 then round(v_rooms_cost / v_occ, 2) end,
        'parts', jsonb_build_object('rooms_cost', v_rooms_cost, 'occupied', v_occ, 'commissions', v_comm)),
      jsonb_build_object('code', 'full_room_cost', 'unit', 'eur', 'value', case when v_occ > 0 then round((v_rooms_cost + v_undist) / v_occ, 2) end,
        'parts', jsonb_build_object('cpor', case when v_occ > 0 then round(v_rooms_cost / v_occ, 2) end, 'undistributed_room', case when v_occ > 0 then round(v_undist / v_occ, 2) end, 'undistributed', v_undist, 'occupied', v_occ)),
      jsonb_build_object('code', 'guest_cost', 'unit', 'eur', 'value', round(v_rr / v_ru, 2),
        'parts', jsonb_build_object('standard', round(v_rs / v_ru, 2), 'real', v_rr, 'units', v_ru)),
      jsonb_build_object('code', 'drink_cost', 'unit', 'eur', 'value', round(v_dr / v_ru, 2),
        'parts', jsonb_build_object('standard', round(v_ds / v_ru, 2), 'drink', v_dr, 'food', v_rr - v_dr, 'units', v_ru)),
      jsonb_build_object('code', 'rooms_hour', 'unit', 'count', 'value', round(v_occ / v_facts.housekeeping_hours, 2),
        'parts', jsonb_build_object('occupied', v_occ, 'hours', v_facts.housekeeping_hours, 'norm', v_norm, 'norm_hours', round(v_occ / v_norm, 2))),
      jsonb_build_object('code', 'avg_stay', 'unit', 'count', 'value', round(v_an / v_as, 2), 'parts', jsonb_build_object('nights', v_an, 'stays', v_as)),
      jsonb_build_object('code', 'lead_time', 'unit', 'days', 'value', round(v_lead / v_as, 1), 'parts', jsonb_build_object('stays', v_as, 'lead_days', v_lead)),
      jsonb_build_object('code', 'cancel_rate', 'unit', 'pct', 'value', round(100 * v_cn / nullif(v_occ + v_cn, 0), 2), 'parts', jsonb_build_object('cancelled', v_cn, 'occupied', v_occ)),
      jsonb_build_object('code', 'books_occupancy', 'unit', 'pct', 'value', o->'total'->'firm_pct', 'parts', jsonb_build_object('cut', v_cut, 'firm', o->'total'->'firm', 'available', v_av)),
      jsonb_build_object('code', 'forecast_occupancy', 'unit', 'pct', 'value', o->'total'->'forecast_pct', 'parts', jsonb_build_object('cut', v_cut, 'forecast', o->'total'->'forecast', 'available', v_av))));
end $function$;

-- ---------------------------------------------------------------------
-- 8) El caso Cardón Azul (datos ficticios)
-- ---------------------------------------------------------------------
-- Las reservas de cada mes, con su fecha. El caso cargaba bloques de habitaciones de un mes entero: aquí se parten en estancias de una
-- semana (turoperador), 6 noches (directo) y 4 (agencia online), con las mismas noches, precios y facturas. No crea ningún asiento.
create or replace function erp.hotel_case_bookings(e uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare m int; f date; v_cut date; b record; r record; c int; v_cohorts int; v_len int; v_off int; v_rooms int; v_in date; v_out date; v_seg text; v_total int; v_need int; v_bucket int; v_full int; v_rem int; v_deps numeric; v_nights numeric; v_acc numeric; v_n int;
begin
  insert into erp.booking_curves (company_id, segment, days_before, pct) values (e, 'tour_operator', 16, 100), (e, 'direct', 16, 70), (e, 'online_agency', 16, 40),
    (e, 'tour_operator', 0, 100), (e, 'direct', 0, 100), (e, 'online_agency', 0, 100) on conflict do nothing;
  insert into erp.stay_policies (company_id) values (e) on conflict do nothing;
  create temp table if not exists tmp_bookings (id serial, src uuid, segment text, rooms int, check_in date, check_out date, k int, bucket int, booked date, deposit numeric) on commit drop;
  for m in 1..12 loop
    f := make_date(2026, m, 1); v_cut := (f - interval '1 month')::date + 14;
    -- ya partido (o el mes no está): nada que hacer
    continue when not exists (select 1 from erp.stays s where s.company_id = e and s.check_in = f and s.status = 'invoiced' and s.code ~ ('^(TO|OTA|DIR)-' || to_char(f, 'YYMM') || '-1$') and s.check_out - s.check_in > 7);
    delete from tmp_bookings where true;
    for b in select s.* from erp.stays s where s.company_id = e and s.check_in = f and s.status = 'invoiced' and s.code ~ ('^(TO|OTA|DIR)-' || to_char(f, 'YYMM') || '-[12]$') order by s.code loop
      v_cohorts := least(b.rooms, case b.segment when 'direct' then 3 else 2 end); v_len := case b.segment when 'tour_operator' then 7 when 'direct' then 6 else 4 end;
      for c in 0..v_cohorts - 1 loop
        v_rooms := b.rooms / v_cohorts + case when c < b.rooms % v_cohorts then 1 else 0 end; v_off := c * case b.segment when 'tour_operator' then 3 else 2 end;
        v_in := b.check_in;
        while v_in < b.check_out loop
          v_out := least(b.check_out, v_in + case when v_in = b.check_in and v_off > 0 then v_off else v_len end);
          insert into tmp_bookings (src, segment, rooms, check_in, check_out) values (b.id, b.segment, v_rooms, v_in, v_out);
          v_in := v_out;
        end loop;
      end loop;
    end loop;
    -- el orden en que se reservó: antes lo que llega antes, mezclado para que no sea una regla exacta
    update tmp_bookings set k = (check_in - f) + (id * 7) % 20 where true;
    foreach v_seg in array array['tour_operator', 'direct', 'online_agency'] loop
      select sum(t.rooms * (t.check_out - t.check_in)) into v_total from tmp_bookings t where t.segment = v_seg;
      -- 1 = reservado antes de la última semana; 2 = en la última semana (el ritmo); lo que queda, después de la fecha de corte
      for v_bucket in 1..2 loop
        v_need := case v_seg when 'tour_operator' then case v_bucket when 1 then v_total else 0 end
                    when 'direct' then case v_bucket when 1 then round(v_total * 0.70) - round(v_total * 60 / 897.0) else round(v_total * 60 / 897.0) end
                    else case v_bucket when 1 then round(v_total * 0.40) - round(v_total * 45 / 449.0) else round(v_total * 45 / 449.0) end end;
        for r in select t.* from tmp_bookings t where t.segment = v_seg and t.bucket is null order by t.k, t.id loop
          exit when v_need = 0;
          v_n := r.check_out - r.check_in;
          if r.rooms * v_n <= v_need then
            update tmp_bookings set bucket = v_bucket where id = r.id; v_need := v_need - r.rooms * v_n;
          else
            -- la fila que cruza el corte se parte: primero habitaciones enteras; las noches que falten, de una habitación
            v_full := v_need / v_n; v_rem := v_need % v_n;
            if v_full > 0 then insert into tmp_bookings (src, segment, rooms, check_in, check_out, k, bucket) values (r.src, v_seg, v_full, r.check_in, r.check_out, r.k, v_bucket); end if;
            if v_rem > 0 then
              insert into tmp_bookings (src, segment, rooms, check_in, check_out, k, bucket) values (r.src, v_seg, 1, r.check_in, r.check_in + v_rem, r.k, v_bucket);
              insert into tmp_bookings (src, segment, rooms, check_in, check_out, k) values (r.src, v_seg, 1, r.check_in + v_rem, r.check_out, r.k);
            end if;
            v_full := r.rooms - v_full - case when v_rem > 0 then 1 else 0 end;
            if v_full > 0 then update tmp_bookings set rooms = v_full where id = r.id; else delete from tmp_bookings where id = r.id; end if;
            v_need := 0;
          end if;
        end loop;
      end loop;
    end loop;
    update tmp_bookings set booked = case when bucket = 1 then least(v_cut - 8, check_in - case segment when 'tour_operator' then 110 + k % 20 when 'direct' then 45 + k % 30 else 25 + k % 15 end)
      when bucket = 2 then v_cut - 7 + id % 7 else greatest(v_cut, check_in - case segment when 'direct' then 4 + k % 10 else 1 + k % 8 end) end, deposit = 0 where true;
    -- el depósito del bloque, entre las directas que ya estaban reservadas cuando se cobró
    for b in select s.id, s.deposit from erp.stays s where s.id in (select t.src from tmp_bookings t) and s.deposit > 0 loop
      select sum(t.rooms * (t.check_out - t.check_in)), max(t.id) into v_nights, v_n from tmp_bookings t where t.src = b.id and t.bucket is not null;
      update tmp_bookings t set deposit = round(b.deposit * t.rooms * (t.check_out - t.check_in) / v_nights, 2) where t.src = b.id and t.bucket is not null;
      select sum(t.deposit) into v_acc from tmp_bookings t where t.src = b.id;
      update tmp_bookings t set deposit = t.deposit + b.deposit - v_acc where t.id = v_n;
    end loop;
    -- la primera fila de cada bloque conserva su código; las demás llevan un número detrás
    for r in select t.*, row_number() over (partition by t.src order by (t.deposit > 0) desc, t.check_in, t.id) as pos from tmp_bookings t order by t.src, pos desc loop
      if r.pos = 1 then
        update erp.stays set rooms = r.rooms, check_in = r.check_in, check_out = r.check_out, booked_on = r.booked, deposit = r.deposit where id = r.src;
      else
        insert into erp.stays (company_id, code, segment, bundle_id, partner_id, check_in, check_out, rooms, price, tax_code, deposit, deposit_date, deposit_entry_id, deposit_invoice_id, status, invoice_id, applied_payment_id, booked_on, created_by)
        select s.company_id, s.code || '/' || lpad(r.pos::text, 2, '0'), s.segment, s.bundle_id, s.partner_id, r.check_in, r.check_out, r.rooms, s.price, s.tax_code, r.deposit,
               case when r.deposit > 0 then s.deposit_date end, case when r.deposit > 0 then s.deposit_entry_id end, case when r.deposit > 0 then s.deposit_invoice_id end, s.status, s.invoice_id, s.applied_payment_id, r.booked, s.created_by
        from erp.stays s where s.id = r.src;
      end if;
    end loop;
  end loop;
  -- las que no se parten (los que no se presentaron, la que cruza enero y las de fin de enero)
  update erp.stays set booked_on = check_in - 20 where company_id = e and code in ('NS-2601-1', 'NS-2601-2', 'DIR-2601-2', 'DIR-2601-3') and (booked_on is null or booked_on = check_in);
  update erp.stays set booked_on = least(coalesce(deposit_date, check_in), check_in) where company_id = e and booked_on is null;
end $$;

-- ¿Se pueden añadir las anulaciones y el cierre del 15 de julio? null si no es el caso del hotel
create or replace function erp.hotel_front_state(p_company uuid)
returns text language sql stable security definer set search_path = erp, public as $$
  select case when c.case_key is distinct from 'cardon_azul' or exists (select 1 from erp.case_loads l where l.company_id = c.id and l.next_month <= l.last_month) then null
              when exists (select 1 from erp.stays s where s.company_id = c.id and s.code = 'AN-2607-1') then 'done' else 'pending' end
  from erp.companies c where c.id = p_company;
$$;

-- El segundo paso del caso: las anulaciones de julio y los cierres del 14 y del 15. Sí crea asientos: por eso no va con la carga
create or replace function erp.hotel_front_case(p_company uuid)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare dir_p uuid; ota_p uuid; r record; v_till boolean := false; v_dept uuid; v_acc uuid; v_n int := 0;
begin
  if p_company is null or not erp.is_admin(p_company) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || p_company));
  if erp.hotel_front_state(p_company) is null then raise exception 'This step is only for the hotel case, once it is fully loaded'; end if;
  if erp.hotel_front_state(p_company) = 'done' then raise exception 'The cancellations and the close of 15 July are already in this company'; end if;
  perform erp.open_year_of(p_company, date '2026-07-15');
  select id into dir_p from erp.business_partners where company_id = p_company and name = 'Clientes directos (ficticios)';
  select id into ota_p from erp.business_partners where company_id = p_company and name = 'Clientes de la agencia online (ficticios)';
  -- el tercer trimestre ya está liquidado: los depósitos se cobran y se rectifican dentro de él, así que su IGIC no cambia
  perform set_config('erp.tax_settlement_engine', 'on', true);
  for r in select * from (values
      ('AN-2607-1', 'direct', dir_p, 'AD', date '2026-06-16', date '2026-07-20', date '2026-07-28', 1, 140, 336, date '2026-07-06'),
      ('AN-2607-2', 'direct', dir_p, 'AD', date '2026-06-17', date '2026-07-21', date '2026-07-29', 1, 140, 336, date '2026-07-08'),
      ('AN-2607-3', 'direct', dir_p, 'AD', date '2026-06-18', date '2026-07-23', date '2026-07-31', 1, 140, 336, date '2026-07-10'),
      ('AN-2607-4', 'direct', dir_p, 'AD', date '2026-06-18', date '2026-07-16', date '2026-07-24', 1, 140, 336, date '2026-07-13'),
      ('AN-2607-5', 'direct', dir_p, 'AD', date '2026-06-19', date '2026-07-22', date '2026-07-30', 1, 140, 336, date '2026-07-15'),
      ('AN-2607-6', 'online_agency', ota_p, 'SA', date '2026-06-16', date '2026-07-10', date '2026-07-14', 3, 130, 0, date '2026-07-07'),
      ('AN-2607-7', 'online_agency', ota_p, 'SA', date '2026-06-20', date '2026-07-24', date '2026-07-27', 6, 130, 0, date '2026-07-20'))
      t(code, segment, partner, bundle, booked, check_in, check_out, rooms, price, deposit, cancelled) order by t.cancelled loop
    perform erp.stay_cancel((erp.save_stay(jsonb_build_object('company_id', p_company, 'code', r.code, 'segment', r.segment, 'bundle', r.bundle, 'partner_id', r.partner, 'check_in', r.check_in, 'check_out', r.check_out,
      'rooms', r.rooms, 'price', r.price, 'booked_on', r.booked) || case when r.deposit > 0 then jsonb_build_object('deposit', r.deposit, 'deposit_date', '2026-07-01', 'bank_account_no', '57200001') else '{}'::jsonb end)->>'id')::uuid, r.cancelled);
    v_n := v_n + 1;
  end loop;
  perform set_config('erp.tax_settlement_engine', 'off', true);
  -- la caja del bar del 14 y del 15: solo en las empresas cargadas desde la v1.7.0, que ya venden 1.250,00 y 663,40 esos días
  if (select count(*) from erp.daily_sales d where d.company_id = p_company and (d.sale_date, d.total) in ((date '2026-07-14', 1250.00), (date '2026-07-15', 663.40))) = 2 then
    perform erp.save_daily_close(jsonb_build_object('company_id', p_company, 'date', '2026-07-14', 'card_fee_pct', 0.4));
    perform erp.save_daily_close(jsonb_build_object('company_id', p_company, 'date', '2026-07-15', 'card', 400, 'cash_counted', 213.40, 'bank_received', 1245));
    v_till := true;
    for r in select * from (values ('626', 'ADM', 'Servicios bancarios (comisiones de tarjeta)'), ('678', 'BAJ', 'Gastos excepcionales (descuadres de caja)')) q(prefix, dept, name) loop
      v_acc := erp.adjust_account(p_company, r.prefix, r.name);
      select id into v_dept from erp.departments where company_id = p_company and code = r.dept;
      insert into erp.account_departments (company_id, gl_account_id, department_id) select p_company, v_acc, v_dept where v_dept is not null on conflict do nothing;
    end loop;
  end if;
  return jsonb_build_object('cancelled', v_n, 'till', v_till);
end $$;

-- Julio: el bar vende 1.250,00 el día 14 y 663,40 el 15 (con IGIC). El total del mes, y lo vendido hasta el día 14, no cambian
CREATE OR REPLACE FUNCTION erp.hotel_case_month(e uuid, m integer, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  k jsonb := erp.hotel_case_data(); nn jsonb; nx jsonb; v_from date; v_to date; v_days int; v_next date;
  n_to int; n_ota int; n_dir int; n_tot int; v_dir_next int;
  to_p uuid; dir_p uuid; ota_p uuid; agency uuid; food uuid; services uuid; power uuid; insurer uuid;
  d date; v_mk int; r record; v_ids uuid[]; v_bar numeric; v_bar_day numeric; v_day int := 0; v_fb numeric; v_cons numeric;
  v_lines jsonb; v_cons_lines jsonb; v_pct numeric; f uuid; i int; v_gross numeric; v_ss numeric; v_gt numeric := 0; v_st numeric := 0;
  v_irpf numeric; v_ssw numeric; v_due numeric;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  v_from := make_date(2026, m, 1); v_to := (v_from + interval '1 month')::date - 1; v_days := v_to - v_from + 1; v_next := v_to + 1;
  nn := erp.hotel_case_nights(2026, m);
  n_to := (nn->>'tour_operator')::int; n_ota := (nn->>'online_agency')::int; n_dir := (nn->>'direct')::int; n_tot := (nn->>'total')::int;
  nx := erp.hotel_case_nights(extract(year from v_next)::int, extract(month from v_next)::int);
  v_dir_next := (nx->>'direct')::int - case when m = 1 then 2 else 0 end;   -- en febrero, 2 noches son de la estancia que cruza el mes
  select id into to_p     from erp.business_partners where company_id = e and vat_registration_no = 'B38221008';
  select id into agency   from erp.business_partners where company_id = e and vat_registration_no = 'B38221016';
  select id into food     from erp.business_partners where company_id = e and vat_registration_no = 'B38221024';
  select id into services from erp.business_partners where company_id = e and vat_registration_no = 'B38221032';
  select id into power    from erp.business_partners where company_id = e and vat_registration_no = 'B38221040';
  select id into insurer  from erp.business_partners where company_id = e and vat_registration_no = 'A38221057';
  select id into dir_p    from erp.business_partners where company_id = e and name = 'Clientes directos (ficticios)';
  select id into ota_p    from erp.business_partners where company_id = e and name = 'Clientes de la agencia online (ficticios)';
  select coalesce(max(j.entry_no), 0) into v_mk from erp.journal_entries j join erp.fiscal_years fy on fy.id = j.fiscal_year_id
  where fy.company_id = e and fy.year = 2026;

  -- Las estancias del mes (bloques de habitaciones). Las directas que ocupan todo el mes se reservaron el mes anterior.
  if m = 1 then
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'TO-2601-1', 'segment', 'tour_operator', 'bundle', 'TI',
      'partner_id', to_p, 'check_in', '2026-01-01', 'check_out', '2026-02-01', 'rooms', 40, 'price', 180));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'OTA-2601-1', 'segment', 'online_agency', 'bundle', 'SA',
      'partner_id', ota_p, 'check_in', '2026-01-01', 'check_out', '2026-02-01', 'rooms', 15, 'price', 130));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-2601-1', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-01', 'check_out', '2026-01-29', 'rooms', 30, 'price', 140, 'deposit', 15000));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-2601-2', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-29', 'check_out', '2026-02-01', 'rooms', 29, 'price', 140, 'deposit', 4748));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-2601-3', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-29', 'check_out', '2026-02-03', 'rooms', 1, 'price', 140,
      'note', 'Estancia que cruza el mes: 3 noches en enero y 2 en febrero'));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'NS-2601-1', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-10', 'check_out', '2026-01-13', 'rooms', 1, 'price', 140, 'deposit', 126));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'NS-2601-2', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-20', 'check_out', '2026-01-23', 'rooms', 1, 'price', 140, 'deposit', 126));
  else
    perform erp.hotel_case_blocks(e, v_from, v_days, 'tour_operator', 'TO', to_p, 'TI', (k->>'price_to')::numeric, n_to, true);
    perform erp.hotel_case_blocks(e, v_from, v_days, 'online_agency', 'OTA', ota_p, 'SA', (k->>'price_ota')::numeric, n_ota, true);
    perform erp.hotel_case_blocks(e, v_from, v_days, 'direct', 'DIR', dir_p, 'AD', (k->>'price_direct')::numeric,
      n_dir - case when m = 2 then 2 else 0 end, false);
  end if;

  for d in select g::date from generate_series(v_from, v_to, interval '1 day') g loop
    -- lo que vence hoy: el cobro del turoperador (60 días) y el pago de la cocina (30 días)
    for r in select i2.id, i2.partner_id, i2.invoice_type, i2.total_amount from erp.invoices i2
             where i2.company_id = e and i2.document_kind = 'invoice' and i2.due_date = d and i2.partner_id in (to_p, food)
               and not exists (select 1 from erp.payment_applications a where a.invoice_id = i2.id and a.unapplied_on is null)
             order by i2.invoice_no loop
      perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', case r.invoice_type when 'sale' then 'collection' else 'payment' end,
        'partner_id', r.partner_id, 'payment_date', d, 'cash_account_no', '57200001',
        'applications', jsonb_build_array(jsonb_build_object('invoice_id', r.id, 'amount', r.total_amount))));
      v_mk := erp.retail_case_mark(e, case r.invoice_type when 'sale' then 4 else 13 end, v_mk);
    end loop;
    -- 7. Enero: dos clientes no se presentan
    for r in select s.id from erp.stays s where s.company_id = e and s.code like 'NS-%' and s.check_in = d and s.status = 'reserved' loop
      perform erp.stay_no_show(r.id, d);
      v_mk := erp.retail_case_mark(e, 7, v_mk);
    end loop;
    -- 3. El día 15 entran los depósitos de las reservas directas del mes siguiente
    if extract(day from d) = 15 then
      perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-' || to_char(v_next, 'YYMM') || '-1', 'segment', 'direct',
        'bundle', 'AD', 'partner_id', dir_p, 'check_in', v_next, 'check_out', (v_next + interval '1 month')::date,
        'rooms', v_dir_next / (nx->>'days')::int, 'price', (k->>'price_direct')::numeric,
        'deposit', (k->>'deposits_next')::numeric, 'deposit_date', d, 'bank_account_no', '57200001'));
      v_mk := erp.retail_case_mark(e, 3, v_mk);
    end if;
    -- 5 y 6. Las salidas de los clientes directos y de la agencia online (pagan al salir); las que salen el día 1 del mes
    -- siguiente se facturan el último día
    for r in select s.id, s.segment from erp.stays s where s.company_id = e and s.partner_id in (dir_p, ota_p) and s.status in ('reserved', 'in_house')
               and (s.check_out = d or (d = v_to and s.check_out = v_next)) order by s.code loop
      perform erp.stay_checkout(jsonb_build_object('stay_id', r.id, 'date', d, 'bank_account_no', '57200001'));
      v_mk := erp.retail_case_mark(e, case when r.segment = 'direct' then 5 else 6 end, v_mk);
    end loop;
    -- 9. La caja del bar y del restaurante (con tarjeta; el último día se lleva el redondeo)
    v_day := v_day + 1;
    v_bar := round((k->>'bar')::numeric * n_tot / (k->>'base_nights')::numeric, 2);
    v_bar_day := case when v_day = v_days then v_bar - round(v_bar / v_days, 2) * (v_days - 1) else round(v_bar / v_days, 2) end;
    -- v1.7.0: en julio, el día 14 cobra 1.250,00 y el 15, 663,40 (con IGIC). Lo vendido hasta el 14 y el total del mes no cambian
    if m = 7 then v_bar_day := case when v_day <= 12 then 513.30 when v_day = 13 then 514.28 when v_day = 14 then 1168.22 when v_day = 15 then 620 when v_day <= 30 then 556.44 else 556.01 end; end if;
    perform erp.post_daily_sales(jsonb_build_object('company_id', e, 'date', d, 'tickets', 60,
      'lines', jsonb_build_array(jsonb_build_object('family', 'COC', 'base', v_bar_day)),
      'cash', 0, 'card', v_bar_day + round(v_bar_day * 0.07, 2), 'card_fee_pct', 0, 'bank_account_no', '57200001', 'cash_account_no', '57000001'));
    v_mk := erp.retail_case_mark(e, 9, v_mk);
    -- 15. El 20 del mes siguiente al trimestre: modelos 420 y 111
    if extract(day from d) = 20 and m in (4, 7, 10) then
      v_due := erp.case_balance(e, '4750', d);
      if v_due > 0 then
        perform erp.case_entry(e, d, 'Pago del modelo 420 · ' || (m / 3) || 'T',
          jsonb_build_array(jsonb_build_array('4750', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
      end if;
      v_due := erp.case_balance(e, '4751', d);
      if v_due > 0 then
        perform erp.case_entry(e, d, 'Pago del modelo 111 · ' || (m / 3) || 'T',
          jsonb_build_array(jsonb_build_array('4751', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
      end if;
      v_mk := erp.retail_case_mark(e, 15, v_mk);
    end if;
  end loop;

  -- 4. El turoperador: una factura al mes con todas sus estancias (cobra a 60 días)
  select array_agg(s.id order by s.code) into v_ids from erp.stays s
  where s.company_id = e and s.partner_id = to_p and s.status in ('reserved', 'in_house') and s.check_out <= v_next;
  if v_ids is not null then
    perform erp.stay_checkout(jsonb_build_object('stay_ids', to_jsonb(v_ids), 'date', v_to, 'collect', false));
    v_mk := erp.retail_case_mark(e, 4, v_mk);
  end if;
  -- 8. Lo dormido y no facturado (la estancia que cruza enero)
  perform erp.stay_month_end(e, 2026, m);
  v_mk := erp.retail_case_mark(e, 8, v_mk);
  -- 6. La comisión de la agencia online (18 % de lo vendido por ella en el mes)
  f := erp.case_invoice(e, 'purchase', agency, v_to, 'COM-' || to_char(v_to, 'MM'), 'Comisión de la agencia online',
         jsonb_build_array(jsonb_build_object('account_no', '62300001',
           'amount', round(n_ota * (k->>'price_ota')::numeric * (k->>'ota_fee_pct')::numeric / 100, 2), 'tax_code', 'IGIC7')));
  perform erp.case_payment(e, 'payment', agency, v_to, f);
  v_mk := erp.retail_case_mark(e, 6, v_mk);
  -- 10. Servicios, energía, seguros y tributos
  f := erp.case_invoice(e, 'purchase', services, v_to, 'SER-' || to_char(v_to, 'MM'), 'Lavandería, amenities, menaje, administración, publicidad y materiales',
         jsonb_build_array(jsonb_build_object('account_no', '62900001', 'amount', 6000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '60200001', 'amount', n_tot, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62900002', 'amount', 2000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62900003', 'amount', 4000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62700002', 'amount', 6000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62200001', 'amount', 5000, 'tax_code', 'IGIC7')));
  perform erp.case_payment(e, 'payment', services, v_to, f);
  f := erp.case_invoice(e, 'purchase', power, v_to, 'ENE-' || to_char(v_to, 'MM'), 'Energía del hotel',
         '[{"account_no": "62800001", "amount": 22000, "tax_code": "IGIC3"}]');
  perform erp.case_payment(e, 'payment', power, v_to, f);
  f := erp.case_invoice(e, 'purchase', insurer, v_to, 'SEG-' || to_char(v_to, 'MM'), 'Seguro del hotel',
         '[{"account_no": "62500001", "amount": 2000, "tax_code": "IGIC_E"}]');
  perform erp.case_payment(e, 'payment', insurer, v_to, f);
  perform erp.case_entry(e, v_to, 'Tributos locales de ' || to_char(v_to, 'MM/YYYY'), '[["63100001", 1000, 0], ["57200001", 0, 1000]]');
  v_mk := erp.retail_case_mark(e, 10, v_mk);
  -- 11. La nómina, por departamentos (el coste de personal incluye la Seguridad Social de la empresa: el 24 %)
  v_lines := '[]'::jsonb;
  for i in 1..5 loop
    v_ss := round((k->'personal'->>(i - 1))::numeric * 0.24, 2); v_gross := (k->'personal'->>(i - 1))::numeric - v_ss;
    v_gt := v_gt + v_gross; v_st := v_st + v_ss;
    v_lines := v_lines || jsonb_build_array(jsonb_build_array('6400000' || i, v_gross, 0), jsonb_build_array('6420000' || i, v_ss, 0));
  end loop;
  v_irpf := round(v_gt * 0.15, 2); v_ssw := round(v_gt * 0.0635, 2);
  v_lines := v_lines || jsonb_build_array(jsonb_build_array('4751', 0, v_irpf), jsonb_build_array('47600001', 0, v_st + v_ssw),
                                          jsonb_build_array('46500001', 0, v_gt - v_irpf - v_ssw));
  perform erp.case_entry(e, v_to, 'Nómina de ' || to_char(v_to, 'MM/YYYY') || ' por departamentos (asiento resumen)', v_lines);
  perform erp.case_entry(e, v_to, 'Pago de la nómina de ' || to_char(v_to, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('46500001', v_gt - v_irpf - v_ssw, 0), jsonb_build_array('57200001', 0, v_gt - v_irpf - v_ssw)));
  if m > 1 then
    perform erp.case_entry(e, v_to, 'Pago de la Seguridad Social de ' || to_char(v_from - 1, 'MM/YYYY'),
      jsonb_build_array(jsonb_build_array('47600001', v_st + v_ssw, 0), jsonb_build_array('57200001', 0, v_st + v_ssw)));
  end if;
  v_mk := erp.retail_case_mark(e, 11, v_mk);
  -- 12. El consumo interno de cocina (en «hasta el cierre», el de diciembre lo haces tú)
  v_cons_lines := '[]'::jsonb; v_cons := 0;
  for i in 1..5 loop
    v_cons_lines := v_cons_lines || jsonb_build_object('department', k->'dept'->>(i - 1), 'kind', 'staff_meals',
      'amount', (k->>'meal')::numeric * (k->'staff'->>(i - 1))::int * v_days);
    v_cons := v_cons + (k->>'meal')::numeric * (k->'staff'->>(i - 1))::int * v_days;
  end loop;
  v_cons_lines := v_cons_lines || jsonb_build_object('department', 'COM', 'kind', 'invitations', 'amount', (k->>'invitations')::numeric);
  v_cons := v_cons + (k->>'invitations')::numeric;
  if m < 12 or p_mode = 'full' then
    perform erp.post_internal_consumption(jsonb_build_object('company_id', e, 'date', v_to, 'source_account_no', '60000001', 'lines', v_cons_lines));
    v_mk := erp.retail_case_mark(e, case when m = 12 then 17 else 12 end, v_mk);
  end if;
  -- 13. La compra de cocina del mes: el coste de lo vendido (30 %; 36 % en julio) + el consumo interno (las existencias
  -- no varían). Se paga a 30 días.
  select coalesce(sum(l.credit - l.debit), 0) into v_fb from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between v_from and v_to and g.account_no = '70500002';
  v_pct := (k->'fb_cost_pct'->>(m - 1))::numeric;
  f := erp.case_invoice(e, 'purchase', food, v_to, 'COC-' || to_char(v_to, 'MM'), 'Compras de cocina y bar',
         jsonb_build_array(jsonb_build_object('account_no', '60000001', 'amount', round(v_fb * v_pct / 100, 2) + v_cons, 'tax_code', 'IGIC3')));
  perform erp.post_goods_count(e, 2026, m, '[{"family": "COC", "final_value": 8000}]');
  v_mk := erp.retail_case_mark(e, case when m = 7 then 16 else 13 end, v_mk);
  -- 14. Amortización e intereses (por debajo del GOP)
  perform erp.case_entry(e, v_to, 'Amortización de ' || to_char(v_to, 'MM/YYYY'), '[["68100001", 40000, 0], ["28110001", 0, 10000], ["28150001", 0, 30000]]');
  perform erp.case_entry(e, v_to, 'Intereses del préstamo de ' || to_char(v_to, 'MM/YYYY'), '[["66230001", 8000, 0], ["57200001", 0, 8000]]');
  v_mk := erp.retail_case_mark(e, 14, v_mk);
  if m in (3, 6, 9) or (m = 12 and p_mode = 'full') then   -- en «hasta el cierre», el IGIC del 4.º trimestre también es tuyo
    perform erp.post_tax_settlement(e, 'IGIC', 2026, m / 3);
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;
end $function$;
CREATE OR REPLACE FUNCTION erp.flash_case_fill(p_company uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_case text; x record; v_id uuid;
begin
  select case_key into v_case from erp.companies where id = p_company;
  if v_case is null or exists (select 1 from erp.case_loads l where l.company_id = p_company and l.next_month <= l.last_month) then return false; end if;
  if v_case = 'salsas_laurisilva' then perform erp.flash_case_salsas(p_company); perform erp.capacity_case_salsas(p_company);   -- v1.0.0
    return exists (select 1 from erp.operating_plan_lines where company_id = p_company and year = 2027 and month = 3); end if;
  if v_case = 'cardon_azul' then perform erp.recipe_case_cardon(p_company); perform erp.hotel_case_bookings(p_company); end if;   -- v1.6.0 y v1.7.0
  if v_case = 'mareta_alta' then perform erp.capacity_case_mareta(p_company); end if;   -- v1.0.0
  if exists (select 1 from erp.budget_models where company_id = p_company and year = 2026) then return true; end if;
  select * into x from erp.flash_case_plan(v_case);
  if x.engine is null then return false; end if;
  insert into erp.budget_models (company_id, year, engine, assumptions, purpose, daily) values (p_company, 2026, x.engine, x.assumptions, 'daily', x.daily) returning id into v_id;
  perform erp.budget_model_fill(v_id);
  delete from erp.budget_cash_lines where model_id = v_id;   -- es la base del plan diario: no tiene tesorería ni balance
  return true;
end $function$;

-- ---------------------------------------------------------------------
-- 8b) Borrar una empresa que ha descontado un anticipo en una factura (hasta ahora daba error)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION erp.purge_company_step(p_company uuid, p_batch integer DEFAULT 5000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_ids  uuid[];
  v_left int;
begin
  perform set_config('erp.deleting_company', 'on', true);   -- solo dura esta transacción

  -- Documentos que apuntan a asientos (en la primera tanda; en las siguientes ya no hay nada)
  delete from erp.subsequent_events      where company_id = p_company;   -- v0.98.0
  delete from erp.prior_period_adjustments where company_id = p_company; -- v0.98.0 (lo imputado y el cambio de método, en cascada)
  delete from erp.related_party_operations where company_id = p_company; -- v0.98.0
  delete from erp.related_parties        where company_id = p_company;   -- v0.98.0
  delete from erp.cost_months            where company_id = p_company;   -- v0.72.0 (el parte y la valoración, en cascada)
  delete from erp.cost_centers           where company_id = p_company;   -- v0.72.0
  delete from erp.cost_products          where company_id = p_company;   -- v0.72.0
  delete from erp.grants                 where company_id = p_company;   -- v0.44.0 (sus movimientos, en cascada)
  delete from erp.loans                  where company_id = p_company;   -- v0.43.0 (su cuadro y sus movimientos, en cascada)
  delete from erp.equity_operations      where company_id = p_company;   -- v0.42.0
  delete from erp.corporate_tax_returns  where company_id = p_company;   -- v0.41.0 (sus ajustes, en cascada)
  delete from erp.payroll_runs           where company_id = p_company;   -- v0.38.0 (las nóminas de cada empleado, en cascada)
  delete from erp.employees              where company_id = p_company;   -- v0.38.0
  delete from erp.inventory_counts       where company_id = p_company;   -- v0.37.0 (sus líneas, en cascada)
  delete from erp.provision_movements    where company_id = p_company;   -- v0.37.0
  delete from erp.provisions             where company_id = p_company;   -- v0.37.0
  delete from erp.receivable_writeoffs   where company_id = p_company;   -- v0.36.0 (antes que los pagos)
  delete from erp.receivable_impairments where company_id = p_company;   -- v0.36.0
  delete from erp.accruals               where company_id = p_company;   -- v0.36.0
  delete from erp.asset_depreciations where company_id = p_company;
  delete from erp.fixed_assets    where company_id = p_company;
  delete from erp.bank_statements where company_id = p_company;   -- 0105 (sus líneas y parejas, en cascada; apuntan a apuntes)
  delete from erp.cash_transfers  where company_id = p_company;   -- v0.62.0 (apuntan a asientos)
  delete from erp.memory_notes    where company_id = p_company;   -- 0110
  delete from erp.bills           where company_id = p_company;   -- 0106 (sus pasos, en cascada; antes que los pagos)
  delete from erp.bill_remittances where company_id = p_company;  -- 0106
  delete from erp.payments        where company_id = p_company;   -- sus aplicaciones, en cascada
  delete from erp.year_closings   where company_id = p_company;
  delete from erp.pro_rata        where company_id = p_company;
  delete from erp.tax_settlements where company_id = p_company;
  delete from erp.invoice_lines   where company_id = p_company;   -- v1.7.0: antes que las facturas, porque la que descuenta un anticipo apunta a otra
  delete from erp.invoices        where company_id = p_company;   -- sus líneas, en cascada

  -- Tanda de asientos (los más recientes primero) + su pareja de anulación
  with b as (
    select id, reversal_of, reversed_by from erp.journal_entries
    where company_id = p_company
    order by posting_date desc, entry_no desc nulls first
    limit greatest(p_batch, 1)
  )
  select array_agg(distinct x) into v_ids
  from (select id from b
        union all select reversal_of from b where reversal_of is not null
        union all select reversed_by from b where reversed_by is not null) s(x);

  if v_ids is not null then
    delete from erp.journal_lines   where entry_id = any (v_ids);
    delete from erp.journal_entries where id = any (v_ids);
  end if;

  select count(*)::int into v_left from erp.journal_entries where company_id = p_company;
  if v_left = 0 then
    delete from erp.import_lines where company_id = p_company;
    delete from erp.companies    where id = p_company;
  end if;

  perform set_config('erp.deleting_company', 'off', true);
  return v_left;
end $function$
;

-- ---------------------------------------------------------------------
-- 9) Permisos y casos ya cargados
-- ---------------------------------------------------------------------
revoke all on function erp.booking_curve_at(uuid, text, int), erp.plan_nights(uuid, int, int), erp.stay_policy_of(uuid), erp.hotel_front_state(uuid), erp.hotel_case_bookings(uuid) from public, anon, authenticated;
revoke all on function erp.booking_forecast(numeric, numeric), erp.on_the_books(uuid, date, date), erp.booking_screen(uuid, date, date), erp.save_booking_curve(jsonb), erp.save_stay_policy(jsonb), erp.stay_cancel_preview(uuid, date),
  erp.stay_cancel(uuid, date), erp.forecast_to_operations(uuid, date, date), erp.save_operation_forecast(jsonb), erp.delete_operation_forecast(uuid, date), erp.daily_close(uuid, date), erp.save_daily_close(jsonb), erp.hotel_front_case(uuid) from public, anon;
grant execute on function erp.booking_forecast(numeric, numeric), erp.on_the_books(uuid, date, date), erp.booking_screen(uuid, date, date), erp.save_booking_curve(jsonb), erp.save_stay_policy(jsonb), erp.stay_cancel_preview(uuid, date),
  erp.stay_cancel(uuid, date), erp.forecast_to_operations(uuid, date, date), erp.save_operation_forecast(jsonb), erp.delete_operation_forecast(uuid, date), erp.daily_close(uuid, date), erp.save_daily_close(jsonb), erp.hotel_front_case(uuid) to authenticated;

-- Los hoteles del caso que ya están cargados: se les ponen las fechas de reserva y las proporciones (ningún asiento)
do $$ declare c record; begin
  for c in select x.id, x.name, (select u.user_id from erp.company_users u where u.company_id = x.id and u.role = 'admin' order by u.user_id limit 1) as admin
           from erp.companies x where x.case_key = 'cardon_azul' order by x.id loop
    begin
      perform set_config('request.jwt.claim.sub', coalesce(c.admin::text, ''), true);
      perform erp.flash_case_fill(c.id);
    exception when others then raise warning 'Reservas de %: %', c.name, sqlerrm; end;
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
end $$;
