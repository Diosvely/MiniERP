-- =====================================================================
-- 0146 · v1.10.0 · HOTEL III-c: NÓMINA DE HOSTELERÍA Y CONTRATO FIJO DISCONTINUO (ADR 0121)
-- ---------------------------------------------------------------------
-- Diseño v1.10.0 (26-12-2026). Criterios AF-152: todos pendientes de validar por Diosvely.
--   · FIJO DISCONTINUO (employees.contract_type = 'fixed_discontinuous', art. 16 ET): indefinido, con periodos de actividad y de
--     inactividad (erp.activity_periods). erp.call_up llama por orden de antigüedad y deja constancia; erp.end_activity pasa a
--     inactividad; erp.cancel_call_up anula un llamamiento sin borrarlo.
--   · NÓMINA: solo los días de actividad (el mes sale en proporción si empieza o acaba a mitad). En inactividad no hay nómina.
--   · ANTIGÜEDAD (erp.seniority): la de toda la relación y, aparte, los días trabajados, que son los de la indemnización.
--   · CONVENIO: las tablas de la 0116 (labor_agreements y agreement_groups) ya son el convenio por año y sus niveles. Aquí se
--     amplían con la marca «tabla de laboratorio» o «tabla oficial», su referencia, la vigencia, las horas y el nivel.
--   · MANUTENCIÓN EN ESPECIE (erp.in_kind_settings): dos casillas, si tributa y si cotiza. No es dinero: solo cambia las bases.
--   · CAPACIDAD (0139): un fijo discontinuo solo cuenta en sus periodos de actividad. La salida B, en su puesto, es llamar a la bolsa en vez de contratar un temporal.
--     Una persona puede llevar sus horas al mes (un hotel abre todos los días, pero cada persona no trabaja todos).
--   · CASO HOTEL CARDÓN AZUL: el departamento de pisos pasa a personas en un paso aparte (erp.hotel_payroll_case). Cada mes, lo
--     que suman esas nóminas sale del asiento resumen: ninguna cuenta cambia de saldo, ningún día.
-- Pruebas: fase 130. Las fases 1 a 129 no cambian. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
alter table erp.employees drop constraint if exists employees_contract_type_check;
alter table erp.employees add constraint employees_contract_type_check check (contract_type in ('indefinite', 'temporary', 'fixed_discontinuous'));

-- Un periodo de actividad: el llamamiento, cuándo empieza y cuándo acaba. Sin fecha de fin, sigue hasta que se acabe
create table if not exists erp.activity_periods (
  id            uuid primary key default gen_random_uuid(),
  company_id    uuid not null references erp.companies (id) on delete cascade,
  employee_id   uuid not null references erp.employees (id) on delete cascade,
  notice_date   date not null,                                                    -- el día del llamamiento, por escrito (art. 16.3 ET)
  start_date    date not null,
  end_date      date,
  status        text not null default 'called' check (status in ('called', 'ended', 'cancelled')),
  out_of_order  boolean not null default false,                                   -- se llamó antes que a alguien con más antigüedad
  created_by    uuid default auth.uid(),
  created_at    timestamptz not null default now(),
  check (notice_date <= start_date),
  check (end_date is null or end_date >= start_date),
  check (status <> 'ended' or end_date is not null)
);
comment on table erp.activity_periods is 'Activity periods of fixed discontinuous workers: call-up notice, start, end and status. Outside them there is no payroll';
create index if not exists activity_periods_company_idx on erp.activity_periods (company_id);
create index if not exists activity_periods_employee_idx on erp.activity_periods (employee_id, start_date);
create index if not exists activity_periods_user_idx on erp.activity_periods (created_by);

-- La manutención en especie: cuánto vale al mes y si tributa o cotiza
create table if not exists erp.in_kind_settings (
  company_id         uuid primary key references erp.companies (id) on delete cascade,
  meals_month        numeric(15, 2) not null default 0 check (meals_month >= 0),
  meals_taxable      boolean not null default false,                              -- art. 42.3 LIRPF: comedor de empresa (pendiente de validar)
  meals_contributes  boolean not null default true                                -- art. 147 LGSS (pendiente de validar)
);
comment on table erp.in_kind_settings is 'Meals in kind per company: monthly value and whether they are taxed (IRPF) and contribute (Social Security)';

do $$ declare t text; begin
  foreach t in array array['activity_periods', 'in_kind_settings'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- El convenio (0116), con su marca: de laboratorio (importes ficticios) u oficial (leída en el boletín, con su número)
alter table erp.labor_agreements add column if not exists table_kind text not null default 'lab';
alter table erp.labor_agreements add column if not exists official_ref text;
alter table erp.labor_agreements add column if not exists valid_from date;
alter table erp.labor_agreements add column if not exists valid_to date;
alter table erp.labor_agreements add column if not exists weekly_hours numeric(4, 2);
alter table erp.labor_agreements drop constraint if exists labor_agreements_table_check;
alter table erp.labor_agreements add constraint labor_agreements_table_check check (
  table_kind in ('lab', 'official') and (table_kind = 'lab' or length(btrim(coalesce(official_ref, ''))) between 3 and 200)
  and (valid_to is null or valid_from is null or valid_to >= valid_from) and (weekly_hours is null or weekly_hours between 1 and 40));   -- art. 34.1 ET: 40 h de media, como mucho
comment on column erp.labor_agreements.table_kind is 'lab: fictitious amounts; official: read in the official gazette (official_ref)';
alter table erp.agreement_groups add column if not exists area text check (length(area) <= 80);
alter table erp.agreement_groups add column if not exists level text check (length(level) <= 80);

alter table erp.payslip_lines drop constraint if exists payslip_lines_section_check;
alter table erp.payslip_lines add constraint payslip_lines_section_check
  check (section in ('earning', 'accrual', 'extra_paid', 'indemnity', 'in_kind', 'base', 'employee', 'irpf', 'employer'));

-- Las horas al mes de una persona. Vacío: los días laborables del calendario por sus horas al día, como hasta ahora
alter table erp.workforce_people add column if not exists month_hours numeric(6, 2) check (month_hours > 0 and month_hours <= 250);
comment on column erp.workforce_people.month_hours is 'Hours per full month, for businesses open every day (nobody works every day). Empty: working days of the calendar x hours_day';

-- ---------------------------------------------------------------------
-- 2) Los periodos de actividad
-- ---------------------------------------------------------------------
-- Los días de actividad entre dos fechas. Quien no es fijo discontinuo está activo todos los días de su contrato
create or replace function erp.activity_days(p_employee uuid, p_from date, p_to date)
returns int language sql stable set search_path = erp, public as $$
  select case when e.contract_type <> 'fixed_discontinuous' then greatest(least(p_to, coalesce(e.end_date, p_to)) - greatest(p_from, e.hire_date) + 1, 0)
              else coalesce((select sum(greatest(least(p_to, coalesce(a.end_date, p_to), coalesce(e.end_date, p_to)) - greatest(p_from, a.start_date, e.hire_date) + 1, 0))
                             from erp.activity_periods a where a.employee_id = e.id and a.status <> 'cancelled'), 0)::int end
  from erp.employees e where e.id = p_employee;
$$;

-- Los meses del año en que cobra (para la previsión del IRPF): los de un fijo discontinuo, los de sus llamamientos (interna)
create or replace function erp.irpf_months(e erp.employees, p_year int, p_from int, p_to int)
returns numeric language sql stable set search_path = erp, public as $$
  select case when e.contract_type <> 'fixed_discontinuous' then erp.irpf_active_months(e.hire_date, e.end_date, p_year, p_from, p_to)
    else coalesce((select sum(case when q.d = q.n then 1 else round(q.d::numeric / q.n, 4) end)
      from (select erp.activity_days(e.id, make_date(p_year, m, 1), (make_date(p_year, m, 1) + interval '1 month')::date - 1) as d,
                   extract(day from make_date(p_year, m, 1) + interval '1 month - 1 day')::int as n from generate_series(greatest(p_from, 1), least(p_to, 12)) m) q), 0) end;
$$;

-- La prorrata de un mes por sus días (la misma fórmula, en src/seasonal.js)
create or replace function erp.month_share(p_amount numeric, p_days int, p_month_days int)
returns numeric language sql immutable set search_path = erp, public as $$
  select case when p_days >= p_month_days then p_amount else round(p_amount * p_days / p_month_days, 2) end;
$$;

-- LA BOLSA: a quién le toca para un periodo, por orden de antigüedad. Solo quien está libre todos esos días
create or replace function erp.call_up_queue(p_company uuid, p_date date, p_end date default null, p_group text default null)
returns table (rank int, employee_id uuid, code text, name text, seniority_date date, agreement_group text)
language plpgsql stable security definer set search_path = erp, public as $$
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_date is null then raise exception 'Choose the day'; end if;
  return query select (row_number() over (order by coalesce(e.seniority_date, e.hire_date), e.code))::int, e.id, e.code, e.name, coalesce(e.seniority_date, e.hire_date), e.agreement_group
  from erp.employees e where e.company_id = p_company and e.contract_type = 'fixed_discontinuous' and e.hire_date <= p_date and coalesce(e.end_date, 'infinity') >= coalesce(p_end, p_date)
    and (p_group is null or e.agreement_group = p_group)
    and not exists (select 1 from erp.activity_periods a where a.employee_id = e.id and a.status <> 'cancelled' and a.start_date <= coalesce(p_end, 'infinity') and coalesce(a.end_date, 'infinity') >= p_date);
end $$;

-- EL LLAMAMIENTO: a una persona o, sin ella, a las p_number de más antigüedad de la bolsa. Todo o nada
create or replace function erp.call_up(p_company uuid, p_employee uuid, p_date date, p_number int default 1, p_end date default null, p_notice date default null, p_group text default null)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare v_notice date := coalesce(p_notice, least(current_date, p_date)); v_n int := coalesce(p_number, 1); v_free int; r record; v_out jsonb := '[]'; v_id uuid; v_run date;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to register payroll in this company'; end if;
  if p_date is null then raise exception 'Choose the day'; end if;
  if v_notice > p_date then raise exception 'The call-up notice goes before the start of the activity'; end if;
  if p_end < p_date then raise exception 'The end date is before the start date'; end if;
  if v_n < 1 then raise exception 'Choose how many people to call'; end if;
  perform pg_advisory_xact_lock(hashtext('call_up/' || p_company));
  select max(x.period) into v_run from erp.payroll_runs x where x.company_id = p_company and x.status = 'posted' and x.kind = 'monthly' and x.period >= p_date;
  if v_run is not null then raise exception 'The payroll of % is already posted: the activity cannot change up to that month', to_char(v_run, 'MM/YYYY'); end if;
  if p_employee is not null then
    if not exists (select 1 from erp.employees where id = p_employee and company_id = p_company and contract_type = 'fixed_discontinuous') then raise exception 'This person is not a fixed discontinuous worker'; end if;
    p_group := (select agreement_group from erp.employees where id = p_employee);   -- el orden se mira entre los de su puesto
    if not exists (select 1 from erp.call_up_queue(p_company, p_date, p_end, p_group) q where q.employee_id = p_employee) then raise exception 'This person is already active on those days'; end if;
    v_n := 1;
  else
    select count(*) into v_free from erp.call_up_queue(p_company, p_date, p_end, p_group);
    if v_free < v_n then raise exception 'Only % people are free in the pool for those days', v_free; end if;
  end if;
  for r in select q.* from erp.call_up_queue(p_company, p_date, p_end, p_group) q where p_employee is null and q.rank <= v_n or q.employee_id = p_employee order by q.rank loop
    insert into erp.activity_periods (company_id, employee_id, notice_date, start_date, end_date, out_of_order) values (p_company, r.employee_id, v_notice, p_date, p_end, r.rank > v_n) returning id into v_id;
    v_out := v_out || jsonb_build_object('id', v_id, 'employee_id', r.employee_id, 'code', r.code, 'name', r.name, 'seniority_date', r.seniority_date, 'out_of_order', r.rank > v_n);
  end loop;
  return jsonb_build_object('notice', v_notice, 'start', p_date, 'end', p_end, 'people', v_out);
end $$;

-- FIN DE LA ACTIVIDAD: pasa a inactividad el día siguiente. No es un despido
create or replace function erp.end_activity(p_employee uuid, p_date date)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare e erp.employees; a erp.activity_periods; v_run date;
begin
  select * into e from erp.employees where id = p_employee;
  if e.id is null or not erp.can_write(e.company_id) then raise exception 'No permission to register payroll in this company'; end if;
  if p_date is null then raise exception 'Choose the day'; end if;
  perform pg_advisory_xact_lock(hashtext('call_up/' || e.company_id));
  select * into a from erp.activity_periods x where x.employee_id = p_employee and x.status <> 'cancelled' and x.start_date <= p_date order by x.start_date desc limit 1;
  if a.id is null or a.status = 'ended' then raise exception 'This person has no activity to end on that day'; end if;
  if exists (select 1 from erp.activity_periods x where x.employee_id = p_employee and x.status <> 'cancelled' and x.id <> a.id and x.start_date > a.start_date and x.start_date <= p_date) then raise exception 'This person is already active on those days'; end if;
  if p_date is distinct from a.end_date then   -- con la misma fecha solo se confirma
    select max(x.period) into v_run from erp.payroll_runs x where x.company_id = e.company_id and x.status = 'posted' and x.kind = 'monthly' and x.period > least(p_date, coalesce(a.end_date, p_date));
    if v_run is not null then raise exception 'The payroll of % is already posted: the activity cannot change up to that month', to_char(v_run, 'MM/YYYY'); end if;
  end if;
  update erp.activity_periods set end_date = p_date, status = 'ended' where id = a.id;
  return jsonb_build_object('id', a.id, 'name', e.name, 'start', a.start_date, 'end', p_date, 'inactive_from', p_date + 1);
end $$;

-- Anular un llamamiento que aún no tiene ninguna nómina. No se borra: queda anulado
create or replace function erp.cancel_call_up(p_activity uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
declare a erp.activity_periods; v_run date;
begin
  select * into a from erp.activity_periods where id = p_activity;
  if a.id is null or not erp.can_write(a.company_id) then raise exception 'Call-up not found (or no permission)'; end if;
  if a.status = 'cancelled' then raise exception 'This call-up is already cancelled'; end if;
  select max(x.period) into v_run from erp.payroll_runs x where x.company_id = a.company_id and x.status = 'posted' and x.kind = 'monthly' and x.period >= a.start_date;
  if v_run is not null then raise exception 'The payroll of % is already posted: the activity cannot change up to that month', to_char(v_run, 'MM/YYYY'); end if;
  update erp.activity_periods set status = 'cancelled' where id = a.id;
end $$;

-- ---------------------------------------------------------------------
-- 3) La antigüedad: toda la relación y, aparte, lo trabajado
-- ---------------------------------------------------------------------
create or replace function erp.seniority(p_employee uuid, p_date date)
returns jsonb language plpgsql stable security definer set search_path = erp, public as $$
declare e erp.employees; f date; t date; i interval; v_worked int; v_year int; v_run date;
begin
  select * into e from erp.employees where id = p_employee;
  if e.id is null or not erp.can_read(e.company_id) then raise exception 'Employee not found'; end if;
  if p_date is null then raise exception 'Choose the day'; end if;
  f := coalesce(e.seniority_date, e.hire_date); t := least(p_date, coalesce(e.end_date, p_date)); v_run := make_date(extract(year from t)::int, 1, 1);
  if t < f then return jsonb_build_object('employee_id', e.id, 'name', e.name, 'contract_type', e.contract_type, 'date', t, 'start', f, 'years', 0, 'months', 0, 'days', 0, 'total_days', 0, 'worked_days', 0, 'worked_months', 0, 'year_days', 0, 'holidays', 0); end if;
  i := age(t + 1, f);   -- el último día también cuenta
  v_worked := case when e.contract_type = 'fixed_discontinuous' then erp.activity_days(e.id, f, t) else t - f + 1 end;
  v_year := erp.activity_days(e.id, greatest(v_run, f), t);
  return jsonb_build_object('employee_id', e.id, 'name', e.name, 'contract_type', e.contract_type, 'date', t, 'start', f,
    'years', extract(year from i)::int, 'months', extract(month from i)::int, 'days', extract(day from i)::int, 'total_days', t - f + 1,
    -- los de la indemnización: solo lo trabajado (en meses, el mes empezado cuenta entero)
    'worked_days', v_worked, 'worked_months', ceil(v_worked * 12 / 365.0)::int,
    'year_days', v_year, 'holidays', round(30.0 * v_year / 365, 2));
end $$;

-- ---------------------------------------------------------------------
-- 4) La manutención en especie
-- ---------------------------------------------------------------------
create or replace function erp.save_in_kind_meals(p jsonb)
returns void language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v numeric := round(coalesce(nullif(p->>'meals_month', '')::numeric, 0), 2);
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register payroll in this company'; end if;
  if v < 0 then raise exception 'The value of the meals cannot be negative'; end if;
  insert into erp.in_kind_settings (company_id, meals_month, meals_taxable, meals_contributes)
  values (v_company, v, coalesce((p->>'meals_taxable')::boolean, false), coalesce((p->>'meals_contributes')::boolean, true))
  on conflict (company_id) do update set meals_month = excluded.meals_month, meals_taxable = excluded.meals_taxable, meals_contributes = excluded.meals_contributes;
end $$;

-- ---------------------------------------------------------------------
-- 5) La nómina, el convenio, el finiquito y la capacidad: las funciones que ya había, con lo nuevo (v1.10.0)
-- ---------------------------------------------------------------------
-- capacity_people devuelve una columna más (capacity)
drop function if exists erp.capacity_people(uuid, date, date, date);
-- Lo que cobra al mes, con su parte de las pagas extra: del convenio o de la ficha. Sin pluses ni horas extra (interna)
create or replace function erp.agreement_month_pay(e erp.employees, p_date date)
returns numeric language sql stable security definer set search_path = erp, public as $$
  select q.b + round(q.b * q.n / 12, 2) from (
    select coalesce(g.base_salary + a.seniority_amount * floor(extract(year from age(p_date, coalesce(e.seniority_date, e.hire_date))) / a.seniority_years), e.monthly_salary) as b,
           case when g.base_salary is null then e.extra_payments else a.extra_payments end as n
    from (select 1) z left join lateral (select x.* from erp.labor_agreements x where x.company_id = e.company_id and x.year <= extract(year from p_date) order by x.year desc limit 1) a on true
    left join erp.agreement_groups g on g.agreement_id = a.id and g.code = e.agreement_group) q;
$$;

CREATE OR REPLACE FUNCTION erp.payslip_core(p_employee uuid, p_period date, p_fixed boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
declare
  e        erp.employees;
  lim      erp.ss_limits;
  ag       erp.labor_agreements;
  gr       erp.agreement_groups;
  r        record;
  v_year   int := extract(year from p_period)::int;
  v_month  int := extract(month from p_period)::int;
  v_extras int;
  v_prorated boolean;
  v_extra_base numeric;
  v_prorr  numeric;
  v_fixed  numeric;     -- devengos fijos del mes (sin prorrata ni horas extra)
  v_contrib numeric;    -- lo que cotiza de los devengos fijos
  v_taxable numeric;    -- lo que tributa de los devengos (sin la paga extra que se paga)
  v_salary numeric;
  v_rem    numeric;
  v_cc     numeric;
  v_cp     numeric;
  v_min    numeric;
  v_rates  int;         -- v1.0.0 · el año del que salen los tipos (provisional si no es el suyo)
  v_bon    numeric := 0; -- v1.0.0 · plus de productividad
  v_ot     numeric := 0; v_ot_fm numeric := 0; v_ot_h numeric := 0; v_ot_fm_h numeric := 0;
  v_trien  int := 0; v_senior numeric := 0;
  v_acc    numeric := 0;
  v_paid   numeric := 0;
  v_prev   numeric;
  v_n      int;
  v_ee     numeric := 0; v_er numeric := 0; v_det jsonb := '[]'; v_amt_e numeric; v_amt_r numeric; v_b numeric;
  v_warn   jsonb := '[]';
  v_lines  jsonb := '[]';
  v_emp_lines jsonb;
  v_pay_month boolean;
  b        record;
  -- v1.10.0 · fijo discontinuo: los días de actividad del mes; y la manutención en especie
  v_fd     boolean; v_act int; v_dim int := extract(day from p_period)::int; v_first date := date_trunc('month', p_period)::date;
  mk       erp.in_kind_settings; v_kind numeric := 0;
  -- atributos de los conceptos salariales normales: salarial, cotiza, tributa
  k_sal    constant jsonb := '{"salary_kind": "salary", "contributes": true, "tax": "taxable", "variable": false}';
begin
  select * into e from erp.employees where id = p_employee;
  v_fd := e.contract_type = 'fixed_discontinuous';
  -- p_fixed pide el mes normal, entero: es la base de la previsión del IRPF
  v_act := case when v_fd and not p_fixed then erp.activity_days(e.id, v_first, p_period) else v_dim end;
  v_rates := erp.payroll_rates_year(e.company_id, v_year, 'ss');
  select * into lim from erp.ss_limits where year = v_rates;
  if lim.year is null then raise exception 'There are no contribution rates for %: they are published each year (Orden de cotización)', v_year; end if;

  if v_act < v_dim then   -- los topes, en la misma proporción
    lim.max_base := erp.month_share(lim.max_base, v_act, v_dim); lim.min_base := erp.month_share(lim.min_base, v_act, v_dim);
    lim.solidarity_1 := erp.month_share(lim.solidarity_1, v_act, v_dim); lim.solidarity_2 := erp.month_share(lim.solidarity_2, v_act, v_dim);
  end if;

  if e.agreement_group is null then
    v_extras := e.extra_payments; v_prorated := e.extra_prorated; v_extra_base := e.monthly_salary;
    v_fixed := erp.month_share(e.monthly_salary, v_act, v_dim); v_contrib := v_fixed; v_taxable := v_fixed; v_min := lim.min_base;
    v_lines := v_lines || (jsonb_build_object('section', 'earning', 'concept', 'salary', 'amount', v_fixed, 'unit', 'month')
               || case when v_act < v_dim then jsonb_build_object('qty', v_act, 'price', round(e.monthly_salary / v_dim, 4), 'unit', 'day') else '{}' end || k_sal);
  else
    select * into ag from erp.labor_agreements where company_id = e.company_id and year = v_year;
    if ag.id is null then raise exception 'There is no labour agreement for %: without the year''s agreement the payroll is not calculated', v_year; end if;
    select * into gr from erp.agreement_groups where agreement_id = ag.id and code = e.agreement_group;
    if gr.code is null then raise exception 'The group % is not in the % agreement', e.agreement_group, v_year; end if;
    v_extras := ag.extra_payments; v_prorated := ag.extra_prorated;
    v_trien := floor(extract(year from age(p_period, coalesce(e.seniority_date, e.hire_date))) / ag.seniority_years)::int;
    v_senior := v_trien * ag.seniority_amount;
    v_extra_base := gr.base_salary + case when ag.extra_with_seniority then v_senior else 0 end;
    v_senior := erp.month_share(v_senior, v_act, v_dim);
    v_fixed := erp.month_share(gr.base_salary, v_act, v_dim) + v_senior; v_contrib := v_fixed; v_taxable := v_fixed;
    -- v0.78.0 · salario por días: «30 × 46,667» (el importe del mes es el mismo)
    v_lines := v_lines || (jsonb_build_object('section', 'earning', 'concept', 'base_salary', 'name', gr.name, 'name_en', gr.name_en,
                                              'amount', erp.month_share(gr.base_salary, v_act, v_dim), 'unit', gr.salary_unit)
                           || case when v_act < v_dim then jsonb_build_object('qty', v_act, 'price', round(gr.base_salary / v_dim, 4), 'unit', 'day')
                                   when gr.salary_unit = 'day' then jsonb_build_object('qty', 30, 'price', round(gr.base_salary / 30, 3)) else '{}' end
                           || k_sal);
    if v_senior <> 0 then
      v_lines := v_lines || (jsonb_build_object('section', 'earning', 'concept', 'seniority', 'qty', v_trien, 'price', ag.seniority_amount,
                                                'amount', v_senior, 'unit', 'unit') || k_sal);
    end if;
    for b in select * from erp.agreement_bonuses where agreement_id = ag.id and amount <> 0 order by sort loop
      b.amount := erp.month_share(b.amount, v_act, v_dim);
      v_fixed := v_fixed + b.amount;
      if b.contributes then v_contrib := v_contrib + b.amount; end if;
      if b.tax = 'taxable' then v_taxable := v_taxable + b.amount; end if;
      v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'bonus', 'code', b.code, 'name', b.name, 'name_en', b.name_en,
                                               'contributes', b.contributes, 'amount', b.amount, 'salary_kind', b.salary_kind, 'tax', b.tax,
                                               'unit', b.unit, 'variable', b.variable);
    end loop;
    select coalesce(erp.month_share(min(min_base), v_act, v_dim), lim.min_base) into v_min from erp.ss_group_bases where year = v_rates and ss_group = gr.ss_group;
    if not p_fixed then
      select coalesce(sum(h.extra_hours) filter (where h.overtime_kind = 'ordinary'), 0),
             coalesce(sum(h.extra_hours) filter (where h.overtime_kind = 'force_majeure'), 0)
        into v_ot_h, v_ot_fm_h
      from erp.payroll_hours h where h.employee_id = e.id and h.period = p_period;
      v_ot := round(v_ot_h * ag.overtime_price, 2); v_ot_fm := round(v_ot_fm_h * ag.overtime_price, 2);
    end if;
  end if;

  -- v1.0.0 · el plus de productividad del mes: salario que cotiza y tributa. No entra en la previsión del año: es variable
  if not p_fixed then
    v_bon := erp.employee_productivity_bonus(e.id, p_period);
    if v_bon <> 0 then
      v_fixed := v_fixed + v_bon; v_contrib := v_contrib + v_bon; v_taxable := v_taxable + v_bon;
      v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'productivity_bonus', 'amount', v_bon, 'salary_kind', 'salary', 'contributes', true,
                                               'tax', 'taxable', 'unit', 'unit', 'variable', true);
    end if;
  end if;

  -- v1.10.0 · a un fijo discontinuo, las pagas siempre se le prorratean: si no, habría que liquidarlas en cada inactividad
  v_prorated := v_prorated or v_fd;
  v_prorr := erp.month_share(round(v_extra_base * v_extras / 12, 2), v_act, v_dim);
  v_pay_month := v_extras > 0 and v_month % (12 / greatest(v_extras, 1)) = 0;
  if v_prorated then
    v_salary := v_fixed + v_prorr;
    v_taxable := v_taxable + v_prorr;
    if v_prorr <> 0 then
      v_lines := v_lines || (jsonb_build_object('section', 'earning', 'concept', 'extra_prorata', 'qty', v_extras, 'base', v_extra_base,
                                                'amount', v_prorr, 'unit', 'month') || k_sal);
    end if;
  else
    v_salary := v_fixed;
    if v_extras > 0 then
      select coalesce(sum(s.extra_accrual), 0), count(*) into v_prev, v_n
      from erp.payslips s join erp.payroll_runs pr on pr.id = s.run_id
      where s.employee_id = e.id and pr.status = 'posted' and pr.period < p_period
        and pr.period > (select coalesce(max(pr2.period), '1900-01-01') from erp.payslips s2 join erp.payroll_runs pr2 on pr2.id = s2.run_id
                         where s2.employee_id = e.id and pr2.status = 'posted' and pr2.period < p_period and s2.extra_paid > 0);
      v_acc := v_prorr;
      if v_pay_month then
        v_acc := round(v_extra_base * v_extras / 12 * (v_n + 1), 2) - v_prev;
        v_paid := v_prev + v_acc;
      end if;
      v_lines := v_lines || (jsonb_build_object('section', 'accrual', 'concept', 'extra_accrual', 'qty', v_extras, 'base', v_extra_base,
                                                'amount', v_acc, 'unit', 'month') || k_sal);
      if v_paid <> 0 then
        v_lines := v_lines || (jsonb_build_object('section', 'extra_paid', 'concept', 'extra_paid', 'amount', v_paid) || k_sal);
      end if;
    end if;
  end if;
  if v_ot <> 0 then
    v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'overtime', 'qty', v_ot_h, 'price', ag.overtime_price, 'amount', v_ot,
                                             'salary_kind', 'salary', 'contributes', true, 'tax', 'taxable', 'unit', 'hour', 'variable', true);
  end if;
  if v_ot_fm <> 0 then
    v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'overtime_force_majeure', 'qty', v_ot_fm_h, 'price', ag.overtime_price,
                                             'amount', v_ot_fm, 'salary_kind', 'salary', 'contributes', true, 'tax', 'taxable', 'unit', 'hour', 'variable', true);
  end if;
  v_salary := v_salary + v_ot + v_ot_fm;
  v_taxable := v_taxable + v_ot + v_ot_fm;

  -- v1.10.0 · la manutención en especie: suma a las bases que diga la empresa. No se paga en dinero ni es otro gasto en la 640
  select * into mk from erp.in_kind_settings where company_id = e.company_id;
  if mk.company_id is not null then
    v_kind := erp.month_share(mk.meals_month, v_act, v_dim);
    if mk.meals_contributes then v_contrib := v_contrib + v_kind; end if;
    if mk.meals_taxable then v_taxable := v_taxable + v_kind; end if;
    v_lines := v_lines || jsonb_build_object('section', 'in_kind', 'concept', 'meals', 'amount', v_kind, 'salary_kind', 'salary', 'contributes', mk.meals_contributes,
                                             'tax', case when mk.meals_taxable then 'taxable' else 'exempt' end, 'unit', 'month', 'variable', false);
  end if;

  v_rem := v_contrib + v_prorr;
  v_cc := least(v_rem, lim.max_base);
  if e.hire_date > date_trunc('month', p_period)::date or (e.end_date is not null and e.end_date < p_period) then
    v_warn := v_warn || jsonb_build_object('code', 'partial_month');
  end if;
  if v_fd and v_act < v_dim then v_warn := v_warn || jsonb_build_object('code', case when v_act = 0 then 'inactive' else 'partial_activity' end, 'days', v_act, 'of', v_dim); end if;
  if v_cc < v_min then
    if e.agreement_group is null then
      v_warn := v_warn || jsonb_build_object('code', 'below_min_base', 'min_base', v_min);
    else
      v_warn := v_warn || jsonb_build_object('code', 'raised_to_min_base', 'min_base', v_min, 'base', v_cc);
      v_cc := v_min;
    end if;
  end if;
  if v_rates <> v_year then v_warn := v_warn || jsonb_build_object('code', 'provisional_rates', 'year', v_rates); end if;
  if v_rem > lim.max_base and e.agreement_group is not null then v_warn := v_warn || jsonb_build_object('code', 'capped', 'max_base', lim.max_base); end if;
  v_cp := least(v_cc + v_ot + v_ot_fm, lim.max_base);
  v_lines := v_lines || jsonb_build_object('section', 'base', 'concept', 'cc_base', 'amount', v_cc)
                     || jsonb_build_object('section', 'base', 'concept', 'cp_base', 'amount', v_cp);
  if v_ot + v_ot_fm <> 0 then
    v_lines := v_lines || jsonb_build_object('section', 'base', 'concept', 'overtime_base', 'amount', v_ot + v_ot_fm);
  end if;

  for r in select * from erp.ss_rates s where s.year = v_rates and s.concept not like 'overtime%'
           and s.concept <> case e.contract_type when 'temporary' then 'unemployment_indefinite' else 'unemployment_temporary' end
           order by s.sort loop
    v_b := case r.concept
      when 'solidarity_1' then greatest(least(v_rem + v_ot + v_ot_fm, lim.solidarity_1) - lim.max_base, 0)
      when 'solidarity_2' then greatest(least(v_rem + v_ot + v_ot_fm, lim.solidarity_2) - lim.solidarity_1, 0)
      when 'solidarity_3' then greatest(v_rem + v_ot + v_ot_fm - lim.solidarity_2, 0)
      when 'common' then v_cc
      when 'mei' then v_cc
      else v_cp end;
    if v_b = 0 then continue; end if;
    v_amt_r := round(v_b * r.employer_pct / 100, 2); v_amt_e := round(v_b * r.employee_pct / 100, 2);
    v_er := v_er + v_amt_r; v_ee := v_ee + v_amt_e;
    v_det := v_det || jsonb_build_object('concept', r.concept, 'name', r.name, 'name_en', r.name_en, 'base', v_b,
                                         'employer_pct', r.employer_pct, 'employee_pct', r.employee_pct, 'employer', v_amt_r, 'employee', v_amt_e);
  end loop;
  v_amt_r := round(v_cp * e.at_ep_pct / 100, 2); v_er := v_er + v_amt_r;
  v_det := v_det || jsonb_build_object('concept', 'at_ep', 'name', 'Accidentes de trabajo y enfermedades profesionales', 'name_en', 'Work accidents and occupational diseases',
                                       'base', v_cp, 'employer_pct', e.at_ep_pct, 'employee_pct', 0, 'employer', v_amt_r, 'employee', 0);
  for r in select * from erp.ss_rates s where s.year = v_rates and s.concept like 'overtime%' order by s.sort loop
    v_b := case r.concept when 'overtime' then v_ot else v_ot_fm end;
    if v_b = 0 then continue; end if;
    v_amt_r := round(v_b * r.employer_pct / 100, 2); v_amt_e := round(v_b * r.employee_pct / 100, 2);
    v_er := v_er + v_amt_r; v_ee := v_ee + v_amt_e;
    v_det := v_det || jsonb_build_object('concept', r.concept, 'name', r.name, 'name_en', r.name_en, 'base', v_b,
                                         'employer_pct', r.employer_pct, 'employee_pct', r.employee_pct, 'employer', v_amt_r, 'employee', v_amt_e);
  end loop;
  select v_lines || coalesce(jsonb_agg(jsonb_build_object('section', 'employee', 'concept', d->>'concept', 'name', d->>'name', 'name_en', d->>'name_en',
           'base', (d->>'base')::numeric, 'pct', (d->>'employee_pct')::numeric, 'amount', (d->>'employee')::numeric) order by o), '[]')
    into v_lines
  from jsonb_array_elements(v_det) with ordinality x(d, o) where (d->>'employee')::numeric <> 0;
  select coalesce(jsonb_agg(jsonb_build_object('section', 'employer', 'concept', d->>'concept', 'name', d->>'name', 'name_en', d->>'name_en',
           'base', (d->>'base')::numeric, 'pct', (d->>'employer_pct')::numeric, 'amount', (d->>'employer')::numeric) order by o), '[]')
    into v_emp_lines
  from jsonb_array_elements(v_det) with ordinality x(d, o) where (d->>'employer')::numeric <> 0;

  return jsonb_build_object('salary', v_salary, 'extra_accrual', v_acc, 'extra_paid', v_paid, 'ss_base', v_cc,
    'cc_base', v_cc, 'cp_base', v_cp, 'overtime', v_ot + v_ot_fm, 'gross', v_salary + v_acc, 'employer_cost', v_salary + v_acc + v_er,
    'ss_employee', v_ee, 'ss_employer', v_er, 'ss_detail', v_det, 'warnings', v_warn, 'lines', v_lines, 'employer_lines', v_emp_lines,
    'taxable', v_taxable, 'irpf_base', v_taxable + v_paid, 'extra_base', v_extra_base, 'extras', v_extras, 'prorated', v_prorated,
    'agreement_group', e.agreement_group, 'ss_group', gr.ss_group, 'trienios', v_trien, 'min_base', v_min)
    || case when v_fd then jsonb_build_object('activity_days', v_act, 'month_days', v_dim, 'inactive', v_act = 0) else '{}' end
    || case when mk.company_id is not null then jsonb_build_object('in_kind', v_kind) else '{}' end;
end $function$
;

CREATE OR REPLACE FUNCTION erp.irpf_compute(e erp.employees, p_period date, c jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare
  pr       erp.irpf_params;
  op       erp.irpf_openings;
  f        jsonb;
  v_year   int := extract(year from p_period)::int;
  v_month  int := extract(month from p_period)::int;
  v_pg numeric; v_ps numeric; v_pi numeric; v_pn int;   -- nóminas contabilizadas del año antes de este mes
  v_last   record;
  v_acc_g numeric; v_acc_s numeric; v_acc_i numeric; v_acc_n int;
  v_cur_g numeric := (c->>'irpf_base')::numeric; v_cur_s numeric := (c->>'ss_employee')::numeric;
  v_rest numeric; v_extra_fc numeric := 0; v_fut numeric; v_retrib numeric; v_ss numeric;
  q jsonb; v_gen numeric; v_pct numeric; v_mode text; v_prev_pct numeric; v_prev_quota numeric; v_prev_src text;
  v_left numeric; v_total numeric; v_avg_g numeric; v_avg_s numeric; m int;
begin
  select * into pr from erp.irpf_params where year = erp.payroll_rates_year(e.company_id, v_year, 'irpf');   -- v1.0.0
  if pr.year is null then
    raise exception 'There are no IRPF parameters for %: the withholding procedure changes each year and is not assumed', v_year;
  end if;
  select coalesce(sum(s.irpf_base), 0), coalesce(sum(s.ss_employee), 0), coalesce(sum(s.irpf), 0), count(*)
    into v_pg, v_ps, v_pi, v_pn
  from erp.payslips s join erp.payroll_runs r on r.id = s.run_id
  where s.employee_id = e.id and r.status = 'posted' and r.period < p_period and extract(year from r.period) = v_year;
  select s.irpf_pct, s.irpf_quota, s.irpf_auto into v_last
  from erp.payslips s join erp.payroll_runs r on r.id = s.run_id
  where s.employee_id = e.id and r.status = 'posted' and r.period < p_period and extract(year from r.period) = v_year
  order by r.period desc limit 1;
  select * into op from erp.irpf_openings where employee_id = e.id and year = v_year;
  v_acc_g := coalesce(op.gross, 0) + v_pg; v_acc_s := coalesce(op.ss, 0) + v_ps; v_acc_i := coalesce(op.irpf, 0) + v_pi;
  v_acc_n := coalesce(op.months, 0) + v_pn;

  -- previsión de los meses que faltan: el «mes normal» (sin horas extra) y, si las pagas no se prorratean, las que quedan
  f := erp.payslip_core(e.id, p_period, true);
  v_rest := erp.irpf_months(e, v_year, v_month + 1, 12);   -- v1.10.0: los de un fijo discontinuo, los de sus llamamientos
  if not (f->>'prorated')::boolean and (f->>'extras')::int > 0 then
    for m in v_month + 1..12 loop
      if m % (12 / (f->>'extras')::int) = 0 and erp.irpf_active_months(e.hire_date, e.end_date, v_year, m, m) = 1 then
        v_extra_fc := v_extra_fc + (f->>'extra_base')::numeric;
      end if;
    end loop;
  end if;
  v_fut := v_rest * (f->>'taxable')::numeric + v_extra_fc;
  v_retrib := v_acc_g + v_cur_g + v_fut;
  v_ss := v_acc_s + v_cur_s + v_rest * (f->>'ss_employee')::numeric;
  q := erp.irpf_quota(pr, e, v_retrib, v_ss);
  v_gen := erp.irpf_general_pct(pr, e, q);

  -- ¿de dónde venía el tipo? de la última nómina del año o de los acumulados de partida
  if v_last.irpf_pct is not null then
    v_prev_pct := v_last.irpf_pct; v_prev_quota := case when v_last.irpf_auto then v_last.irpf_quota end; v_prev_src := 'payslip';
  elsif op.employee_id is not null then
    -- la previsión que se hizo entonces: la media de esos meses para todo el año
    v_total := erp.irpf_months(e, v_year, 1, 12);
    v_avg_g := round(op.gross / op.months, 2); v_avg_s := round(op.ss / op.months, 2);
    v_prev_pct := op.irpf_pct; v_prev_src := 'opening';
    v_prev_quota := (erp.irpf_quota(pr, e, op.gross + v_avg_g * greatest(v_total - op.months, 0),
                                    op.ss + v_avg_s * greatest(v_total - op.months, 0))->>'quota')::numeric;
  end if;

  v_left := v_cur_g + v_fut;   -- lo que falta por cobrar (este mes y los que quedan)
  if v_prev_src is null then
    v_pct := v_gen; v_mode := 'general';
  elsif v_prev_quota is not null and v_prev_quota = (q->>'quota')::numeric then
    v_pct := v_prev_pct; v_mode := 'kept';                       -- la cuota del año no cambia: se mantiene el tipo
  else
    v_pct := case when v_left > 0 then trunc(((q->>'quota')::numeric - v_acc_i) / v_left * 100, 2) else 0 end;
    v_pct := greatest(v_pct, 0);   -- art. 87: lo retenido no se devuelve
    -- v0.79.0 · AF-89: al regularizar también rige el tipo mínimo (art. 86.2 RIRPF), como en el primer cálculo
    --   (irpf_general_pct): solo si las retribuciones pasan del límite excluyente (AF-91 no se toca)
    if not (q->>'below_limit')::boolean then
      v_pct := greatest(v_pct, case when e.special_relation then pr.min_pct_special when e.short_contract then pr.min_pct_short else 0 end);
    end if;
    v_pct := least(v_pct, pr.max_pct); v_mode := 'regularized';
  end if;

  return q || jsonb_build_object('year', v_year, 'rates_year', pr.year, 'month', v_month, 'legal_reference', pr.legal_reference,
    'situation', e.family_situation, 'descendants', e.descendants, 'short_contract', e.short_contract, 'special_relation', e.special_relation,
    'accumulated', jsonb_build_object('months', v_acc_n, 'gross', v_acc_g, 'ss', v_acc_s, 'irpf', v_acc_i,
                                      'opening_months', coalesce(op.months, 0), 'payslips', v_pn),
    'current', jsonb_build_object('gross', v_cur_g, 'ss', v_cur_s),
    'forecast', jsonb_build_object('months', v_rest, 'monthly_gross', (f->>'taxable')::numeric, 'monthly_ss', (f->>'ss_employee')::numeric,
                                   'extras', v_extra_fc, 'gross', v_fut, 'ss', v_rest * (f->>'ss_employee')::numeric),
    'general_pct', v_gen, 'min_pct', case when e.special_relation then pr.min_pct_special when e.short_contract then pr.min_pct_short else 0 end,
    'max_pct', pr.max_pct, 'raw_pct', case when (q->>'retrib')::numeric > 0 then round((q->>'quota')::numeric / (q->>'retrib')::numeric * 100, 4) end,
    'previous', case when v_prev_src is null then null else jsonb_build_object('source', v_prev_src, 'pct', v_prev_pct, 'quota', v_prev_quota) end,
    'mode', v_mode, 'left', v_left, 'retained', v_acc_i,
    'reg_raw_pct', case when v_mode = 'regularized' and v_left > 0 then round(((q->>'quota')::numeric - v_acc_i) / v_left * 100, 4) end,
    'pct', v_pct, 'month_base', v_cur_g, 'irpf', round(v_cur_g * v_pct / 100, 2));
end $function$
;

CREATE OR REPLACE FUNCTION erp.run_payroll(p jsonb)
 RETURNS TABLE(run_id uuid, entry_no integer, employees integer, gross numeric, net numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_period  date := (date_trunc('month', (p->>'period')::date) + interval '1 month - 1 day')::date;
  v_entry   uuid; v_run uuid; e erp.employees; c jsonb; v_n int := 0; v_line int := 0; v_gross numeric := 0; v_net numeric := 0;
  a640 uuid; a642 uuid; a476 uuid; a4751 uuid; a465 uuid; v_no int;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payroll in this company'; end if;
  if (p->>'period') is null then raise exception 'The month is required'; end if;
  if exists (select 1 from erp.payroll_runs r where r.company_id = v_company and r.period = v_period and r.status = 'posted' and r.kind = 'monthly') then
    raise exception 'The payroll of % is already posted', to_char(v_period, 'MM/YYYY');
  end if;
  if exists (select 1 from erp.payroll_runs r where r.company_id = v_company and r.period > v_period and r.status = 'posted' and r.kind = 'monthly') then
    raise exception 'There is a later payroll: post the months in order';
  end if;
  a640 := erp.adjust_account(v_company, '640', 'Sueldos y salarios');
  a642 := erp.adjust_account(v_company, '642', 'Seguridad Social a cargo de la empresa');
  a476 := erp.adjust_account(v_company, '476', 'Organismos de la Seguridad Social, acreedores');
  a4751 := erp.adjust_account(v_company, '4751', 'Hacienda Pública, acreedora por retenciones practicadas');
  a465 := erp.adjust_account(v_company, '465', 'Remuneraciones pendientes de pago');
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (v_company, erp.adjust_fiscal_year(v_company, v_period), v_period, 'Nómina de ' || to_char(v_period, 'MM/YYYY'))
  returning id into v_entry;
  insert into erp.payroll_runs (company_id, period, entry_id, kind) values (v_company, v_period, v_entry, 'monthly') returning id into v_run;

  for e in select * from erp.employees x where x.company_id = v_company and x.hire_date <= v_period
           and (x.end_date is null or x.end_date >= date_trunc('month', v_period))
           -- v0.79.0 · quien tiene su liquidación contabilizada ya cobró el mes en el finiquito
           and not exists (select 1 from erp.terminations t where t.employee_id = x.id and t.status = 'posted')
           -- v1.10.0 · un fijo discontinuo en inactividad no tiene nómina
           and (x.contract_type <> 'fixed_discontinuous' or erp.activity_days(x.id, date_trunc('month', v_period)::date, v_period) > 0)
           order by x.code loop
    c := erp.payslip_calc(e.id, v_period);
    insert into erp.payslips (run_id, employee_id, company_id, salary, extra_accrual, extra_paid, ss_base, ss_employee, ss_employer,
                              ss_detail, irpf_pct, irpf, net, warnings, cc_base, cp_base, overtime, employer_cost,
                              irpf_base, irpf_auto, irpf_quota, irpf_detail)
    values (v_run, e.id, v_company, (c->>'salary')::numeric, (c->>'extra_accrual')::numeric, (c->>'extra_paid')::numeric,
            (c->>'ss_base')::numeric, (c->>'ss_employee')::numeric, (c->>'ss_employer')::numeric, c->'ss_detail',
            (c->>'irpf_pct')::numeric, (c->>'irpf')::numeric, (c->>'net')::numeric, c->'warnings',
            (c->>'cc_base')::numeric, (c->>'cp_base')::numeric, (c->>'overtime')::numeric, (c->>'employer_cost')::numeric,
            (c->>'irpf_base')::numeric, (c->>'irpf_auto')::boolean, (c->>'irpf_quota')::numeric, c->'irpf_detail');
    insert into erp.payslip_lines (run_id, employee_id, company_id, line_no, section, concept, name, name_en, qty, price, base, pct, amount,
                                   salary_kind, contributes, tax, unit, variable)
    select v_run, e.id, v_company, o, l->>'section', coalesce(l->>'code', l->>'concept'), l->>'name', l->>'name_en',
           (l->>'qty')::numeric, (l->>'price')::numeric, (l->>'base')::numeric, (l->>'pct')::numeric, (l->>'amount')::numeric,
           l->>'salary_kind', (l->>'contributes')::boolean, l->>'tax', l->>'unit', (l->>'variable')::boolean
    from jsonb_array_elements(c->'lines') with ordinality x(l, o);
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    select v_entry, v_company, v_line + row_number() over (), x.acc, x.d, x.h, e.code || ' · ' || e.name || ' · ' || x.txt
    from (values
      (1, a640, (c->>'salary')::numeric, 0::numeric, 'salario'),
      (2, a640, (c->>'extra_accrual')::numeric, 0::numeric, 'paga extra devengada'),
      (3, a465, (c->>'extra_paid')::numeric, 0::numeric, 'paga extra que se paga'),
      (4, a642, (c->>'ss_employer')::numeric, 0::numeric, 'Seguridad Social a cargo de la empresa'),
      (5, a476, 0::numeric, (c->>'ss_employer')::numeric + (c->>'ss_employee')::numeric, 'cuotas de la Seguridad Social'),
      (6, a4751, 0::numeric, (c->>'irpf')::numeric, 'retención del IRPF'),
      (7, a465, 0::numeric, (c->>'net')::numeric, 'líquido a pagar'),
      (8, a465, 0::numeric, (c->>'extra_accrual')::numeric, 'paga extra devengada')) as x(k, acc, d, h, txt)
    where x.d <> 0 or x.h <> 0 order by x.k;
    v_line := (select max(line_no) from erp.journal_lines where entry_id = v_entry);
    v_n := v_n + 1; v_gross := v_gross + (c->>'salary')::numeric + (c->>'extra_accrual')::numeric; v_net := v_net + (c->>'net')::numeric;
  end loop;
  if v_n = 0 then raise exception 'There are no employees in % (check the hire dates)', to_char(v_period, 'MM/YYYY'); end if;
  v_no := erp.adjust_finish(v_entry);
  run_id := v_run; entry_no := v_no; employees := v_n; gross := v_gross; net := v_net;
  return next;
end $function$
;

CREATE OR REPLACE FUNCTION erp.payroll_preview(p_company uuid, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_period date; v_start date; v jsonb;
begin
  if p_company is null or not erp.can_report(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_month is null then raise exception 'The month is required'; end if;
  v_period := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
  v_start := date_trunc('month', p_month)::date;
  with emp as (
    select x.*, erp.payslip_calc(x.id, v_period) as c from erp.employees x
    where x.company_id = p_company and x.hire_date <= v_period and (x.end_date is null or x.end_date >= v_start)
      and (x.contract_type <> 'fixed_discontinuous' or erp.activity_days(x.id, v_start, v_period) > 0)),   -- v1.10.0
  rows as (
    select e.code, e.name, (e.c->>'salary')::numeric as salary, (e.c->>'extra_accrual')::numeric as extra,
           (e.c->>'ss_employer')::numeric as ss, (e.c->>'employer_cost')::numeric as cost,
           exists (select 1 from erp.terminations t where t.employee_id = e.id and t.status = 'posted'
                   and t.termination_date between v_start and v_period) as leaving
    from emp e)
  select jsonb_build_object('period', v_period, 'status', 'draft',
           'posted', exists (select 1 from erp.payroll_runs r where r.company_id = p_company and r.period = v_period
                             and r.kind = 'monthly' and r.status = 'posted'),
           'hours', exists (select 1 from erp.payroll_hours h where h.company_id = p_company and h.period = v_period),
           'employees', coalesce(jsonb_agg(jsonb_build_object('code', code, 'name', name, 'salary', salary, 'extra_accrual', extra,
                          'ss_employer', ss, 'employer_cost', cost, 'leaving', leaving) order by code), '[]'),
           'gross', coalesce(sum(salary + extra), 0), 'ss_employer', coalesce(sum(ss), 0), 'employer_cost', coalesce(sum(cost), 0))
  into v from rows;
  -- v1.10.0 · quién está en inactividad ese mes
  v := v || jsonb_build_object('inactive', (select coalesce(jsonb_agg(jsonb_build_object('code', x.code, 'name', x.name,
      'since', (select max(a.end_date) + 1 from erp.activity_periods a where a.employee_id = x.id and a.status <> 'cancelled' and a.end_date < v_start),
      'next', (select min(a.start_date) from erp.activity_periods a where a.employee_id = x.id and a.status <> 'cancelled' and a.start_date > v_period)) order by x.code), '[]')
    from erp.employees x where x.company_id = p_company and x.contract_type = 'fixed_discontinuous' and x.hire_date <= v_period and (x.end_date is null or x.end_date >= v_start)
      and erp.activity_days(x.id, v_start, v_period) = 0));
  return v;
end $function$
;

CREATE OR REPLACE FUNCTION erp.termination_compute(e erp.employees, p_date date, p_cause text, p_taken numeric, p_recognized boolean DEFAULT false, p_agreed numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_period date := (date_trunc('month', p_date) + interval '1 month - 1 day')::date;
  v_year   int := extract(year from p_date)::int;
  c jsonb; e2 erp.employees; ag erp.labor_agreements; gr erp.agreement_groups; r record; d jsonb; ic jsonb;
  v_days int; f numeric; v_warn jsonb := '[]';
  -- el mes del cese
  v_month numeric := 0; v_ot numeric; v_taxable numeric; v_cc numeric; v_cp numeric; v_mee numeric := 0; v_mer numeric := 0;
  v_mdet jsonb := '[]'; v_lines jsonb := '[]'; v_b numeric; v_ae numeric; v_ar numeric;
  -- pagas extra
  v_extras int; v_prorated boolean; v_extra_base numeric; v_prev numeric := 0; v_acc numeric := 0; v_pending numeric := 0;
  -- vacaciones
  v_from date; v_dyear int; v_accrued numeric; v_vdays numeric; v_vday numeric; v_vac numeric;
  -- indemnización
  v_start date; v_age interval; v_months int; v_annual numeric; v_daily numeric; v_monthly numeric; v_dpy int := 0; v_cap_m int;
  v_legal_raw numeric := 0; v_legal numeric := 0; v_cap numeric; v_capped boolean := false; v_mpre int := 0; v_mpost int; v_pre_amt numeric;
  v_paid numeric; v_exempt numeric := 0; v_excess numeric; v_tax_ind numeric; v_red_ind numeric := 0; v_ind_irpf numeric;
  v_exempt_cause boolean; v_bonus numeric := 0; v_unfair numeric := 0;
  -- liquidación complementaria
  v_comp_base numeric; v_cee numeric := 0; v_cer numeric := 0; v_cdet jsonb := '[]';
  -- IRPF
  v_irpf_base numeric; v_quota_base numeric; v_pct numeric; v_irpf numeric;
  v_ee numeric; v_er numeric; v_gross numeric; v_net numeric;
  -- v1.10.0 · fijo discontinuo: los días de actividad, no los del calendario
  v_fd boolean := e.contract_type = 'fixed_discontinuous'; v_act int; v_rel int;
begin
  if e.id is null then raise exception 'Employee not found'; end if;
  if p_date is null then raise exception 'The termination date is required'; end if;
  if p_cause is null or p_cause not in ('resignation', 'disciplinary', 'temporary_end', 'objective', 'unfair') then
    raise exception 'Choose a termination cause';
  end if;
  if p_date < e.hire_date then raise exception 'The termination date cannot be before the hire date'; end if;
  if coalesce(p_taken, 0) < 0 then raise exception 'The holiday days taken cannot be negative'; end if;
  if p_cause = 'temporary_end' and e.contract_type <> 'temporary' then
    v_warn := v_warn || jsonb_build_object('code', 'not_temporary');   -- solo como simulación (comparador)
  end if;
  -- v0.80.0 · AF-96: lo pactado solo existe en el improcedente y en el objetivo; con otra causa se ignora
  if p_cause not in ('unfair', 'objective') then p_agreed := null; end if;

  -- ---------- §2.2 · el mes del cese: los días trabajados (mes comercial de 30 días) ----------
  c := erp.payslip_core(e.id, v_period, false);
  v_days := case when p_date = v_period then 30 else least(extract(day from p_date)::int, 30) end;
  f := v_days / 30.0;
  if v_fd then   -- el mes ya viene por sus días de actividad: aquí, los que hay hasta el cese
    v_act := (c->>'activity_days')::int; v_days := erp.activity_days(e.id, date_trunc('month', p_date)::date, p_date);
    f := case when v_act = 0 or v_days = v_act then 1 else v_days::numeric / v_act end;
  end if;
  v_ot := (c->>'overtime')::numeric;
  v_extras := (c->>'extras')::int; v_prorated := (c->>'prorated')::boolean; v_extra_base := (c->>'extra_base')::numeric;
  -- devengos del mes (sin la paga extra si no se prorratea: va aparte), a días trabajados
  for d in select x from jsonb_array_elements(c->'lines') x where x->>'section' = 'earning' loop
    v_b := case when d->>'concept' like 'overtime%' then (d->>'amount')::numeric else round((d->>'amount')::numeric * f, 2) end;
    v_month := v_month + v_b;
    v_lines := v_lines || (d || jsonb_build_object('amount', v_b)
               || case when f < 1 and d->>'unit' = 'day' then jsonb_build_object('qty', v_days) else '{}' end
               || case when f < 1 and d->>'unit' = 'month' and d->>'concept' not like 'overtime%' then jsonb_build_object('days', v_days) else '{}' end);
  end loop;
  v_taxable := case when f = 1 then (c->>'taxable')::numeric else round(((c->>'taxable')::numeric - v_ot) * f, 2) + v_ot end;
  v_cc := round((c->>'cc_base')::numeric * f, 2);
  v_cp := v_cc + least(v_ot, greatest((c->>'cp_base')::numeric - (c->>'cc_base')::numeric, 0));
  v_lines := v_lines || jsonb_build_object('section', 'base', 'concept', 'cc_base', 'amount', v_cc)
                     || jsonb_build_object('section', 'base', 'concept', 'cp_base', 'amount', v_cp);
  -- Seguridad Social del mes: la misma de la nómina, sobre las bases de los días trabajados
  for d in select x from jsonb_array_elements(c->'ss_detail') x loop
    v_b := case when f = 1 or d->>'concept' like 'overtime%' then (d->>'base')::numeric else round((d->>'base')::numeric * f, 2) end;
    v_ar := round(v_b * (d->>'employer_pct')::numeric / 100, 2); v_ae := round(v_b * (d->>'employee_pct')::numeric / 100, 2);
    v_mer := v_mer + v_ar; v_mee := v_mee + v_ae;
    v_mdet := v_mdet || (d || jsonb_build_object('base', v_b, 'employer', v_ar, 'employee', v_ae));
  end loop;

  -- ---------- §2.2 · las pagas extra devengadas y no cobradas (0 si se prorratean) ----------
  if not v_prorated and v_extras > 0 then
    select coalesce(sum(s.extra_accrual), 0) into v_prev
    from erp.payslips s join erp.payroll_runs pr on pr.id = s.run_id
    where s.employee_id = e.id and pr.status = 'posted' and pr.period < v_period
      and pr.period > (select coalesce(max(pr2.period), '1900-01-01') from erp.payslips s2 join erp.payroll_runs pr2 on pr2.id = s2.run_id
                       where s2.employee_id = e.id and pr2.status = 'posted' and pr2.period < v_period and s2.extra_paid > 0);
    v_acc := round(v_extra_base * v_extras / 12 * f, 2);   -- lo de este mes (640 / 465)
    v_pending := v_prev + v_acc;                            -- todo se paga ahora (465)
    v_lines := v_lines || jsonb_build_object('section', 'accrual', 'concept', 'extra_accrual', 'qty', v_extras, 'base', v_extra_base,
                                             'amount', v_acc, 'unit', 'month', 'salary_kind', 'salary', 'contributes', true, 'tax', 'taxable', 'variable', false)
                       || jsonb_build_object('section', 'extra_paid', 'concept', 'extra_pending', 'base', v_prev, 'amount', v_pending,
                                             'salary_kind', 'salary', 'contributes', true, 'tax', 'taxable', 'variable', false);
  end if;

  -- ---------- §2.2 · vacaciones no disfrutadas: 30 × días del año hasta el cese / 365 − disfrutadas ----------
  if e.agreement_group is not null then
    select * into ag from erp.labor_agreements where company_id = e.company_id and year = v_year;
    select * into gr from erp.agreement_groups where agreement_id = ag.id and code = e.agreement_group;
    v_vday := (gr.base_salary + coalesce((select (l->>'amount')::numeric from jsonb_array_elements(c->'lines') l
                                          where l->>'concept' = 'seniority' limit 1), 0)) / 30;
    if v_fd then v_vday := (gr.base_salary + (c->>'trienios')::int * ag.seniority_amount) / 30; end if;
  else
    v_vday := e.monthly_salary / 30;
  end if;
  v_from := greatest(make_date(v_year, 1, 1), e.hire_date);
  v_dyear := case when v_fd then erp.activity_days(e.id, v_from, p_date) else p_date - v_from + 1 end;
  v_accrued := round(30.0 * v_dyear / 365, 2);
  v_vdays := v_accrued - coalesce(p_taken, 0);
  if v_vdays < 0 then v_warn := v_warn || jsonb_build_object('code', 'holidays_exceeded', 'days', -v_vdays); v_vdays := 0; end if;
  v_vac := round(v_vdays * v_vday, 2);
  if v_vac <> 0 then
    v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'holidays', 'qty', v_vdays, 'price', round(v_vday, 4),
                                             'amount', v_vac, 'unit', 'day', 'salary_kind', 'salary', 'contributes', true, 'tax', 'taxable', 'variable', false);
  end if;

  -- ---------- §2.3 · salario regulador: el anual de convenio con pagas, sin lo extrasalarial ----------
  if e.agreement_group is not null then
    select coalesce(sum(b.amount), 0) into v_bonus from erp.agreement_bonuses b
    where b.agreement_id = ag.id and b.salary_kind = 'salary' and not b.variable;
    v_annual := (v_vday * 30) * 12 + v_extra_base * v_extras + v_bonus * 12;
  else
    v_annual := e.monthly_salary * (12 + e.extra_payments);
  end if;
  v_annual := round(v_annual, 2);
  v_daily := round(v_annual / 365, 4);
  v_monthly := round(v_annual / 12, 2);

  -- ---------- §2.1 · la indemnización legal de la causa ----------
  v_start := coalesce(e.seniority_date, e.hire_date);
  v_age := age(p_date + 1, v_start);   -- los meses de servicio; el mes empezado cuenta entero (prorrateo por meses)
  v_months := (extract(year from v_age) * 12 + extract(month from v_age) + case when extract(day from v_age) > 0 then 1 else 0 end)::int;
  v_rel := v_months;
  -- v1.10.0 · la indemnización de un fijo discontinuo solo cuenta lo trabajado (TS, 23-09-2025): los periodos de actividad
  if v_fd then v_months := ceil(erp.activity_days(e.id, v_start, p_date) * 12 / 365.0)::int; end if;
  v_dpy := case p_cause when 'temporary_end' then 12 when 'objective' then 20 when 'unfair' then 33 else 0 end;
  v_cap_m := case p_cause when 'objective' then 12 when 'unfair' then 24 end;
  if v_dpy > 0 then
    if p_cause = 'unfair' and v_start < '2012-02-12' then
      -- 45 días por año hasta el 12-02-2012 y 33 desde entonces (DT 11.ª ET)
      v_age := age('2012-02-12'::date, v_start);
      v_mpre := least((extract(year from v_age) * 12 + extract(month from v_age) + case when extract(day from v_age) > 0 then 1 else 0 end)::int, v_months);
      v_mpost := v_months - v_mpre;
      v_pre_amt := round(v_daily * 45 * v_mpre / 12, 2);
      v_legal_raw := v_pre_amt + round(v_daily * 33 * v_mpost / 12, 2);
      -- v0.80.0 · AF-95: el tope es de 720 días de salario (DT 11.ª ET), salvo que lo anterior al 12-02-2012 dé más
      --           días: entonces manda eso, con un máximo de 42 mensualidades
      v_cap := case when v_pre_amt > round(720 * v_daily, 2) then least(v_pre_amt, round(42 * v_annual / 12, 2)) else round(720 * v_daily, 2) end;
    else
      v_legal_raw := round(v_daily * v_dpy * v_months / 12, 2);
      v_cap := case when v_cap_m is not null then round(v_cap_m * v_annual / 12, 2) end;   -- los topes, sobre el mismo salario
    end if;
    v_legal := case when v_cap is not null and v_legal_raw > v_cap then v_cap else v_legal_raw end;
    v_capped := v_cap is not null and v_legal_raw > v_cap;
  end if;
  if p_agreed is not null and p_agreed < v_legal then
    raise exception 'The agreed amount (%) cannot be lower than the legal severance pay (%)', p_agreed, v_legal;
  end if;
  v_paid := coalesce(p_agreed, v_legal);
  v_excess := v_paid - v_legal;
  -- §2.5 · exenta solo la legal: despido objetivo (causas económicas, técnicas, organizativas o de producción) y el
  --        improcedente reconocido en conciliación o sentencia; el fin de contrato temporal NO está exento
  v_exempt_cause := p_cause = 'objective' or (p_cause = 'unfair' and coalesce(p_recognized, false));
  -- v0.80.0 · AF-94: en el despido objetivo, la exención llega hasta lo que correspondería por improcedente (con sus
  --           topes), no solo hasta los 20 días (art. 7.e LIRPF); en el improcedente reconocido, hasta la legal.
  --           El máximo exento, 180.000 €. La cotización no cambia: solo se excluye la legal de la causa.
  if v_dpy > 0 then v_unfair := erp.termination_unfair_amount(v_start, v_months, v_daily, v_annual); end if;
  if p_cause = 'objective' then v_exempt := least(v_paid, greatest(v_legal, v_unfair), 180000);
  elsif v_exempt_cause then v_exempt := least(v_legal, 180000); end if;
  v_tax_ind := v_paid - v_exempt;
  -- lo que tributa, con la reducción del 30 % si se generó en más de dos años (art. 18.2 LIRPF)
  if v_tax_ind > 0 and v_rel > 24 then v_red_ind := round(v_tax_ind * 0.30, 2); end if;
  v_ind_irpf := v_tax_ind - v_red_ind;
  if v_paid <> 0 then
    if v_legal <> 0 then
      v_lines := v_lines || jsonb_build_object('section', 'indemnity', 'concept', 'indemnity_legal', 'qty', round(v_months / 12.0, 4),
        'days_per_year', v_dpy, 'price', v_daily, 'amount', v_legal, 'salary_kind', 'non_salary', 'contributes', false,
        'tax', case when v_exempt_cause then 'exempt' else 'taxable' end, 'unit', 'unit', 'variable', false);
    end if;
    if v_excess <> 0 then
      v_lines := v_lines || jsonb_build_object('section', 'indemnity', 'concept', 'indemnity_excess', 'amount', v_excess,
        'salary_kind', 'non_salary', 'contributes', true, 'tax', case when v_exempt >= v_paid then 'exempt' else 'taxable' end,
        'unit', 'unit', 'variable', false);
    end if;
  end if;

  -- ---------- §2.4 · liquidación complementaria: las vacaciones (y el exceso de indemnización) con los mismos tipos ----------
  v_comp_base := v_vac + v_excess;
  if v_comp_base <> 0 then
    v_lines := v_lines || jsonb_build_object('section', 'base', 'concept', 'comp_base', 'amount', v_comp_base);
    for r in select * from erp.ss_rates s where s.year = v_year and s.concept not like 'overtime%' and s.concept not like 'solidarity%'
             and s.concept <> case e.contract_type when 'temporary' then 'unemployment_indefinite' else 'unemployment_temporary' end
             order by s.sort loop
      v_ar := round(v_comp_base * r.employer_pct / 100, 2); v_ae := round(v_comp_base * r.employee_pct / 100, 2);
      v_cer := v_cer + v_ar; v_cee := v_cee + v_ae;
      v_cdet := v_cdet || jsonb_build_object('concept', 'comp_' || r.concept, 'name', r.name, 'name_en', r.name_en, 'base', v_comp_base,
                                             'employer_pct', r.employer_pct, 'employee_pct', r.employee_pct, 'employer', v_ar, 'employee', v_ae, 'comp', true);
    end loop;
    v_ar := round(v_comp_base * e.at_ep_pct / 100, 2); v_cer := v_cer + v_ar;
    v_cdet := v_cdet || jsonb_build_object('concept', 'comp_at_ep', 'name', 'Accidentes de trabajo y enfermedades profesionales',
      'name_en', 'Work accidents and occupational diseases', 'base', v_comp_base, 'employer_pct', e.at_ep_pct, 'employee_pct', 0,
      'employer', v_ar, 'employee', 0, 'comp', true);
  end if;
  v_ee := v_mee + v_cee; v_er := v_mer + v_cer;
  -- líneas de las cuotas: las del mes y las de la complementaria
  select v_lines || coalesce(jsonb_agg(jsonb_build_object('section', 'employee', 'concept', z->>'concept', 'name', z->>'name', 'name_en', z->>'name_en',
           'base', (z->>'base')::numeric, 'pct', (z->>'employee_pct')::numeric, 'amount', (z->>'employee')::numeric) order by o), '[]')
    into v_lines
  from jsonb_array_elements(v_mdet || v_cdet) with ordinality x(z, o) where (z->>'employee')::numeric <> 0;

  -- ---------- §2.5 · IRPF: regularización al cese (ya no quedan meses por cobrar) ----------
  v_irpf_base := v_taxable + v_vac + v_pending + v_tax_ind;          -- sobre lo que se retiene
  v_quota_base := v_taxable + v_vac + v_pending + v_ind_irpf;        -- lo que cuenta para el tipo (con la reducción)
  if e.irpf_auto then
    e2 := e; e2.end_date := p_date;                                  -- sin previsión: los meses que quedan son 0
    ic := erp.irpf_compute(e2, v_period, jsonb_build_object('irpf_base', v_quota_base, 'ss_employee', v_ee));
    v_pct := (ic->>'pct')::numeric;
  else
    v_pct := e.irpf_pct;
  end if;
  v_irpf := round(v_irpf_base * v_pct / 100, 2);
  v_lines := v_lines || jsonb_build_object('section', 'irpf', 'concept', 'irpf', 'base', v_irpf_base, 'pct', v_pct, 'amount', v_irpf);
  select v_lines || coalesce(jsonb_agg(jsonb_build_object('section', 'employer', 'concept', z->>'concept', 'name', z->>'name', 'name_en', z->>'name_en',
           'base', (z->>'base')::numeric, 'pct', (z->>'employer_pct')::numeric, 'amount', (z->>'employer')::numeric) order by o), '[]')
    into v_lines
  from jsonb_array_elements(v_mdet || v_cdet) with ordinality x(z, o) where (z->>'employer')::numeric <> 0;

  v_gross := v_month + v_vac + v_pending + v_paid;                   -- total devengado (lo que se cobra antes de descuentos)
  v_net := v_gross - v_ee - v_irpf;
  return jsonb_build_object(
    'employee_id', e.id, 'code', e.code, 'name', e.name, 'contract_type', e.contract_type, 'agreement_group', e.agreement_group,
    'date', p_date, 'period', v_period, 'cause', p_cause, 'recognized', coalesce(p_recognized, false), 'agreed', p_agreed,
    'warnings', v_warn || coalesce(c->'warnings', '[]'),
    'month', jsonb_build_object('days', v_days, 'salary', v_month, 'overtime', v_ot, 'taxable', v_taxable, 'cc_base', v_cc, 'cp_base', v_cp,
                                'ss_employee', v_mee, 'ss_employer', v_mer),
    'extras', jsonb_build_object('count', v_extras, 'prorated', v_prorated, 'base', v_extra_base, 'previous', v_prev, 'this_month', v_acc, 'pending', v_pending),
    'holidays', jsonb_build_object('from', v_from, 'days_in_year', v_dyear, 'accrued', v_accrued, 'taken', coalesce(p_taken, 0),
                                   'days', v_vdays, 'day_salary', round(v_vday, 4), 'amount', v_vac),
    'regulator', jsonb_build_object('annual', v_annual, 'daily', v_daily, 'monthly', v_monthly, 'bonuses', v_bonus),
    'service', jsonb_build_object('start', v_start, 'months', v_months, 'years', round(v_months / 12.0, 4), 'months_pre_2012', v_mpre),
    'indemnity', jsonb_build_object('days_per_year', v_dpy, 'raw', v_legal_raw, 'cap_months', v_cap_m, 'cap', v_cap, 'capped', v_capped,
                                    'legal', v_legal, 'paid', v_paid, 'excess', v_excess, 'exempt_cause', v_exempt_cause, 'exempt', v_exempt,
                                    'unfair_limit', v_unfair,
                                    'taxable', v_tax_ind, 'reduction', v_red_ind, 'no_contribution', v_legal, 'contributes', v_excess),
    'complementary', jsonb_build_object('base', v_comp_base, 'ss_employee', v_cee, 'ss_employer', v_cer, 'detail', v_cdet),
    'ss_detail', v_mdet || v_cdet,
    'irpf_detail', ic, 'irpf_auto', e.irpf_auto, 'irpf_base', v_irpf_base, 'irpf_quota_base', v_quota_base, 'irpf_pct', v_pct, 'irpf', v_irpf,
    'irpf_quota', (ic->>'quota')::numeric,
    'gross', v_gross, 'ss_employee', v_ee, 'ss_employer', v_er, 'net', v_net,
    'cost', v_gross - v_pending + v_acc + v_er,
    'entry', jsonb_build_object('a640', v_month + v_vac + v_acc, 'a641', v_paid, 'a642', v_er, 'a465_debit', v_pending,
                                'a476', v_ee + v_er, 'a4751', v_irpf, 'a465', v_net + v_acc),
    'lines', v_lines);
end $function$
;

CREATE OR REPLACE FUNCTION erp.save_agreement(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_year int := (p->>'year')::int; v_id uuid; x jsonb; i int := 0;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payroll in this company'; end if;
  if v_year is null then raise exception 'The year is required'; end if;
  if jsonb_array_length(coalesce(p->'groups', '[]')) = 0 then raise exception 'The agreement needs at least one professional group'; end if;
  if exists (select 1 from erp.payroll_runs r where r.company_id = v_company and r.status = 'posted' and extract(year from r.period) = v_year) then
    raise exception 'There are payrolls posted in %: undo them to change the agreement', v_year;
  end if;
  if coalesce(p->>'table_kind', 'lab') = 'official' and length(btrim(coalesce(p->>'official_ref', ''))) < 3 then raise exception 'An official table needs its reference in the gazette'; end if;   -- v1.10.0
  insert into erp.labor_agreements (company_id, year, name, seniority_amount, seniority_years, extra_payments, extra_prorated,
                                    extra_with_seniority, overtime_price, table_kind, official_ref, valid_from, valid_to, weekly_hours)
  values (v_company, v_year, coalesce(nullif(btrim(p->>'name'), ''), 'Convenio de práctica ' || v_year),
          coalesce((p->>'seniority_amount')::numeric, 0), coalesce((p->>'seniority_years')::int, 3),
          coalesce((p->>'extra_payments')::int, 2), coalesce((p->>'extra_prorated')::boolean, true),
          coalesce((p->>'extra_with_seniority')::boolean, true), coalesce((p->>'overtime_price')::numeric, 0),
          coalesce(nullif(p->>'table_kind', ''), 'lab'), nullif(btrim(p->>'official_ref'), ''), nullif(p->>'valid_from', '')::date, nullif(p->>'valid_to', '')::date, nullif(p->>'weekly_hours', '')::numeric)
  on conflict (company_id, year) do update set name = excluded.name, seniority_amount = excluded.seniority_amount,
    seniority_years = excluded.seniority_years, extra_payments = excluded.extra_payments, extra_prorated = excluded.extra_prorated,
    extra_with_seniority = excluded.extra_with_seniority, overtime_price = excluded.overtime_price,
    table_kind = excluded.table_kind, official_ref = excluded.official_ref, valid_from = excluded.valid_from, valid_to = excluded.valid_to, weekly_hours = excluded.weekly_hours
  returning id into v_id;
  delete from erp.agreement_groups where agreement_id = v_id;
  delete from erp.agreement_bonuses where agreement_id = v_id;
  for x in select * from jsonb_array_elements(p->'groups') loop
    i := i + 1;
    if coalesce((x->>'base_salary')::numeric, 0) <= 0 then raise exception 'The base salary must be greater than zero'; end if;
    insert into erp.agreement_groups (agreement_id, company_id, code, name, name_en, ss_group, base_salary, sort, salary_unit, area, level)
    values (v_id, v_company, upper(btrim(x->>'code')), btrim(x->>'name'), nullif(btrim(x->>'name_en'), ''), (x->>'ss_group')::int,
            round((x->>'base_salary')::numeric, 2), i, coalesce(nullif(x->>'salary_unit', ''), 'month'), nullif(btrim(x->>'area'), ''), nullif(btrim(x->>'level'), ''));
  end loop;
  i := 0;
  for x in select * from jsonb_array_elements(coalesce(p->'bonuses', '[]')) loop
    i := i + 1;
    insert into erp.agreement_bonuses (agreement_id, company_id, code, name, name_en, amount, contributes, sort, salary_kind, tax, unit, variable)
    values (v_id, v_company, upper(btrim(x->>'code')), btrim(x->>'name'), nullif(btrim(x->>'name_en'), ''),
            round(coalesce((x->>'amount')::numeric, 0), 2), coalesce((x->>'contributes')::boolean, true), i,
            coalesce(nullif(x->>'salary_kind', ''), 'salary'), coalesce(nullif(x->>'tax', ''), 'taxable'),
            coalesce(nullif(x->>'unit', ''), 'month'), coalesce((x->>'variable')::boolean, false));
  end loop;
  return v_id;
end $function$
;

CREATE OR REPLACE FUNCTION erp.copy_agreement(p_company uuid, p_from integer, p_to integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare a erp.labor_agreements; v_id uuid;
begin
  if not erp.can_write(p_company) then raise exception 'No permission to register payroll in this company'; end if;
  select * into a from erp.labor_agreements where company_id = p_company and year = p_from;
  if not found then raise exception 'There is no agreement for %', p_from; end if;
  if exists (select 1 from erp.labor_agreements where company_id = p_company and year = p_to) then
    raise exception 'The agreement for % already exists', p_to;
  end if;
  insert into erp.labor_agreements (company_id, year, name, seniority_amount, seniority_years, extra_payments, extra_prorated,
                                    extra_with_seniority, overtime_price, weekly_hours)
  values (p_company, p_to, replace(a.name, p_from::text, p_to::text), a.seniority_amount, a.seniority_years, a.extra_payments,
          a.extra_prorated, a.extra_with_seniority, a.overtime_price, a.weekly_hours)   -- v1.10.0: la copia nace como tabla de laboratorio, aunque la otra sea oficial: ese año no se ha leído
  returning id into v_id;
  insert into erp.agreement_groups (agreement_id, company_id, code, name, name_en, ss_group, base_salary, sort, salary_unit, area, level)
  select v_id, p_company, code, name, name_en, ss_group, base_salary, sort, salary_unit, area, level from erp.agreement_groups where agreement_id = a.id;
  insert into erp.agreement_bonuses (agreement_id, company_id, code, name, name_en, amount, contributes, sort, salary_kind, tax, unit, variable)
  select v_id, p_company, code, name, name_en, amount, contributes, sort, salary_kind, tax, unit, variable
  from erp.agreement_bonuses where agreement_id = a.id;
  return v_id;
end $function$
;

CREATE OR REPLACE FUNCTION erp.save_workforce_person(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_emp uuid := nullif(p->>'employee_id', '')::uuid; v_staff uuid := nullif(p->>'staff_id', '')::uuid; v_post text := btrim(coalesce(p->>'post', '')); v_id uuid;
  v_hours numeric := coalesce(nullif(p->>'hours_day', '')::numeric, 8); v_wage numeric := coalesce(nullif(p->>'hour_wage', '')::numeric, 0); v_from date := nullif(p->>'start_date', '')::date; v_to date := nullif(p->>'end_date', '')::date; v_month numeric := nullif(p->>'month_hours', '')::numeric;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if num_nonnulls(v_emp, v_staff) <> 1 or not (exists (select 1 from erp.employees where id = v_emp and company_id = v_company) or exists (select 1 from erp.service_staff where id = v_staff and company_id = v_company)) then raise exception 'Choose the person'; end if;
  if length(v_post) not between 1 and 60 then raise exception 'Write the post'; end if;
  if v_hours <= 0 or v_hours > 12 or v_wage < 0 then raise exception 'Check the hours per day (up to 12) and the hourly wage'; end if;
  if v_month <= 0 or v_month > 250 then raise exception 'Check the hours per month (up to 250)'; end if;   -- v1.10.0
  if v_to < v_from then raise exception 'The end date is before the start date'; end if;
  select id into v_id from erp.workforce_people where company_id = v_company and (employee_id = v_emp or staff_id = v_staff);
  if v_id is null then insert into erp.workforce_people (company_id, employee_id, staff_id, post, hours_day, hour_wage, start_date, end_date, month_hours) values (v_company, v_emp, v_staff, v_post, v_hours, v_wage, v_from, v_to, v_month) returning id into v_id;
  else update erp.workforce_people set post = v_post, hours_day = v_hours, hour_wage = v_wage, start_date = v_from, end_date = v_to, month_hours = v_month where id = v_id; end if;
  return jsonb_build_object('id', v_id);
end $function$
;

CREATE OR REPLACE FUNCTION erp.month_close_preview(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_p erp.accounting_periods; v_w jsonb := '[]'::jsonb; v_n int; v_q int; v_tax text;
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed to read this company'; end if;
  v_p := erp.work_period(p_company);
  if v_p.fiscal_year_id is null then raise exception 'There is no open month'; end if;
  -- borradores del mes: no se podrán contabilizar con el mes cerrado
  select count(*) into v_n from erp.journal_entries j
  where j.company_id = p_company and j.status = 'draft' and j.posting_date between v_p.starting_date and v_p.ending_date;
  if v_n > 0 then v_w := v_w || jsonb_build_object('code', 'drafts', 'count', v_n); end if;
  -- la nómina del mes, si hay empleados de alta
  if exists (select 1 from erp.employees m where m.company_id = p_company and m.hire_date <= v_p.ending_date
             and (m.end_date is null or m.end_date >= v_p.starting_date)
             and (m.contract_type <> 'fixed_discontinuous' or erp.activity_days(m.id, v_p.starting_date, v_p.ending_date) > 0))   -- v1.10.0: en inactividad no hay nómina
     and not exists (select 1 from erp.payroll_runs r where r.company_id = p_company and r.period = v_p.ending_date and r.status = 'posted' and r.kind = 'monthly') then
    v_w := v_w || jsonb_build_object('code', 'payroll');
  end if;
  -- al cerrar un trimestre, su liquidación del IVA / IGIC
  if v_p.period_no in (3, 6, 9, 12) then
    v_q := v_p.period_no / 3;
    select case when tax_territory = 'canary_islands' then 'IGIC' else 'VAT' end into v_tax from erp.companies where id = p_company;
    if exists (select 1 from erp.tax_setup s where s.company_id = p_company)
       and not exists (select 1 from erp.tax_settlements t where t.company_id = p_company and t.year = extract(year from v_p.starting_date)
                       and t.quarter = v_q and t.status = 'posted') then
      v_w := v_w || jsonb_build_object('code', 'settlement', 'quarter', v_q, 'tax', v_tax);
    end if;
  end if;
  return jsonb_build_object('year', extract(year from v_p.starting_date)::int, 'month', v_p.period_no,
    'from', v_p.starting_date, 'to', v_p.ending_date, 'december', v_p.period_no = 12,
    'entries', (select count(*) from erp.journal_entries j where j.company_id = p_company and j.status = 'posted'
                and j.posting_date between v_p.starting_date and v_p.ending_date),
    'warnings', v_w);
end $function$
;

CREATE OR REPLACE FUNCTION erp.memory_data(p_company uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_fy  erp.fiscal_years;
  v_co  erp.companies;
  b     jsonb;
  pg    jsonb;
  mv    jsonb;
  v_dist jsonb;
  v_staff numeric;
  v_new jsonb;   -- 0137
  v_paid numeric; v_paid_days numeric; v_pend numeric; v_pend_days numeric;
begin
  if not erp.can_report(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then return null; end if;
  select * into v_co from erp.companies where id = p_company;
  select jsonb_object_agg(f.code, f.amount) into b from erp.financial_statement(p_company, p_year, 'balance') f;
  select jsonb_object_agg(f.code, f.amount) into pg from erp.financial_statement(p_company, p_year, 'pyg') f;
  select jsonb_object_agg(m.prefix, jsonb_build_object('opening', m.opening, 'debit', m.debit, 'credit', m.credit, 'closing', m.closing))
  into mv from erp.memory_moves(p_company, p_year, array[
    '20', '21', '22', '280', '281', '282', '29',              -- inmovilizado, amortización y deterioro
    '25', '26', '53', '54', '43', '44', '57',                 -- activos financieros
    '170', '171', '173', '174', '175', '176', '177', '178', '179', '520', '521', '523', '524', '525', '526', '527', '528', '529',
    '40', '41', '465',                                        -- pasivos financieros
    '100', '102', '103', '104', '110', '112', '113', '114', '115', '118', '119', '120', '121', '129', '557',
    '473', '4752', '474', '479', '630',                       -- situación fiscal
    '600', '601', '602', '61', '640', '641', '642', '643', '644', '649',
    '130', '131', '132', '746', '747']) m;

  -- Aplicación del resultado: la distribución aprobada al año siguiente (si ya se hizo)
  select coalesce(jsonb_agg(jsonb_build_object('account_no', x.account_no, 'name', x.name, 'amount', x.amount) order by x.account_no), '[]')
  into v_dist
  from (select g.account_no, g.name, sum(l.credit - l.debit) as amount
        from erp.equity_operations o
        join erp.journal_lines l on l.entry_id = any (o.entry_ids)
        join erp.gl_accounts g on g.id = l.gl_account_id
        where o.company_id = p_company and o.kind = 'distribution' and o.status <> 'cancelled'
          and o.op_date > v_fy.ending_date and o.op_date <= v_fy.ending_date + interval '1 year'
          and g.account_no not like '129%'
        group by g.account_no, g.name having sum(l.credit - l.debit) <> 0) x;

  -- Plantilla media: los días de alta de cada empleado (ficticio) en el ejercicio / los días del ejercicio
  select coalesce(round(sum(erp.activity_days(em.id, v_fy.starting_date, v_fy.ending_date))::numeric   -- v1.10.0: un fijo discontinuo, sus días de actividad
                        / (v_fy.ending_date - v_fy.starting_date + 1), 2), 0)
  into v_staff
  from erp.employees em where em.company_id = p_company and em.hire_date <= v_fy.ending_date
    and (em.end_date is null or em.end_date >= v_fy.starting_date);

  -- Periodo medio de pago a proveedores: pagos del ejercicio (días desde la factura) y facturas pendientes al cierre
  select coalesce(sum(a.amount), 0), coalesce(sum(a.amount * (p.payment_date - i.invoice_date)), 0)
  into v_paid, v_paid_days
  from erp.payment_applications a
  join erp.payments p on p.id = a.payment_id
  join erp.invoices i on i.id = a.invoice_id
  where a.company_id = p_company and i.invoice_type = 'purchase' and a.unapplied_on is null and p.cancelled_on is null
    and p.payment_date between v_fy.starting_date and v_fy.ending_date
    and not exists (select 1 from erp.bills bl where bl.payment_id = p.id);
  select coalesce(sum(o.pending), 0), coalesce(sum(o.pending * (v_fy.ending_date - i.invoice_date)), 0)
  into v_pend, v_pend_days
  from erp.open_items(p_company, v_fy.ending_date) o join erp.invoices i on i.id = o.invoice_id
  where o.invoice_type = 'purchase' and o.pending > 0;

  -- 0137 · v0.98.0: hechos posteriores, partes vinculadas, comparativos reexpresados y cambios de estimación
  v_new := jsonb_build_object(
    'subsequent', coalesce((select jsonb_agg(jsonb_build_object('date', s.event_date, 'description', s.description, 'kind', s.kind, 'effect', s.estimated_effect,
        'notes', s.notes, 'partner', (select bp.name from erp.business_partners bp where bp.id = s.partner_id)) order by s.event_date, s.created_at)
      from erp.subsequent_events s where s.company_id = p_company and s.year = p_year and s.status = 'active'), '[]'),
    'formulated_on', (select f.formulated_on from erp.accounts_formulations f where f.company_id = p_company and f.year = p_year),
    'related', erp.related_party_summary(p_company, p_year),
    'restatements', coalesce((select jsonb_agg(jsonb_build_object('code', a.code, 'kind', a.kind, 'affected_year', a.affected_year, 'date', a.adjustment_date,
        'description', a.description, 'gross', a.gross, 'tax', a.tax, 'net', a.net, 'restate', a.restate_comparatives) order by a.code)
      from erp.prior_period_adjustments a where a.company_id = p_company and a.status = 'active' and a.adjustment_date between v_fy.starting_date and v_fy.ending_date), '[]'),
    'estimates', coalesce((select jsonb_agg(jsonb_build_object('asset', fa.name, 'date', c.effective_date, 'old_life_months', c.old_life_months, 'new_life_months', c.new_life_months,
        'old_residual', c.old_residual, 'new_residual', c.new_residual, 'old_monthly', c.old_monthly, 'new_monthly', c.new_monthly, 'reason', c.reason) order by c.effective_date, fa.code)
      from erp.asset_estimate_changes c join erp.fixed_assets fa on fa.id = c.asset_id
      where c.company_id = p_company and c.effective_date between v_fy.starting_date and v_fy.ending_date), '[]'));

  return v_new || jsonb_build_object(
    'company', jsonb_build_object('name', v_co.name, 'vat_no', v_co.vat_registration_no, 'legal_form', v_co.legal_form,
                                  'currency', v_co.currency_code, 'territory', v_co.tax_territory),
    'year', p_year, 'starting_date', v_fy.starting_date, 'ending_date', v_fy.ending_date, 'status', v_fy.status,
    'balance', b, 'pyg', pg, 'moves', mv, 'distribution', v_dist,
    'result', coalesce((pg->>'PD')::numeric, 0),
    'staff_avg', v_staff,
    'pmp', jsonb_build_object('paid', v_paid, 'paid_ratio', case when v_paid > 0 then round(v_paid_days / v_paid, 1) end,
                              'pending', v_pend, 'pending_ratio', case when v_pend > 0 then round(v_pend_days / v_pend, 1) end,
                              'days', case when v_paid + v_pend > 0 then round((v_paid_days + v_pend_days) / (v_paid + v_pend), 1) end));
end $function$
;

CREATE OR REPLACE FUNCTION erp.capacity_people(p_company uuid, p_from date, p_to date, p_known date)
 RETURNS TABLE(id uuid, employee_id uuid, name text, post text, hours_day numeric, hour_wage numeric, at_ep numeric, days integer, absent integer, reason text, absent_from date, absent_to date, overtime numeric, capacity numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  with d as (select c.day from erp.calendar_days(p_company, p_from, p_to) c where c.weight > 0),
  w as (select p.*, coalesce(e.name, s.name) as who, e.at_ep_pct, coalesce(e.contract_type = 'fixed_discontinuous', false) as fd, greatest(p.start_date, e.hire_date, s.start_date) as f, least(p.end_date, e.end_date, s.end_date) as t
        from erp.workforce_people p left join erp.employees e on e.id = p.employee_id left join erp.service_staff s on s.id = p.staff_id where p.company_id = p_company),
  -- v1.10.0 · un fijo discontinuo solo cuenta en sus periodos de actividad, y desde que se le llama
  k as (select x.* from erp.activity_periods x where x.company_id = p_company and x.status <> 'cancelled' and x.notice_date <= p_known and x.start_date <= p_to and coalesce(x.end_date, p_to) >= p_from),
  a as (select x.* from erp.workforce_availability x where x.company_id = p_company and not x.available and x.day between p_from and p_to and coalesce(x.known_on, x.day - 366) <= p_known),
  q as (select w.*, (select count(*) from d where d.day >= coalesce(w.f, d.day) and d.day <= coalesce(w.t, d.day) and not exists (select 1 from a where a.person_id = w.id and a.day = d.day)
                       and (not w.fd or exists (select 1 from k where k.employee_id = w.employee_id and d.day >= k.start_date and d.day <= coalesce(k.end_date, d.day))))::int as n
        from w where coalesce(w.f, p_to) <= p_to and coalesce(w.t, p_from) >= p_from and (not w.fd or exists (select 1 from k where k.employee_id = w.employee_id)))
  select q.id, q.employee_id, q.who, q.post, q.hours_day, q.hour_wage, q.at_ep_pct, q.n,
         (select count(*) from d join a on a.day = d.day where a.person_id = q.id)::int,
         (select a.reason from a where a.person_id = q.id order by a.day limit 1), (select min(a.day) from a where a.person_id = q.id), (select max(a.day) from a where a.person_id = q.id),
         -- las extras del año: las de fuerza mayor no cuentan (art. 35.3 ET); las compensadas con descanso no están en la nómina
         coalesce((select sum(h.extra_hours) from erp.payroll_hours h where h.employee_id = q.employee_id and h.overtime_kind = 'ordinary'
                   and h.period between date_trunc('year', p_from)::date and (date_trunc('month', p_from) + interval '1 month')::date - 1), 0),
         -- v1.10.0 · con sus horas al mes, la parte que toca a esos días; sin ellas, días por horas al día
         case when q.month_hours is null then q.n * q.hours_day
              else round(q.month_hours * q.n / nullif((select count(*) from erp.calendar_days(p_company, date_trunc('month', p_from)::date, (date_trunc('month', p_from) + interval '1 month')::date - 1) c where c.weight > 0), 0), 2) end
  from q;
$function$;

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
           case when d >= f then (select sum(w.capacity) from erp.capacity_people(p_company, f, d, d) w where w.post = g.code) end, g.rate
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
           case when d >= f then (select sum(w.capacity) from erp.capacity_people(p_company, f, d, d) w where w.post = n.post) end,
           (select sum(case l.section when 'income' then l.amount else -l.amount end) from erp.flash_model_lines(p_company, v_y, v_m) l where l.section <> 'fixed') / nullif(q.plan, 0)
    from n cross join q where q.plan is not null;
  end if;
end $function$
;

CREATE OR REPLACE FUNCTION erp.capacity_core(p_company uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date; t date; v_engine text; v_missing text; v_posts jsonb; v_items jsonb; v_people jsonb; v_days int; v_share numeric; v_pool jsonb; v_seasonal jsonb; v_part numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_date is null then raise exception 'Choose the day'; end if;
  f := date_trunc('month', p_date)::date; t := (f + interval '1 month')::date - 1; v_engine := erp.flash_engine_of(p_company, extract(year from f)::int);
  v_missing := case when v_engine not in ('factory', 'services', 'hotel') then 'engine'
    when v_engine = 'factory' and not exists (select 1 from erp.flash_factory_plan(p_company, extract(year from f)::int, extract(month from f)::int) x where x.kind = 'product') then 'plan'
    when v_engine = 'services' and not exists (select 1 from erp.budget_models b where b.company_id = p_company and b.year = extract(year from f) and b.daily ? 'grades') then 'plan'
    when v_engine = 'hotel' and not exists (select 1 from erp.capacity_load(p_company, v_engine, f, p_date - 1)) then 'norms'   -- v1.7.0
    when v_engine = 'hotel' and not exists (select 1 from erp.capacity_people(p_company, p_date, t, p_date)) then 'people'   -- v1.10.0: nadie de la plantilla ese mes
    when not exists (select 1 from erp.workforce_people where company_id = p_company) then 'people'
    when not exists (select 1 from erp.capacity_load(p_company, v_engine, f, p_date - 1)) then 'norms' end;
  if v_missing is not null then return jsonb_build_object('ready', false, 'missing', v_missing, 'date', p_date, 'month', f, 'engine', v_engine)
      -- v1.7.0: en un hotel sin turnos, al menos las horas que pide la previsión
      || case when v_engine = 'hotel' and v_missing = 'people' then (select jsonb_build_object('need', jsonb_agg(jsonb_build_object('post', x.post, 'label', x.post_name, 'label_en', x.post_name_en, 'units', x.plan, 'hours', round(x.plan * x.hours_unit, 2),
           'real_hours', (select b.housekeeping_hours from erp.business_facts b where b.company_id = p_company and b.year = extract(year from f) and b.month = extract(month from f))) order by x.post)) from erp.capacity_load(p_company, v_engine, f, p_date - 1) x) else '{}'::jsonb end; end if;
  select count(*) filter (where c.weight > 0 and c.day >= p_date), coalesce(sum(c.weight) filter (where c.day < p_date), 0) / nullif(sum(c.weight), 0) into v_days, v_share from erp.calendar_days(p_company, f, t) c;
  select jsonb_agg(to_jsonb(w) order by w.post, w.name) into v_people from erp.capacity_people(p_company, p_date, t, p_date) w;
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
  -- v1.10.0 · los puestos con fijos discontinuos, y quién queda en la bolsa: por antigüedad, con lo que cobraría y las horas que daría hasta fin de mes
  select jsonb_agg(distinct p.post) into v_seasonal from erp.workforce_people p join erp.employees e on e.id = p.employee_id where p.company_id = p_company and e.contract_type = 'fixed_discontinuous' and coalesce(e.end_date, t) >= f and coalesce(p.start_date, t) <= t and coalesce(p.end_date, t) >= f;
  if v_seasonal is not null then
    v_part := (t - p_date + 1)::numeric / (t - f + 1);
    select jsonb_agg(jsonb_build_object('employee_id', q.employee_id, 'name', q.name, 'since', q.seniority_date, 'post', p.post, 'at_ep', e.at_ep_pct, 'pay', round(erp.agreement_month_pay(e, p_date) * v_part, 2),
        'hours', case when p.month_hours is null then v_days * p.hours_day else round(p.month_hours * v_part, 2) end) order by q.rank) into v_pool
    from erp.call_up_queue(p_company, p_date, t) q join erp.workforce_people p on p.employee_id = q.employee_id join erp.employees e on e.id = q.employee_id where coalesce(p.start_date, t) <= t and coalesce(p.end_date, t) >= t;
  end if;
  return jsonb_build_object('ready', true, 'date', p_date, 'data_date', p_date - 1, 'month', f, 'month_end', t, 'engine', v_engine, 'unit', case v_engine when 'factory' then 'box' when 'hotel' then 'night' else 'billable_hour' end,
    'days_left', v_days, 'posts', v_posts, 'items', v_items, 'people', coalesce(v_people, '[]'))
    || case when v_seasonal is not null then jsonb_build_object('seasonal', v_seasonal, 'pool', coalesce(v_pool, '[]')) else '{}' end
    || coalesce((select jsonb_build_object('forecast', jsonb_build_object('cut', o.cut_date, 'nights', o.nights)) from erp.operation_forecasts o where v_engine = 'hotel' and o.company_id = p_company and o.month = f), '{}');
end $function$
;

CREATE OR REPLACE FUNCTION erp.capacity_balance(p_company uuid, p_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare c jsonb; v_posts jsonb; v_total jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  c := erp.capacity_core(p_company, coalesce(p_date, erp.flash_default_date(p_company)));
  if not (c->>'ready')::boolean then return c; end if;
  with p as (select o, x, (x->>'norm')::numeric as n, (x->>'real')::numeric as r, (x->>'capacity')::numeric as k from jsonb_array_elements(c->'posts') with ordinality q(x, o))
  select jsonb_agg(jsonb_build_object('post', x->>'post', 'label', x->>'label', 'label_en', x->>'label_en', 'left', (x->>'left')::numeric, 'people', x->'people', 'total', x->'total', 'capacity', round(k, 2),
      'norm', jsonb_build_object('hours', round(n, 2), 'missing', round(greatest(n - k, 0), 2), 'spare', round(greatest(k - n, 0), 2), 'hours_unit', round(n / nullif((x->>'left')::numeric, 0), 4)),
      'real', case when r is not null then jsonb_build_object('hours', round(r, 2), 'missing', round(greatest(r - k, 0), 2), 'spare', round(greatest(k - r, 0), 2), 'hours_unit', round(r / nullif((x->>'left')::numeric, 0), 4),
                'done', (x->>'done')::numeric, 'used', round((x->>'used')::numeric, 2)) end) order by o),
    -- las horas que le sobran a un puesto no tapan las que le faltan a otro
    jsonb_build_object('left', sum((x->>'left')::numeric), 'people', sum((x->>'people')::int), 'total', sum((x->>'total')::int), 'capacity', round(sum(k), 2),
      'norm', jsonb_build_object('hours', round(sum(n), 2), 'missing', round(sum(greatest(n - k, 0)), 2)),
      'real', case when count(r) = count(*) then jsonb_build_object('hours', round(sum(r), 2), 'missing', round(sum(greatest(r - k, 0)), 2)) end)
    into v_posts, v_total from p;
  return (c - 'posts' - 'people' - 'items' - 'pool' - 'seasonal') || case when c ? 'pool' then jsonb_build_object('pool', jsonb_array_length(c->'pool')) else '{}' end || jsonb_build_object('posts', v_posts, 'total', v_total,
    'absent', (select coalesce(jsonb_agg(jsonb_build_object('name', x->>'name', 'post', x->>'post', 'reason', x->>'reason', 'from', x->>'absent_from', 'to', x->>'absent_to', 'days', (x->>'absent')::int) order by x->>'absent_from', x->>'name'), '[]')
               from jsonb_array_elements(c->'people') x where (x->>'absent')::int > 0));
end $function$
;

CREATE OR REPLACE FUNCTION erp.capacity_overtime_cost(p_hours numeric, p_wage numeric, p_overtime_pct numeric, p_ss_pct numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select round(p_hours * round(p_wage * p_overtime_pct / 100, 2) * (1 + p_ss_pct / 100), 2);
$function$
;

CREATE OR REPLACE FUNCTION erp.capacity_overtime(c jsonb, k jsonb, p_reading text, p_less jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare p record; v_need numeric; v_all numeric := 0; v_done numeric := 0; v_cost numeric := 0; v_room numeric[]; v_share numeric[]; v_who jsonb[]; i int; v_people jsonb := '[]'; v_extra jsonb := '{}'; v_total numeric; v_pct numeric; v_pay numeric := 0;
begin
  for p in select x->>'post' as post, greatest((x->>p_reading)::numeric - (x->>'capacity')::numeric - coalesce((p_less->>(x->>'post'))::numeric, 0), 0) as missing from jsonb_array_elements(c->'posts') x loop
    v_need := ceil(round(p.missing, 2)); v_all := v_all + v_need; continue when v_need = 0;
    select array_agg(x order by x->>'name'), array_agg(greatest(least((k->>'overtime_cap')::numeric - (x->>'overtime')::numeric, (24 - (k->>'rest_hours')::numeric - (x->>'hours_day')::numeric) * (x->>'days')::int), 0) order by x->>'name')
      into v_who, v_room from jsonb_array_elements(c->'people') x where x->>'post' = p.post and (x->>'days')::int > 0;
    continue when v_who is null;
    v_share := erp.capacity_share(v_need, v_room); v_total := 0;
    for i in 1..cardinality(v_who) loop
      v_total := v_total + v_share[i]; v_pct := erp.capacity_ss_pct((k->>'ss_pct')::numeric, 'overtime', extract(year from (c->>'month')::date)::int, (v_who[i]->>'at_ep')::numeric);
      v_pay := v_pay + v_share[i] * round((v_who[i]->>'hour_wage')::numeric * (k->>'overtime_pct')::numeric / 100, 2);
      v_cost := v_cost + v_share[i] * round((v_who[i]->>'hour_wage')::numeric * (k->>'overtime_pct')::numeric / 100, 2) * (1 + v_pct / 100);
      v_people := v_people || jsonb_build_object('name', v_who[i]->>'name', 'before', (v_who[i]->>'overtime')::numeric, 'hours', v_share[i], 'after', (v_who[i]->>'overtime')::numeric + v_share[i], 'room', v_room[i],
        'warning', case when (v_who[i]->>'overtime')::numeric + v_share[i] >= (k->>'overtime_cap')::numeric then 'cap' when (v_who[i]->>'overtime')::numeric + v_share[i] >= (k->>'overtime_warn')::numeric then 'near'
                        when v_share[i] >= v_room[i] and v_share[i] < v_need then 'rest' end);
    end loop;
    v_done := v_done + v_total; v_extra := v_extra || jsonb_build_object(p.post, v_total);
  end loop;
  return jsonb_build_object('hours', v_all, 'covered', v_done, 'fits', v_done >= v_all, 'pay', round(v_pay, 2), 'cost', round(v_cost, 2), 'people', v_people, 'extra', v_extra);
end $function$
;

CREATE OR REPLACE FUNCTION erp.capacity_reading(c jsonb, k jsonb, p_reading text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare z jsonb; a jsonb; b jsonb; v_a jsonb; v_b jsonb; p record; t record; v_days int := (c->>'days_left')::int; v_wage numeric; v_hours numeric; v_calendar int := (c->>'month_end')::date - (c->>'date')::date + 1; v_loss jsonb; v_put jsonb; v_at_ep numeric; v_ss numeric; v_x jsonb; q jsonb; v_n int := 0; v_h numeric := 0; v_pay numeric := 0; v_cost numeric := 0; v_who jsonb := '[]';
begin
  if exists (select 1 from jsonb_array_elements(c->'posts') x where x->>p_reading is null) then return null; end if;
  z := erp.capacity_loss(c, p_reading);
  -- A · horas extra
  a := erp.capacity_overtime(c, k, p_reading); v_loss := erp.capacity_loss(c, p_reading, a->'extra');
  v_a := (a - 'extra') || jsonb_build_object('lost', v_loss, 'saved', (z->>'amount')::numeric - (v_loss->>'amount')::numeric, 'result', (z->>'amount')::numeric - (v_loss->>'amount')::numeric - (a->>'cost')::numeric);
  -- B · un temporal en el puesto al que más horas le faltan, desde hoy hasta fin de mes, y las extras que aún falten
  select x->>'post' as post, x->>'label' as label, x->>'label_en' as label_en, (x->>p_reading)::numeric - (x->>'capacity')::numeric as missing into p from jsonb_array_elements(c->'posts') x order by 4 desc limit 1;
  select max((x->>'hours_day')::numeric), avg((x->>'hour_wage')::numeric), avg((x->>'at_ep')::numeric) into v_hours, v_wage, v_at_ep from jsonb_array_elements(c->'people') x where x->>'post' = p.post;
  -- v1.10.0 · el trabajo que se repite cada temporada no se cubre con temporales: se llama a los fijos discontinuos (art. 16.1 ET)
  if c->'seasonal' ? p.post then null;   -- más abajo
  elsif p.missing > 0 and v_days > (k->>'training_days')::int and v_hours is not null then
    v_wage := coalesce((k->>'temp_wage')::numeric, v_wage); v_ss := erp.capacity_ss_pct((k->>'ss_pct')::numeric, 'temporary', extract(year from (c->>'month')::date)::int, v_at_ep);
    select * into t from erp.capacity_temp_cost(v_days, v_hours, v_wage, v_ss, v_calendar, (k->>'severance_days')::numeric);
    v_put := jsonb_build_object(p.post, (v_days - (k->>'training_days')::int) * v_hours);
    b := erp.capacity_overtime(c, k, p_reading, v_put);
    v_x := (b->'extra') || jsonb_build_object(p.post, (v_put->>p.post)::numeric + coalesce((b->'extra'->>p.post)::numeric, 0));
    v_loss := erp.capacity_loss(c, p_reading, v_x);
    v_b := jsonb_build_object('possible', true, 'post', p.label, 'post_en', p.label_en, 'days', v_days, 'calendar_days', v_calendar, 'productive_hours', (v_put->>p.post)::numeric, 'gross', round(v_days * v_hours * v_wage, 2),
      'pay', t.pay, 'severance', t.severance, 'overtime', b - 'extra', 'fits', b->'fits', 'cost', t.total + (b->>'cost')::numeric, 'lost', v_loss, 'saved', (z->>'amount')::numeric - (v_loss->>'amount')::numeric,
      'result', (z->>'amount')::numeric - (v_loss->>'amount')::numeric - t.total - (b->>'cost')::numeric);
  else v_b := jsonb_build_object('possible', false, 'why', case when p.missing > 0 then 'no_days' else 'not_needed' end); end if;
  -- B, en un puesto con fijos discontinuos · llamar a la bolsa: las personas que hagan falta, por antigüedad, y las extras que aún falten
  if c->'seasonal' ? p.post then
    if p.missing > 0 then
      for q in select x from jsonb_array_elements(c->'pool') with ordinality z(x, o) where x->>'post' = p.post and (x->>'hours')::numeric > 0 order by o loop
        exit when v_h >= p.missing;
        v_n := v_n + 1; v_h := v_h + (q->>'hours')::numeric; v_pay := v_pay + (q->>'pay')::numeric; v_who := v_who || (q - 'at_ep' - 'post');
        v_cost := v_cost + (q->>'pay')::numeric * (1 + erp.capacity_ss_pct((k->>'ss_pct')::numeric, 'indefinite', extract(year from (c->>'month')::date)::int, (q->>'at_ep')::numeric) / 100);
      end loop;
    end if;
    if v_n > 0 then
      v_cost := round(v_cost, 2); b := erp.capacity_overtime(c, k, p_reading, jsonb_build_object(p.post, v_h));
      v_x := (b->'extra') || jsonb_build_object(p.post, v_h + coalesce((b->'extra'->>p.post)::numeric, 0)); v_loss := erp.capacity_loss(c, p_reading, v_x);
      v_b := jsonb_build_object('possible', true, 'kind', 'call_up', 'post', p.label, 'post_en', p.label_en, 'number', v_n, 'people', v_who, 'productive_hours', v_h, 'gross', v_pay, 'pay', v_cost, 'overtime', b - 'extra', 'fits', b->'fits',
        'cost', v_cost + (b->>'cost')::numeric, 'lost', v_loss, 'saved', (z->>'amount')::numeric - (v_loss->>'amount')::numeric,
        'result', (z->>'amount')::numeric - (v_loss->>'amount')::numeric - v_cost - (b->>'cost')::numeric, 'less_than_overtime', (a->>'cost')::numeric - v_cost - (b->>'cost')::numeric);
    else v_b := jsonb_build_object('possible', false, 'kind', 'call_up', 'why', case when p.missing > 0 then 'empty_pool' else 'not_needed' end); end if;
  end if;
  return jsonb_build_object('missing', (select round(sum(greatest((x->>p_reading)::numeric - (x->>'capacity')::numeric, 0)), 2) from jsonb_array_elements(c->'posts') x),
    'options', jsonb_build_object('A', v_a, 'B', v_b, 'C', jsonb_build_object('cost', 0, 'lost', z, 'saved', 0, 'result', 0)))
    -- con bolsa, cuál deja más de las que cubren todas las horas. Es una cuenta, no una orden
    || case when c->'seasonal' ? p.post then jsonb_build_object('best', (select o.id from (values ('A', v_a), ('B', v_b)) o(id, x) where (o.x->>'fits')::boolean and (o.x->>'result')::numeric > 0 order by (o.x->>'result')::numeric desc limit 1)) else '{}' end;
end $function$
;

CREATE OR REPLACE FUNCTION erp.capacity_options(p_company uuid, p_date date DEFAULT NULL::date, p_params jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare c jsonb; k jsonb; n jsonb; r jsonb; m jsonb; v_lo text; v_hi text; x jsonb; y jsonb; v jsonb; v_bonus jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  k := erp.capacity_settings_of(p_company, p_params);
  c := erp.capacity_core(p_company, coalesce(p_date, erp.flash_default_date(p_company)));
  if not (c->>'ready')::boolean then return c; end if;
  n := erp.capacity_reading(c, k, 'norm'); r := erp.capacity_reading(c, k, 'real');
  if r is not null and n#>>'{options,A,hours}' <> r#>>'{options,A,hours}' then
    v_lo := case when (n#>>'{options,A,hours}')::numeric < (r#>>'{options,A,hours}')::numeric then 'norm' else 'real' end; v_hi := case v_lo when 'norm' then 'real' else 'norm' end;
    x := erp.capacity_overtime(c, k, v_lo); y := erp.capacity_overtime(c, k, v_hi);
    m := jsonb_build_object('low', v_lo, 'high', v_hi, 'low_hours', x->'covered', 'high_hours', y->'covered',
      -- se hacen las pocas y hacían falta las muchas: se pierden ventas. Se hacen las muchas y sobraban: se pagan de más
      'short', (select jsonb_build_object('units', (q.l->>'units')::numeric, 'amount', (q.l->>'amount')::numeric) from (select erp.capacity_loss(c, v_hi, x->'extra') as l) q),
      'over', jsonb_build_object('hours', (y->>'covered')::numeric - (x->>'covered')::numeric, 'amount', (y->>'cost')::numeric - (x->>'cost')::numeric));
  end if;
  v_bonus := case when c->>'engine' = 'factory' then erp.productivity_bonus(p_company, (c->>'month')::date, (c->>'data_date')::date) end;
  v := jsonb_build_object('per_unit', (k->>'bonus_per_unit')::numeric, 'to_date', v_bonus);
  return (c - 'posts' - 'people' - 'items' - 'pool' - 'seasonal') || jsonb_build_object('params', k, 'readings', jsonb_build_object('norm', n, 'real', r), 'bonus', v, 'mistake', m);
end $function$
;

CREATE OR REPLACE FUNCTION erp.capacity_setup(p_company uuid, p_month date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date; t date; v_engine text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  f := date_trunc('month', coalesce(p_month, erp.flash_default_date(p_company)))::date; t := (f + interval '1 month')::date - 1; v_engine := erp.flash_engine_of(p_company, extract(year from f)::int);
  return jsonb_build_object('month', f, 'engine', v_engine, 'default_date', erp.flash_default_date(p_company), 'settings', erp.capacity_settings_of(p_company),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', w.id, 'employee_id', w.employee_id, 'staff_id', w.staff_id, 'name', coalesce(e.name, s.name), 'post', w.post, 'hours_day', w.hours_day, 'month_hours', w.month_hours, 'capacity', q.capacity, 'fixed_discontinuous', coalesce(e.contract_type = 'fixed_discontinuous', false), 'hour_wage', w.hour_wage, 'start_date', w.start_date, 'end_date', w.end_date,
        'overtime', q.overtime, 'days', q.days,
        'absences', (select coalesce(jsonb_agg(jsonb_build_object('from', z.a, 'to', z.b, 'reason', z.reason, 'days', z.n) order by z.a), '[]')
          from (select min(y.day) as a, max(y.day) as b, y.reason, count(*) as n from (select a.day, a.reason, a.day - (row_number() over (partition by a.reason order by a.day))::int as g from erp.workforce_availability a
                where a.person_id = w.id and not a.available and a.day between f and t) y group by y.g, y.reason) z)) order by w.post, coalesce(e.name, s.name)), '[]')
      from erp.workforce_people w left join erp.employees e on e.id = w.employee_id left join erp.service_staff s on s.id = w.staff_id left join erp.capacity_people(p_company, f, t, t) q on q.id = w.id where w.company_id = p_company),
    'candidates', (select coalesce(jsonb_agg(jsonb_build_object('kind', q.kind, 'id', q.id, 'name', q.name, 'post', q.post) order by q.name), '[]') from (
      select 'employee' as kind, e.id, e.name, null::text as post from erp.employees e where e.company_id = p_company and v_engine <> 'services' and coalesce(e.end_date, t) >= f and not exists (select 1 from erp.workforce_people w where w.employee_id = e.id)
      union all select 'staff', s.id, s.name, s.grade from erp.service_staff s where s.company_id = p_company and v_engine = 'services' and coalesce(s.end_date, t) >= f and not exists (select 1 from erp.workforce_people w where w.staff_id = s.id)) q),
    'norms', (select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'post', n.post, 'product_id', n.product_id, 'product', c.name, 'product_en', c.name_en, 'units_per_hour', n.units_per_hour) order by n.post, c.sort nulls first), '[]')
      from erp.productivity_norms n left join erp.cost_products c on c.id = n.product_id where n.company_id = p_company),
    'products', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'name_en', c.name_en) order by c.sort, c.code), '[]') from erp.cost_products c where c.company_id = p_company),
    'posts', (select coalesce(jsonb_object_agg(q.code, jsonb_build_object('name', q.name, 'name_en', q.name_en)), '{}') from (select distinct on (r.code) r.code, r.name, r.name_en from erp.rate_cards r where r.company_id = p_company order by r.code, r.valid_from desc) q));
end $function$
;

-- ---------------------------------------------------------------------
-- 6) La pantalla «Fijos discontinuos»
-- ---------------------------------------------------------------------
-- Cada persona con su antigüedad en esa fecha, sus periodos y, si es fija discontinua, cómo está y qué viene después
create or replace function erp.seasonal_screen(p_company uuid, p_date date)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_date is null then raise exception 'Choose the day'; end if;
  select coalesce(jsonb_agg(erp.seniority(e.id, p_date) || jsonb_build_object('code', e.code, 'hire_date', e.hire_date, 'end_date', e.end_date, 'agreement_group', e.agreement_group,
      'group_name', (select g.name from erp.agreement_groups g join erp.labor_agreements a on a.id = g.agreement_id where a.company_id = p_company and g.code = e.agreement_group order by a.year desc limit 1),
      'month_pay', erp.agreement_month_pay(e, p_date),
      'active', erp.activity_days(e.id, p_date, p_date) = 1,
      'current', (select to_jsonb(x) from erp.activity_periods x where x.employee_id = e.id and x.status <> 'cancelled' and x.start_date <= p_date and coalesce(x.end_date, p_date) >= p_date limit 1),
      'next', (select to_jsonb(x) from erp.activity_periods x where x.employee_id = e.id and x.status <> 'cancelled' and x.start_date > p_date order by x.start_date limit 1),
      'periods', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'notice_date', x.notice_date, 'start_date', x.start_date, 'end_date', x.end_date, 'status', x.status, 'out_of_order', x.out_of_order,
          -- anular solo se puede antes de la primera nómina de ese periodo
          'cancellable', x.status <> 'cancelled' and not exists (select 1 from erp.payroll_runs r where r.company_id = p_company and r.status = 'posted' and r.kind = 'monthly' and r.period >= x.start_date)) order by x.start_date desc, x.created_at desc), '[]')
        from erp.activity_periods x where x.employee_id = e.id))
      order by coalesce(e.seniority_date, e.hire_date), e.code), '[]') into v
  from erp.employees e where e.company_id = p_company and e.hire_date <= p_date and coalesce(e.end_date, p_date) >= p_date;
  return jsonb_build_object('date', p_date, 'people', v,
    'last_payroll', (select max(r.period) from erp.payroll_runs r where r.company_id = p_company and r.status = 'posted' and r.kind = 'monthly'));
end $$;

-- ---------------------------------------------------------------------
-- 7) Caso Hotel Cardón Azul: el departamento de pisos pasa a personas
-- ---------------------------------------------------------------------
-- Todo ficticio. Dos camareras indefinidas y una bolsa de seis fijas discontinuas. La nómina de Habitaciones no cambia: era un asiento
-- resumen y sigue sumando lo mismo; lo que ahora sale con nombre se resta de él.
create or replace function erp.hotel_payroll_state(p_company uuid)
returns text language sql stable security definer set search_path = erp, public as $$
  select case when c.case_key is distinct from 'cardon_azul' or exists (select 1 from erp.case_loads l where l.company_id = c.id and l.next_month <= l.last_month) then null
              when exists (select 1 from erp.employees x where x.company_id = c.id and x.code = 'PIS-01') then
                case when exists (select 1 from erp.payroll_runs r where r.company_id = c.id and r.kind = 'monthly' and r.period = date '2026-12-31') then 'done'
                     when exists (select 1 from erp.fiscal_years f where f.company_id = c.id and f.year = 2026 and f.status = 'closed') then 'closed' else 'running' end
              when exists (select 1 from erp.fiscal_years f where f.company_id = c.id and f.year = 2026 and f.status = 'closed') then 'closed'
              when exists (select 1 from erp.employees x where x.company_id = c.id) or exists (select 1 from erp.labor_agreements a where a.company_id = c.id) then 'staff'
              else 'pending' end
  from erp.companies c where c.id = p_company and erp.can_read(c.id);
$$;

-- El convenio, las ocho personas, sus llamamientos y la plantilla de noviembre (interna)
create or replace function erp.hotel_payroll_people(e uuid)
returns void language plpgsql set search_path = erp, public set jit = off as $$
declare v_id uuid; r record; y int; v_period uuid;
begin
  insert into erp.labor_agreements (company_id, year, name, seniority_amount, seniority_years, extra_payments, extra_prorated, extra_with_seniority, overtime_price, table_kind, valid_from, valid_to, weekly_hours)
  values (e, 2026, 'Convenio de hostelería (importes ficticios)', 0, 3, 2, true, true, 13.21, 'lab', date '2026-01-01', date '2026-12-31', 40) returning id into v_id;
  insert into erp.agreement_groups (agreement_id, company_id, code, name, name_en, ss_group, base_salary, sort, area, level) values
    (v_id, e, 'PISOS', 'Camarera de pisos', 'Housekeeper', 9, 1450, 10, 'Pisos y limpieza', 'Nivel de laboratorio');
  insert into erp.in_kind_settings (company_id) values (e) on conflict (company_id) do nothing;
  insert into erp.employees (company_id, code, name, contract_type, hire_date, seniority_date, monthly_salary, extra_payments, extra_prorated, at_ep_pct, agreement_group, irpf_auto)
  select e, x.code, x.name || ' (ficticia)', x.kind, x.since, x.since, 1450, 2, true, 1.50, 'PISOS', true from (values
    ('PIS-01', 'Carmen Dorta', 'indefinite', date '2019-03-01'), ('PIS-02', 'Dolores Afonso', 'indefinite', date '2020-06-01'),
    ('PIS-03', 'Nayra Bencomo', 'fixed_discontinuous', date '2022-11-01'), ('PIS-04', 'Yaiza Marrero', 'fixed_discontinuous', date '2022-11-07'),
    ('PIS-05', 'Candelaria Ruano', 'fixed_discontinuous', date '2022-11-14'), ('PIS-06', 'Idaira Fumero', 'fixed_discontinuous', date '2022-11-21'),
    ('PIS-07', 'Gara Trujillo', 'fixed_discontinuous', date '2022-12-01'), ('PIS-08', 'Acerina Melián', 'fixed_discontinuous', date '2022-12-05')) x(code, name, kind, since);
  -- las temporadas anteriores, de noviembre a abril: se llamó a las seis
  for y in 2022..2025 loop
    insert into erp.activity_periods (company_id, employee_id, notice_date, start_date, end_date, status)
    select e, p.id, make_date(y, 10, 15), greatest(make_date(y, 11, 1), p.hire_date), make_date(y, 12, 31), 'ended' from erp.employees p where p.company_id = e and p.contract_type = 'fixed_discontinuous';
    if y < 2025 then
      insert into erp.activity_periods (company_id, employee_id, notice_date, start_date, end_date, status)
      select e, p.id, make_date(y, 12, 15), make_date(y + 1, 1, 1), make_date(y + 1, 4, 30), 'ended' from erp.employees p where p.company_id = e and p.contract_type = 'fixed_discontinuous';
    end if;
  end loop;
  -- 2026: a las cuatro de más antigüedad, dos veces
  perform erp.call_up(e, null, date '2026-01-01', 4, date '2026-04-30', date '2025-12-15', 'PISOS');
  for r in select x.employee_id from erp.activity_periods x where x.company_id = e and x.start_date = date '2026-01-01' loop perform erp.end_activity(r.employee_id, date '2026-04-30'); end loop;
  perform erp.call_up(e, null, date '2026-11-01', 4, date '2026-12-31', date '2026-10-15', 'PISOS');
  -- la plantilla de pisos para la ficha de capacidad: 160 horas al mes cada una
  insert into erp.workforce_people (company_id, employee_id, post, hours_day, hour_wage, start_date, month_hours) select e, p.id, 'Pisos', 8, 10.57, date '2026-11-01', 160 from erp.employees p where p.company_id = e;
  insert into erp.capacity_settings (company_id, ss_pct) values (e, 32) on conflict (company_id) do nothing;
  if not exists (select 1 from erp.operation_forecasts o where o.company_id = e and o.month = date '2026-11-01') then
    perform erp.save_operation_forecast(jsonb_build_object('company_id', e, 'cut', '2026-10-15', 'month', '2026-11-01'));
  end if;
end $$;

-- Añade el paso por tandas de meses: la web lo repite hasta el final
create or replace function erp.hotel_payroll_case(p_company uuid, p_months int default 3)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_state text; m int; v_to date; r record; s record; b record; v_n int := 0;
begin
  if p_company is null or not erp.is_admin(p_company) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform pg_advisory_xact_lock(hashtext('case_load/' || p_company));
  v_state := erp.hotel_payroll_state(p_company);
  if v_state is null then raise exception 'This step is only for the hotel case, once it is fully loaded'; end if;
  if v_state = 'done' then raise exception 'The housekeeping payroll is already in this company'; end if;
  if v_state = 'closed' then raise exception 'The year 2026 is already closed in this company: the housekeeping payroll cannot be added'; end if;
  if v_state = 'staff' then raise exception 'This company already has its own workers or agreement: the case payroll is not mixed with them'; end if;
  if v_state = 'pending' then perform erp.hotel_payroll_people(p_company); end if;
  for m in 1..12 loop
    v_to := (make_date(2026, m, 1) + interval '1 month')::date - 1;
    continue when exists (select 1 from erp.payroll_runs x where x.company_id = p_company and x.kind = 'monthly' and x.period = v_to);
    exit when v_n >= greatest(coalesce(p_months, 3), 1);
    v_n := v_n + 1;
    select * into r from erp.run_payroll(jsonb_build_object('company_id', p_company, 'period', v_to));
    select sum(x.salary) as g, sum(x.ss_employer) as e, sum(x.ss_employee) as w, sum(x.irpf) as i, sum(x.net) as n into s from erp.payslips x where x.run_id = r.run_id;
    -- lo que ya lleva la nómina con nombres sale del asiento resumen de Habitaciones, pagado ese mismo día
    perform erp.case_entry(p_company, v_to, 'Pisos: sale del asiento resumen de ' || to_char(v_to, 'MM/YYYY') || ' (ahora, nómina por personas)',
      (select jsonb_agg(l) from jsonb_array_elements(jsonb_build_array(jsonb_build_array('47600001', s.e + s.w, 0), jsonb_build_array('4751', s.i, 0), jsonb_build_array('57200001', s.n, 0),
                                                                       jsonb_build_array('64000001', 0, s.g), jsonb_build_array('64200001', 0, s.e))) l where (l->>1)::numeric + (l->>2)::numeric <> 0));
    perform erp.pay_payroll(jsonb_build_object('run_id', r.run_id, 'what', 'net', 'payment_date', v_to, 'cash_account_no', '57200001'));
    -- la Seguridad Social del mes anterior se paga hoy: también sale del pago resumen
    select x.id, sum(q.ss_employee + q.ss_employer) as ss into b from erp.payroll_runs x join erp.payslips q on q.run_id = x.id
    where x.company_id = p_company and x.kind = 'monthly' and x.status = 'posted' and x.period = make_date(2026, m, 1) - 1 and x.ss_payment_entry_id is null group by x.id;
    if b.id is not null then
      perform erp.case_entry(p_company, v_to, 'Pisos: sale del pago resumen de la Seguridad Social de ' || to_char(make_date(2026, m, 1) - 1, 'MM/YYYY'), jsonb_build_array(jsonb_build_array('57200001', b.ss, 0), jsonb_build_array('47600001', 0, b.ss)));
      perform erp.pay_payroll(jsonb_build_object('run_id', b.id, 'what', 'social_security', 'payment_date', v_to, 'cash_account_no', '57200001'));
    end if;
  end loop;
  return jsonb_build_object('state', erp.hotel_payroll_state(p_company), 'left', 12 - (select count(*) from erp.payroll_runs x where x.company_id = p_company and x.kind = 'monthly' and x.period between date '2026-01-31' and date '2026-12-31'));
end $$;

-- ---------------------------------------------------------------------
-- 8) Permisos
-- ---------------------------------------------------------------------
revoke all on function erp.capacity_people(uuid, date, date, date), erp.agreement_month_pay(erp.employees, date), erp.hotel_payroll_people(uuid) from public, anon, authenticated;
revoke all on function erp.activity_days(uuid, date, date), erp.irpf_months(erp.employees, int, int, int), erp.month_share(numeric, int, int), erp.call_up_queue(uuid, date, date, text), erp.call_up(uuid, uuid, date, int, date, date, text),
  erp.end_activity(uuid, date), erp.cancel_call_up(uuid), erp.seniority(uuid, date), erp.save_in_kind_meals(jsonb), erp.seasonal_screen(uuid, date), erp.hotel_payroll_state(uuid), erp.hotel_payroll_case(uuid, int) from public, anon;
grant execute on function erp.activity_days(uuid, date, date), erp.irpf_months(erp.employees, int, int, int), erp.month_share(numeric, int, int), erp.call_up_queue(uuid, date, date, text), erp.call_up(uuid, uuid, date, int, date, date, text),
  erp.end_activity(uuid, date), erp.cancel_call_up(uuid), erp.seniority(uuid, date), erp.save_in_kind_meals(jsonb), erp.seasonal_screen(uuid, date), erp.hotel_payroll_state(uuid), erp.hotel_payroll_case(uuid, int) to authenticated;
