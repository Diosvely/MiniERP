-- =====================================================================
-- 0116 · v0.77.0 · NÓMINA I: convenio, cotización completa, horas por centro y zoom en gastos de personal (ADR 0088)
-- ---------------------------------------------------------------------
-- Diseño v0.77.0 (13-12-2026), primera versión de la serie de nómina a fondo (0.78: IRPF; 0.79: finiquito).
-- AMPLÍA lo de la 0049 (ADR 0036: ss_rates, ss_limits, employees, payroll_runs, payslips); no lo duplica:
--   · CONVENIO DE PRÁCTICA (ficticio) por empresa y AÑO (erp.labor_agreements): grupos profesionales con su grupo de
--     cotización y su salario base (erp.agreement_groups), antigüedad por trienios, pluses que cotizan o no
--     (erp.agreement_bonuses), pagas extra (cuántas, si se prorratean) y precio de la hora extra. Guardado por año para
--     poder calcular la nómina de un mes antes de que llegue (pronóstico).
--   · FICHA DEL EMPLEADO: grupo del convenio y fecha de antigüedad (el contrato y el % de AT/EP ya estaban).
--   · BASES (art. 147 LGSS):
--       contingencias comunes (CC) = salario base + antigüedad + pluses que cotizan + prorrata de las pagas extra,
--         con la base mínima del grupo (si queda por debajo, sube a la mínima y se avisa) y el tope máximo;
--       contingencias profesionales (CP), que es también la de desempleo, FOGASA y formación profesional = CC + horas extra.
--   · CUOTAS, cada una redondeada por separado: CC y MEI sobre la base de CC; desempleo, FOGASA, formación y AT/EP sobre
--     la de CP; las horas extra cotizan además aparte (no estructurales 23,60 % + 4,70 %; fuerza mayor 12 % + 2 %);
--     la solidaridad (ya existía) sobre lo que pasa del tope.
--   · HORAS por empleado, mes y centro de coste (erp.payroll_hours): las horas extra de la nómina salen de aquí, y el
--     coste del trabajador (bruto + Seguridad Social de la empresa) se reparte entre centros en proporción a sus horas.
--   · CONCEPTOS de cada nómina, uno por línea (erp.payslip_lines): lo que permite el zoom.
--   · ZOOM (erp.personnel_drilldown): partida 6 de la PyG → cuentas 640 / 642 → asiento → nóminas → conceptos → horas
--     por centro, con el cuadre de cada nivel frente al de arriba.
--   · Los empleados sin grupo del convenio siguen como en la 0049 (salario mensual a mano), con las mismas cifras.
--   · Caso «Salsas Laurisilva»: convenio 2026, plantilla de seis, horas y nómina de ABRIL contabilizada. Marzo no se toca.
-- Pendiente de validar por Diosvely: el 3,00 % de AT/EP de fábrica y las bases mínimas por grupo de 2026.
-- Pruebas: fase 100 (nueva); las fases 44, 45 y 95 a 99 siguen con las mismas cifras. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tipos de las horas extra (Orden PJC/297/2026, art. de cotización adicional por horas extraordinarias)
--    y bases mínimas por grupo de cotización (pendientes de validar por Diosvely)
-- ---------------------------------------------------------------------
insert into erp.ss_rates (year, concept, sort, name, name_en, employer_pct, employee_pct) values
(2026, 'overtime',               70, 'Horas extra (no estructurales)', 'Overtime (non-structural)', 23.60, 4.70),
(2026, 'overtime_force_majeure', 71, 'Horas extra (fuerza mayor)', 'Overtime (force majeure)', 12.00, 2.00)
on conflict (year, concept) do update set sort = excluded.sort, name = excluded.name, name_en = excluded.name_en,
  employer_pct = excluded.employer_pct, employee_pct = excluded.employee_pct;

create table if not exists erp.ss_group_bases (
  year      int not null,
  ss_group  int not null check (ss_group between 1 and 11),
  name      text not null,
  name_en   text not null,
  min_base  numeric(15,2) not null check (min_base > 0),   -- base mínima mensual (8 a 11: la diaria × 30)
  primary key (year, ss_group)
);
comment on table erp.ss_group_bases is 'Minimum contribution base per contribution group and year (pending validation by Diosvely)';
insert into erp.ss_group_bases (year, ss_group, name, name_en, min_base) values
(2026, 1,  'Ingenieros y licenciados; alta dirección', 'Graduates and engineers; senior management', 1989.30),
(2026, 2,  'Ingenieros técnicos, peritos y ayudantes titulados', 'Technical engineers and qualified assistants', 1649.70),
(2026, 3,  'Jefes administrativos y de taller', 'Administrative and workshop heads', 1435.20),
(2026, 4,  'Ayudantes no titulados', 'Non-qualified assistants', 1424.40),
(2026, 5,  'Oficiales administrativos', 'Administrative officers', 1424.40),
(2026, 6,  'Subalternos', 'Junior staff', 1424.40),
(2026, 7,  'Auxiliares administrativos', 'Administrative assistants', 1424.40),
(2026, 8,  'Oficiales de primera y segunda', 'First and second class tradespeople', 1424.40),
(2026, 9,  'Oficiales de tercera y especialistas', 'Third class tradespeople and specialists', 1424.40),
(2026, 10, 'Peones', 'Labourers', 1424.40),
(2026, 11, 'Menores de 18 años', 'Under-18 workers', 1424.40)
on conflict (year, ss_group) do update set name = excluded.name, name_en = excluded.name_en, min_base = excluded.min_base;
alter table erp.ss_group_bases enable row level security;
drop policy if exists read on erp.ss_group_bases;
create policy read on erp.ss_group_bases for select to authenticated using (true);
revoke all on erp.ss_group_bases from anon, public;
grant select on erp.ss_group_bases to authenticated;

-- ---------------------------------------------------------------------
-- 2) El convenio de práctica, por empresa y año
-- ---------------------------------------------------------------------
create table if not exists erp.labor_agreements (
  id                   uuid primary key default gen_random_uuid(),
  company_id           uuid not null references erp.companies(id) on delete cascade,
  year                 int not null check (year between 2000 and 2100),
  name                 text not null check (length(btrim(name)) between 1 and 120),
  seniority_amount     numeric(15,2) not null default 0 check (seniority_amount >= 0),   -- € al mes por trienio
  seniority_years      int not null default 3 check (seniority_years between 1 and 10),  -- 3 = trienios
  extra_payments       int not null default 2 check (extra_payments between 0 and 4),
  extra_prorated       boolean not null default true,
  extra_with_seniority boolean not null default true,     -- la paga extra es salario base + antigüedad
  overtime_price       numeric(15,2) not null default 0 check (overtime_price >= 0),
  created_at           timestamptz not null default now(),
  unique (company_id, year)
);
comment on table erp.labor_agreements is 'Practice collective agreement (fictitious) per company and year: seniority, extra payments and overtime price';
create table if not exists erp.agreement_groups (
  agreement_id  uuid not null references erp.labor_agreements(id) on delete cascade,
  company_id    uuid not null references erp.companies(id) on delete cascade,
  code          text not null check (code ~ '^[A-Z0-9_]{1,12}$'),
  name          text not null check (length(btrim(name)) between 1 and 80),
  name_en       text check (length(name_en) <= 80),
  ss_group      int not null check (ss_group between 1 and 11),
  base_salary   numeric(15,2) not null check (base_salary > 0),
  sort          int not null default 0,
  primary key (agreement_id, code)
);
create table if not exists erp.agreement_bonuses (
  agreement_id  uuid not null references erp.labor_agreements(id) on delete cascade,
  company_id    uuid not null references erp.companies(id) on delete cascade,
  code          text not null check (code ~ '^[A-Z0-9_]{1,12}$'),
  name          text not null check (length(btrim(name)) between 1 and 80),
  name_en       text check (length(name_en) <= 80),
  amount        numeric(15,2) not null check (amount >= 0),     -- € al mes, para toda la plantilla
  contributes   boolean not null default true,                  -- ¿entra en la base de cotización?
  sort          int not null default 0,
  primary key (agreement_id, code)
);
create index if not exists labor_agreements_company on erp.labor_agreements (company_id);
create index if not exists agreement_groups_company on erp.agreement_groups (company_id);
create index if not exists agreement_bonuses_company on erp.agreement_bonuses (company_id);

-- Ficha del empleado: grupo del convenio (por código: vale para todos los años) y fecha de antigüedad
alter table erp.employees add column if not exists agreement_group text;
alter table erp.employees add column if not exists seniority_date date;

-- ---------------------------------------------------------------------
-- 3) Horas por empleado, mes y centro de coste
-- ---------------------------------------------------------------------
create table if not exists erp.payroll_hours (
  id             uuid primary key default gen_random_uuid(),
  company_id     uuid not null references erp.companies(id) on delete cascade,
  employee_id    uuid not null references erp.employees(id) on delete cascade,
  period         date not null,                                  -- último día del mes
  center_id      uuid not null references erp.cost_centers(id) on delete cascade,
  normal_hours   numeric(7,2) not null default 0 check (normal_hours >= 0),
  extra_hours    numeric(7,2) not null default 0 check (extra_hours >= 0),
  overtime_kind  text not null default 'ordinary' check (overtime_kind in ('ordinary', 'force_majeure')),
  unique (employee_id, period, center_id)
);
comment on table erp.payroll_hours is 'Hours per employee, month and cost centre: overtime for the payslip and the basis to allocate the employee cost';
create index if not exists payroll_hours_company on erp.payroll_hours (company_id, period);
create index if not exists payroll_hours_center on erp.payroll_hours (center_id);

-- ---------------------------------------------------------------------
-- 4) La nómina ampliada: bases, coste y un concepto por línea
-- ---------------------------------------------------------------------
alter table erp.payslips add column if not exists cc_base numeric(15,2);
alter table erp.payslips add column if not exists cp_base numeric(15,2);
alter table erp.payslips add column if not exists overtime numeric(15,2) not null default 0;
alter table erp.payslips add column if not exists employer_cost numeric(15,2);
update erp.payslips set cc_base = ss_base where cc_base is null;
update erp.payslips set cp_base = ss_base where cp_base is null;
update erp.payslips set employer_cost = salary + extra_accrual + ss_employer where employer_cost is null;

create table if not exists erp.payslip_lines (
  run_id       uuid not null,
  employee_id  uuid not null,
  company_id   uuid not null references erp.companies(id) on delete cascade,
  line_no      int not null,
  section      text not null check (section in ('earning', 'accrual', 'extra_paid', 'base', 'employee', 'irpf', 'employer')),
  concept      text not null,
  name         text,
  name_en      text,
  qty          numeric(15,4),
  price        numeric(15,4),
  base         numeric(15,2),
  pct          numeric(6,3),
  amount       numeric(15,2) not null,
  primary key (run_id, employee_id, line_no),
  foreign key (run_id, employee_id) references erp.payslips (run_id, employee_id) on delete cascade
);
comment on table erp.payslip_lines is 'One concept per payslip line (earnings, bases, deductions and employer contributions): the zoom of the personnel expenses';
create index if not exists payslip_lines_company on erp.payslip_lines (company_id);

alter table erp.labor_agreements enable row level security;
alter table erp.agreement_groups enable row level security;
alter table erp.agreement_bonuses enable row level security;
alter table erp.payroll_hours enable row level security;
alter table erp.payslip_lines enable row level security;
drop policy if exists read on erp.labor_agreements;
drop policy if exists read on erp.agreement_groups;
drop policy if exists read on erp.agreement_bonuses;
drop policy if exists read on erp.payroll_hours;
drop policy if exists read on erp.payslip_lines;
create policy read on erp.labor_agreements for select to authenticated using (erp.can_read(company_id));
create policy read on erp.agreement_groups for select to authenticated using (erp.can_read(company_id));
create policy read on erp.agreement_bonuses for select to authenticated using (erp.can_read(company_id));
create policy read on erp.payroll_hours for select to authenticated using (erp.can_read(company_id));
create policy read on erp.payslip_lines for select to authenticated using (erp.can_read(company_id));
revoke all on erp.labor_agreements, erp.agreement_groups, erp.agreement_bonuses, erp.payroll_hours, erp.payslip_lines from anon, public;
grant select on erp.labor_agreements, erp.agreement_groups, erp.agreement_bonuses, erp.payroll_hours, erp.payslip_lines to authenticated;

-- ---------------------------------------------------------------------
-- 5) Guardar el convenio de un año (sustituye sus grupos y pluses) y copiarlo a otro año
--   p: { company_id, year, name, seniority_amount, seniority_years, extra_payments, extra_prorated, extra_with_seniority,
--        overtime_price, groups: [{ code, name, name_en, ss_group, base_salary }], bonuses: [{ code, name, name_en, amount, contributes }] }
-- ---------------------------------------------------------------------
create or replace function erp.save_agreement(p jsonb)
returns uuid language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_year int := (p->>'year')::int; v_id uuid; x jsonb; i int := 0;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payroll in this company'; end if;
  if v_year is null then raise exception 'The year is required'; end if;
  if jsonb_array_length(coalesce(p->'groups', '[]')) = 0 then raise exception 'The agreement needs at least one professional group'; end if;
  if exists (select 1 from erp.payroll_runs r where r.company_id = v_company and r.status = 'posted' and extract(year from r.period) = v_year) then
    raise exception 'There are payrolls posted in %: undo them to change the agreement', v_year;
  end if;
  insert into erp.labor_agreements (company_id, year, name, seniority_amount, seniority_years, extra_payments, extra_prorated,
                                    extra_with_seniority, overtime_price)
  values (v_company, v_year, coalesce(nullif(btrim(p->>'name'), ''), 'Convenio de práctica ' || v_year),
          coalesce((p->>'seniority_amount')::numeric, 0), coalesce((p->>'seniority_years')::int, 3),
          coalesce((p->>'extra_payments')::int, 2), coalesce((p->>'extra_prorated')::boolean, true),
          coalesce((p->>'extra_with_seniority')::boolean, true), coalesce((p->>'overtime_price')::numeric, 0))
  on conflict (company_id, year) do update set name = excluded.name, seniority_amount = excluded.seniority_amount,
    seniority_years = excluded.seniority_years, extra_payments = excluded.extra_payments, extra_prorated = excluded.extra_prorated,
    extra_with_seniority = excluded.extra_with_seniority, overtime_price = excluded.overtime_price
  returning id into v_id;
  delete from erp.agreement_groups where agreement_id = v_id;
  delete from erp.agreement_bonuses where agreement_id = v_id;
  for x in select * from jsonb_array_elements(p->'groups') loop
    i := i + 1;
    if coalesce((x->>'base_salary')::numeric, 0) <= 0 then raise exception 'The base salary must be greater than zero'; end if;
    insert into erp.agreement_groups (agreement_id, company_id, code, name, name_en, ss_group, base_salary, sort)
    values (v_id, v_company, upper(btrim(x->>'code')), btrim(x->>'name'), nullif(btrim(x->>'name_en'), ''), (x->>'ss_group')::int,
            round((x->>'base_salary')::numeric, 2), i);
  end loop;
  i := 0;
  for x in select * from jsonb_array_elements(coalesce(p->'bonuses', '[]')) loop
    i := i + 1;
    insert into erp.agreement_bonuses (agreement_id, company_id, code, name, name_en, amount, contributes, sort)
    values (v_id, v_company, upper(btrim(x->>'code')), btrim(x->>'name'), nullif(btrim(x->>'name_en'), ''),
            round(coalesce((x->>'amount')::numeric, 0), 2), coalesce((x->>'contributes')::boolean, true), i);
  end loop;
  return v_id;
end $$;

-- Copiar el convenio de un año a otro (para preparar el año siguiente antes de que llegue)
create or replace function erp.copy_agreement(p_company uuid, p_from int, p_to int)
returns uuid language plpgsql security definer set search_path = erp, public as $$
declare a erp.labor_agreements; v_id uuid;
begin
  if not erp.can_write(p_company) then raise exception 'No permission to register payroll in this company'; end if;
  select * into a from erp.labor_agreements where company_id = p_company and year = p_from;
  if not found then raise exception 'There is no agreement for %', p_from; end if;
  if exists (select 1 from erp.labor_agreements where company_id = p_company and year = p_to) then
    raise exception 'The agreement for % already exists', p_to;
  end if;
  insert into erp.labor_agreements (company_id, year, name, seniority_amount, seniority_years, extra_payments, extra_prorated,
                                    extra_with_seniority, overtime_price)
  values (p_company, p_to, replace(a.name, p_from::text, p_to::text), a.seniority_amount, a.seniority_years, a.extra_payments,
          a.extra_prorated, a.extra_with_seniority, a.overtime_price)
  returning id into v_id;
  insert into erp.agreement_groups (agreement_id, company_id, code, name, name_en, ss_group, base_salary, sort)
  select v_id, p_company, code, name, name_en, ss_group, base_salary, sort from erp.agreement_groups where agreement_id = a.id;
  insert into erp.agreement_bonuses (agreement_id, company_id, code, name, name_en, amount, contributes, sort)
  select v_id, p_company, code, name, name_en, amount, contributes, sort from erp.agreement_bonuses where agreement_id = a.id;
  return v_id;
end $$;

-- ---------------------------------------------------------------------
-- 6) Alta y cambios del empleado (la de la 0049 + grupo del convenio y fecha de antigüedad · v0.77.0)
--   p: { …los de la 0049…, agreement_group, seniority_date }. Con grupo, el salario mensual de la ficha es el del
--   convenio (solo informativo: la nómina lo toma del convenio del año).
-- ---------------------------------------------------------------------
create or replace function erp.save_employee(p jsonb)
returns uuid language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_id uuid := (p->>'id')::uuid; v_code text;
        v_group text := nullif(upper(btrim(p->>'agreement_group')), ''); v_salary numeric := (p->>'monthly_salary')::numeric;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payroll in this company'; end if;
  if coalesce(btrim(p->>'name'), '') = '' then raise exception 'The employee needs a name'; end if;
  if (p->>'hire_date') is null and v_id is null then raise exception 'The hire date is required'; end if;
  if v_group is not null then
    select g.base_salary into v_salary from erp.agreement_groups g join erp.labor_agreements a on a.id = g.agreement_id
    where g.company_id = v_company and g.code = v_group order by a.year desc limit 1;
    if v_salary is null then raise exception 'The group % is not in the agreement', v_group; end if;
  end if;
  if coalesce(v_salary, 0) <= 0 then raise exception 'The monthly salary must be greater than zero'; end if;
  if v_id is null then
    select 'EMP-' || lpad((count(*) + 1)::text, 4, '0') into v_code from erp.employees where company_id = v_company;
    insert into erp.employees (company_id, code, name, contract_type, hire_date, end_date, monthly_salary, extra_payments, extra_prorated,
                               irpf_pct, at_ep_pct, agreement_group, seniority_date)
    values (v_company, v_code, btrim(p->>'name'), coalesce(p->>'contract_type', 'indefinite'), (p->>'hire_date')::date, (p->>'end_date')::date,
            round(v_salary, 2), coalesce((p->>'extra_payments')::int, 2), coalesce((p->>'extra_prorated')::boolean, false),
            coalesce((p->>'irpf_pct')::numeric, 0), coalesce((p->>'at_ep_pct')::numeric, 1.00), v_group,
            coalesce((p->>'seniority_date')::date, (p->>'hire_date')::date))
    returning id into v_id;
  else
    update erp.employees set name = btrim(p->>'name'), contract_type = coalesce(p->>'contract_type', contract_type),
      end_date = (p->>'end_date')::date, monthly_salary = round(v_salary, 2),
      extra_payments = coalesce((p->>'extra_payments')::int, extra_payments), extra_prorated = coalesce((p->>'extra_prorated')::boolean, extra_prorated),
      irpf_pct = coalesce((p->>'irpf_pct')::numeric, irpf_pct), at_ep_pct = coalesce((p->>'at_ep_pct')::numeric, at_ep_pct),
      agreement_group = v_group, seniority_date = coalesce((p->>'seniority_date')::date, seniority_date)
    where id = v_id and company_id = v_company;
    if not found then raise exception 'Employee not found'; end if;
  end if;
  return v_id;
end $$;

-- ---------------------------------------------------------------------
-- 7) Las horas de un mes (sustituye las del mes; no si la nómina del mes ya está contabilizada)
--   p: { company_id, period, rows: [{ employee_id, center_code, normal_hours, extra_hours, overtime_kind }] }
-- ---------------------------------------------------------------------
create or replace function erp.save_payroll_hours(p jsonb)
returns int language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_period date; x jsonb; v_center uuid; n int := 0;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payroll in this company'; end if;
  if (p->>'period') is null then raise exception 'The month is required'; end if;
  v_period := (date_trunc('month', (p->>'period')::date) + interval '1 month - 1 day')::date;
  if exists (select 1 from erp.payroll_runs r where r.company_id = v_company and r.period = v_period and r.status = 'posted') then
    raise exception 'The payroll of % is already posted: undo it to change the hours', to_char(v_period, 'MM/YYYY');
  end if;
  delete from erp.payroll_hours where company_id = v_company and period = v_period;
  for x in select * from jsonb_array_elements(coalesce(p->'rows', '[]')) loop
    if coalesce((x->>'normal_hours')::numeric, 0) = 0 and coalesce((x->>'extra_hours')::numeric, 0) = 0 then continue; end if;
    if coalesce((x->>'normal_hours')::numeric, 0) < 0 or coalesce((x->>'extra_hours')::numeric, 0) < 0 then
      raise exception 'The hours cannot be negative';
    end if;
    if not exists (select 1 from erp.employees where id = (x->>'employee_id')::uuid and company_id = v_company) then
      raise exception 'Employee not found';
    end if;
    select id into v_center from erp.cost_centers where company_id = v_company and code = x->>'center_code';
    if v_center is null then raise exception 'Cost centre % not found', x->>'center_code'; end if;
    insert into erp.payroll_hours (company_id, employee_id, period, center_id, normal_hours, extra_hours, overtime_kind)
    values (v_company, (x->>'employee_id')::uuid, v_period, v_center, coalesce((x->>'normal_hours')::numeric, 0),
            coalesce((x->>'extra_hours')::numeric, 0), coalesce(x->>'overtime_kind', 'ordinary'));
    n := n + 1;
  end loop;
  return n;
end $$;

-- ---------------------------------------------------------------------
-- 8) Cálculo de la nómina de un empleado en un mes (no contabiliza): erp.payslip_calc(empleado, último día del mes)
--    v0.77.0: con grupo del convenio, el cálculo completo del §2; sin él, el de la 0049 con las mismas cifras.
--    Devuelve también las líneas (un concepto por línea) y las bases de CC y CP.
-- ---------------------------------------------------------------------
create or replace function erp.payslip_calc(p_employee uuid, p_period date)
returns jsonb language plpgsql stable as $$
declare
  e        erp.employees;
  lim      erp.ss_limits;
  ag       erp.labor_agreements;
  gr       erp.agreement_groups;
  r        record;
  v_year   int := extract(year from p_period)::int;
  v_month  int := extract(month from p_period)::int;
  v_extras int;         -- número de pagas extra
  v_prorated boolean;   -- ¿se prorratean?
  v_extra_base numeric; -- lo que vale cada paga extra
  v_prorr  numeric;     -- prorrata mensual de las pagas extra
  v_fixed  numeric;     -- devengos fijos del mes (sin prorrata ni horas extra)
  v_contrib numeric;    -- lo que cotiza de los devengos fijos
  v_salary numeric;     -- lo que se paga este mes (devengos), sin la paga extra que se paga
  v_rem    numeric;     -- remuneración del mes que cotiza (para el tope y la solidaridad)
  v_cc     numeric;     -- base de contingencias comunes
  v_cp     numeric;     -- base de contingencias profesionales (desempleo, FOGASA y formación)
  v_min    numeric;     -- base mínima (la del grupo, o la más baja del año sin grupo)
  v_ot     numeric := 0; v_ot_fm numeric := 0; v_ot_h numeric := 0; v_ot_fm_h numeric := 0;
  v_trien  int := 0; v_senior numeric := 0;
  v_acc    numeric := 0;
  v_paid   numeric := 0;
  v_prev   numeric;
  v_n      int;
  v_ee     numeric := 0; v_er numeric := 0; v_det jsonb := '[]'; v_amt_e numeric; v_amt_r numeric; v_b numeric;
  v_irpf   numeric;
  v_warn   jsonb := '[]';
  v_lines  jsonb := '[]';
  v_pay_month boolean;
  b        record;
begin
  select * into e from erp.employees where id = p_employee;
  select * into lim from erp.ss_limits where year = v_year;
  if lim.year is null then raise exception 'There are no contribution rates for %: they are published each year (Orden de cotización)', v_year; end if;

  if e.agreement_group is null then
    -- Sin convenio: como en la 0049 (salario mensual de la ficha)
    v_extras := e.extra_payments; v_prorated := e.extra_prorated; v_extra_base := e.monthly_salary;
    v_fixed := e.monthly_salary; v_contrib := e.monthly_salary; v_min := lim.min_base;
    v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'salary', 'amount', e.monthly_salary);
  else
    select * into ag from erp.labor_agreements where company_id = e.company_id and year = v_year;
    if ag.id is null then raise exception 'There is no labour agreement for %: without the year''s agreement the payroll is not calculated', v_year; end if;
    select * into gr from erp.agreement_groups where agreement_id = ag.id and code = e.agreement_group;
    if gr.code is null then raise exception 'The group % is not in the % agreement', e.agreement_group, v_year; end if;
    v_extras := ag.extra_payments; v_prorated := ag.extra_prorated;
    v_trien := floor(extract(year from age(p_period, coalesce(e.seniority_date, e.hire_date))) / ag.seniority_years)::int;
    v_senior := v_trien * ag.seniority_amount;
    v_extra_base := gr.base_salary + case when ag.extra_with_seniority then v_senior else 0 end;
    v_fixed := gr.base_salary + v_senior; v_contrib := v_fixed;
    v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'base_salary', 'name', gr.name, 'name_en', gr.name_en,
                                             'amount', gr.base_salary);
    if v_senior <> 0 then
      v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'seniority', 'qty', v_trien, 'price', ag.seniority_amount, 'amount', v_senior);
    end if;
    for b in select * from erp.agreement_bonuses where agreement_id = ag.id and amount <> 0 order by sort loop
      v_fixed := v_fixed + b.amount;
      if b.contributes then v_contrib := v_contrib + b.amount; end if;
      v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'bonus', 'code', b.code, 'name', b.name, 'name_en', b.name_en,
                                               'contributes', b.contributes, 'amount', b.amount);
    end loop;
    select coalesce(min(min_base), lim.min_base) into v_min from erp.ss_group_bases where year = v_year and ss_group = gr.ss_group;
    -- Horas extra del mes (de la rejilla de horas)
    select coalesce(sum(h.extra_hours) filter (where h.overtime_kind = 'ordinary'), 0),
           coalesce(sum(h.extra_hours) filter (where h.overtime_kind = 'force_majeure'), 0)
      into v_ot_h, v_ot_fm_h
    from erp.payroll_hours h where h.employee_id = e.id and h.period = p_period;
    v_ot := round(v_ot_h * ag.overtime_price, 2); v_ot_fm := round(v_ot_fm_h * ag.overtime_price, 2);
  end if;

  v_prorr := round(v_extra_base * v_extras / 12, 2);
  v_pay_month := v_extras > 0 and v_month % (12 / greatest(v_extras, 1)) = 0;
  if v_prorated then
    v_salary := v_fixed + v_prorr;
    if v_prorr <> 0 then
      v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'extra_prorata', 'qty', v_extras, 'base', v_extra_base, 'amount', v_prorr);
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
      v_lines := v_lines || jsonb_build_object('section', 'accrual', 'concept', 'extra_accrual', 'qty', v_extras, 'base', v_extra_base, 'amount', v_acc);
      if v_paid <> 0 then v_lines := v_lines || jsonb_build_object('section', 'extra_paid', 'concept', 'extra_paid', 'amount', v_paid); end if;
    end if;
  end if;
  if v_ot <> 0 then
    v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'overtime', 'qty', v_ot_h, 'price', ag.overtime_price, 'amount', v_ot);
  end if;
  if v_ot_fm <> 0 then
    v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'overtime_force_majeure', 'qty', v_ot_fm_h, 'price', ag.overtime_price, 'amount', v_ot_fm);
  end if;
  v_salary := v_salary + v_ot + v_ot_fm;

  -- Bases: CC = lo que cotiza + prorrata, con la mínima del grupo y el tope; CP = CC + horas extra, con el tope
  v_rem := v_contrib + v_prorr;
  v_cc := least(v_rem, lim.max_base);
  if e.hire_date > date_trunc('month', p_period)::date or (e.end_date is not null and e.end_date < p_period) then
    v_warn := v_warn || jsonb_build_object('code', 'partial_month');
  end if;
  if v_cc < v_min then
    if e.agreement_group is null then
      v_warn := v_warn || jsonb_build_object('code', 'below_min_base', 'min_base', v_min);
    else
      v_warn := v_warn || jsonb_build_object('code', 'raised_to_min_base', 'min_base', v_min, 'base', v_cc);
      v_cc := v_min;
    end if;
  end if;
  if v_rem > lim.max_base and e.agreement_group is not null then v_warn := v_warn || jsonb_build_object('code', 'capped', 'max_base', lim.max_base); end if;
  v_cp := least(v_cc + v_ot + v_ot_fm, lim.max_base);
  v_lines := v_lines || jsonb_build_object('section', 'base', 'concept', 'cc_base', 'amount', v_cc)
                     || jsonb_build_object('section', 'base', 'concept', 'cp_base', 'amount', v_cp);
  if v_ot + v_ot_fm <> 0 then
    v_lines := v_lines || jsonb_build_object('section', 'base', 'concept', 'overtime_base', 'amount', v_ot + v_ot_fm);
  end if;

  for r in select * from erp.ss_rates s where s.year = v_year and s.concept not like 'overtime%'
           and s.concept <> case e.contract_type when 'indefinite' then 'unemployment_temporary' else 'unemployment_indefinite' end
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
  -- AT / EP: solo la empresa (tarifa de primas), sobre la base de contingencias profesionales
  v_amt_r := round(v_cp * e.at_ep_pct / 100, 2); v_er := v_er + v_amt_r;
  v_det := v_det || jsonb_build_object('concept', 'at_ep', 'name', 'Accidentes de trabajo y enfermedades profesionales', 'name_en', 'Work accidents and occupational diseases',
                                       'base', v_cp, 'employer_pct', e.at_ep_pct, 'employee_pct', 0, 'employer', v_amt_r, 'employee', 0);
  -- Horas extra: cotización adicional aparte
  for r in select * from erp.ss_rates s where s.year = v_year and s.concept like 'overtime%' order by s.sort loop
    v_b := case r.concept when 'overtime' then v_ot else v_ot_fm end;
    if v_b = 0 then continue; end if;
    v_amt_r := round(v_b * r.employer_pct / 100, 2); v_amt_e := round(v_b * r.employee_pct / 100, 2);
    v_er := v_er + v_amt_r; v_ee := v_ee + v_amt_e;
    v_det := v_det || jsonb_build_object('concept', r.concept, 'name', r.name, 'name_en', r.name_en, 'base', v_b,
                                         'employer_pct', r.employer_pct, 'employee_pct', r.employee_pct, 'employer', v_amt_r, 'employee', v_amt_e);
  end loop;
  -- Las cuotas, una por línea (las del trabajador restan; las de la empresa son su aportación)
  select v_lines || coalesce(jsonb_agg(jsonb_build_object('section', 'employee', 'concept', d->>'concept', 'name', d->>'name', 'name_en', d->>'name_en',
           'base', (d->>'base')::numeric, 'pct', (d->>'employee_pct')::numeric, 'amount', (d->>'employee')::numeric) order by o), '[]')
    into v_lines
  from jsonb_array_elements(v_det) with ordinality x(d, o) where (d->>'employee')::numeric <> 0;
  v_irpf := round((v_salary + v_paid) * e.irpf_pct / 100, 2);
  v_lines := v_lines || jsonb_build_object('section', 'irpf', 'concept', 'irpf', 'base', v_salary + v_paid, 'pct', e.irpf_pct, 'amount', v_irpf);
  select v_lines || coalesce(jsonb_agg(jsonb_build_object('section', 'employer', 'concept', d->>'concept', 'name', d->>'name', 'name_en', d->>'name_en',
           'base', (d->>'base')::numeric, 'pct', (d->>'employer_pct')::numeric, 'amount', (d->>'employer')::numeric) order by o), '[]')
    into v_lines
  from jsonb_array_elements(v_det) with ordinality x(d, o) where (d->>'employer')::numeric <> 0;

  return jsonb_build_object('salary', v_salary, 'extra_accrual', v_acc, 'extra_paid', v_paid, 'ss_base', v_cc,
    'cc_base', v_cc, 'cp_base', v_cp, 'overtime', v_ot + v_ot_fm, 'gross', v_salary + v_acc, 'employer_cost', v_salary + v_acc + v_er,
    'ss_employee', v_ee, 'ss_employer', v_er, 'ss_detail', v_det, 'irpf_pct', e.irpf_pct, 'irpf', v_irpf,
    'net', v_salary + v_paid - v_irpf - v_ee, 'warnings', v_warn, 'lines', v_lines,
    'agreement_group', e.agreement_group, 'ss_group', gr.ss_group, 'trienios', v_trien, 'min_base', v_min);
end $$;

-- ---------------------------------------------------------------------
-- 9) Contabilizar la nómina del mes (la de la 0049; v0.77.0: guarda también las bases, el coste y las líneas)
-- ---------------------------------------------------------------------
create or replace function erp.run_payroll(p jsonb)
returns table (run_id uuid, entry_no int, employees int, gross numeric, net numeric)
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_period  date := (date_trunc('month', (p->>'period')::date) + interval '1 month - 1 day')::date;
  v_entry   uuid; v_run uuid; e erp.employees; c jsonb; v_n int := 0; v_line int := 0; v_gross numeric := 0; v_net numeric := 0;
  a640 uuid; a642 uuid; a476 uuid; a4751 uuid; a465 uuid; v_no int;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payroll in this company'; end if;
  if (p->>'period') is null then raise exception 'The month is required'; end if;
  if exists (select 1 from erp.payroll_runs r where r.company_id = v_company and r.period = v_period and r.status = 'posted') then
    raise exception 'The payroll of % is already posted', to_char(v_period, 'MM/YYYY');
  end if;
  if exists (select 1 from erp.payroll_runs r where r.company_id = v_company and r.period > v_period and r.status = 'posted') then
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
  insert into erp.payroll_runs (company_id, period, entry_id) values (v_company, v_period, v_entry) returning id into v_run;

  for e in select * from erp.employees x where x.company_id = v_company and x.hire_date <= v_period
           and (x.end_date is null or x.end_date >= date_trunc('month', v_period)) order by x.code loop
    c := erp.payslip_calc(e.id, v_period);
    insert into erp.payslips (run_id, employee_id, company_id, salary, extra_accrual, extra_paid, ss_base, ss_employee, ss_employer,
                              ss_detail, irpf_pct, irpf, net, warnings, cc_base, cp_base, overtime, employer_cost)
    values (v_run, e.id, v_company, (c->>'salary')::numeric, (c->>'extra_accrual')::numeric, (c->>'extra_paid')::numeric,
            (c->>'ss_base')::numeric, (c->>'ss_employee')::numeric, (c->>'ss_employer')::numeric, c->'ss_detail',
            (c->>'irpf_pct')::numeric, (c->>'irpf')::numeric, (c->>'net')::numeric, c->'warnings',
            (c->>'cc_base')::numeric, (c->>'cp_base')::numeric, (c->>'overtime')::numeric, (c->>'employer_cost')::numeric);
    -- v0.77.0 · un concepto por línea (el zoom)
    insert into erp.payslip_lines (run_id, employee_id, company_id, line_no, section, concept, name, name_en, qty, price, base, pct, amount)
    select v_run, e.id, v_company, o, l->>'section', coalesce(l->>'code', l->>'concept'), l->>'name', l->>'name_en',
           (l->>'qty')::numeric, (l->>'price')::numeric, (l->>'base')::numeric, (l->>'pct')::numeric, (l->>'amount')::numeric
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
    get diagnostics v_line = row_count;
    v_line := (select max(line_no) from erp.journal_lines where entry_id = v_entry);
    v_n := v_n + 1; v_gross := v_gross + (c->>'salary')::numeric + (c->>'extra_accrual')::numeric; v_net := v_net + (c->>'net')::numeric;
  end loop;
  if v_n = 0 then raise exception 'There are no employees in % (check the hire dates)', to_char(v_period, 'MM/YYYY'); end if;
  v_no := erp.adjust_finish(v_entry);
  run_id := v_run; entry_no := v_no; employees := v_n; gross := v_gross; net := v_net;
  return next;
end $$;

-- ---------------------------------------------------------------------
-- 10) El coste de cada empleado repartido entre centros por sus horas (el último centro absorbe el céntimo)
--     Un empleado sin horas en el mes sale con centro null («sin horas»): el total sigue cuadrando.
-- ---------------------------------------------------------------------
create or replace function erp.payroll_center_split(p_run uuid)
returns table (employee_id uuid, center_id uuid, center_code text, hours numeric, amount numeric)
language sql stable security definer set search_path = erp, public as $$
  with r as (select * from erp.payroll_runs where id = p_run and erp.can_read(company_id)),
  s as (select ps.employee_id, ps.salary + ps.extra_accrual + ps.ss_employer as cost
        from erp.payslips ps join r on r.id = ps.run_id),
  h as (select s.employee_id, s.cost, ph.center_id, cc.code, cc.sort, ph.normal_hours + ph.extra_hours as hrs,
               sum(ph.normal_hours + ph.extra_hours) over (partition by s.employee_id) as tot,
               row_number() over (partition by s.employee_id order by cc.sort, cc.code) as k,
               count(*) over (partition by s.employee_id) as n
        from s join r on true
        join erp.payroll_hours ph on ph.employee_id = s.employee_id and ph.period = r.period
        join erp.cost_centers cc on cc.id = ph.center_id
        where ph.normal_hours + ph.extra_hours > 0),
  shares as (select h.*, round(h.cost * h.hrs / h.tot, 2) as share from h)
  select x.employee_id, x.center_id, x.code, x.hrs,
         case when x.k = x.n then x.cost - coalesce(sum(x.share) over (partition by x.employee_id order by x.k rows between unbounded preceding and 1 preceding), 0)
              else x.share end
  from shares x
  union all
  select s.employee_id, null, null, 0, s.cost from s where not exists (select 1 from h where h.employee_id = s.employee_id);
$$;

-- ---------------------------------------------------------------------
-- 11) ZOOM en gastos de personal: erp.personnel_drilldown(empresa, desde, hasta)
--   Los seis niveles del §2.9 con su cuadre (diferencia con el nivel de arriba; 0 = cuadra):
--     pyg      → la partida 6 de la PyG en el periodo (la misma de erp.financial_statement, en positivo = gasto)
--     accounts → sus cuentas (640, 642…), por cuenta de tres cifras
--     entries  → los asientos del periodo que las mueven (los de nómina, con su nómina detrás)
--     runs     → las nóminas de cada asiento de nómina: bruto + Seguridad Social de la empresa de cada empleado
--     lines    → los conceptos de cada nómina (devengos = bruto; aportación de la empresa = su Seguridad Social)
--     centers  → el coste de cada empleado repartido entre centros por horas (la suma = 640 + 642 de la nómina)
--   El periodo tiene que estar dentro de un ejercicio (la PyG es del ejercicio).
-- ---------------------------------------------------------------------
create or replace function erp.personnel_drilldown(p_company uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  v_year int := extract(year from p_to)::int;
  v_pyg numeric; v_accounts jsonb; v_acc_total numeric; v_entries jsonb; v_ent_total numeric; v_runs jsonb := '[]';
  r record; v_slips jsonb; v_slip_total numeric; v_centers jsonb; v_cent_total numeric; v_run_amount numeric;
begin
  if not erp.can_read(p_company) then raise exception 'Company not found'; end if;
  if p_from is null or p_to is null or p_from > p_to then raise exception 'Choose a valid period'; end if;
  if extract(year from p_from)::int <> v_year then raise exception 'The period must be within one fiscal year'; end if;

  -- 1. La partida 6 de la PyG (acumulada hasta «hasta» menos la acumulada hasta el día antes de «desde»)
  select -(coalesce((select amount from erp.fs_amounts(p_company, v_year, 'pyg', p_to) where code = 'P6'), 0)
         - case when p_from > make_date(v_year, 1, 1)
                then coalesce((select amount from erp.fs_amounts(p_company, v_year, 'pyg', p_from - 1) where code = 'P6'), 0) else 0 end)
    into v_pyg;

  -- 2. Sus cuentas (por cuenta de tres cifras), con el mismo cálculo
  with a as (
    select left(c.account_no, 3) as acc, -sum(c.amount) as amt from erp.fs_classified_at(p_company, v_year, 'pyg', array[p_to]) c
    where c.line_code = 'P6' group by 1
    union all
    select left(c.account_no, 3), sum(c.amount) from erp.fs_classified_at(p_company, v_year, 'pyg', array[p_from - 1]) c
    where c.line_code = 'P6' and p_from > make_date(v_year, 1, 1) group by 1
  ), g as (select acc, sum(amt) as amt from a group by acc having sum(amt) <> 0)
  select coalesce(jsonb_agg(jsonb_build_object('account', g.acc, 'name', pg.name, 'name_en', pg.name_en, 'amount', g.amt) order by g.acc), '[]'),
         coalesce(sum(g.amt), 0)
    into v_accounts, v_acc_total
  from g left join erp.coa_template pg on pg.account_no = g.acc;

  -- 3. Los asientos del periodo que mueven esas cuentas
  with l as (
    select j.id, j.entry_no, j.posting_date, j.description, fy.year, left(ga.account_no, 3) as acc, sum(jl.debit - jl.credit) as amt
    from erp.journal_entries j
    join erp.fiscal_years fy on fy.id = j.fiscal_year_id and fy.year = v_year
    join erp.journal_lines jl on jl.entry_id = j.id and jl.company_id = p_company
    join erp.gl_accounts ga on ga.id = jl.gl_account_id
    where j.company_id = p_company and j.posting_date between p_from and p_to
      and erp.counts_in_reports(j.status, j.id) and j.entry_type not in ('closing_pl', 'closing')
      and exists (select 1 from erp.fs_mapping fm where fm.statement = 'pyg' and ga.account_no like fm.prefix || '%'
                  and 'P6' in (fm.debit_line, fm.credit_line)
                  and not exists (select 1 from erp.fs_mapping f2 where f2.statement = 'pyg' and ga.account_no like f2.prefix || '%'
                                  and length(f2.prefix) > length(fm.prefix)))
    group by 1, 2, 3, 4, 5, 6
  ), e as (
    select l.id, l.entry_no, l.posting_date, l.description, l.year, sum(l.amt) as amt,
           jsonb_object_agg(l.acc, l.amt) as by_account
    from l group by 1, 2, 3, 4, 5
  )
  select coalesce(jsonb_agg(jsonb_build_object('entry_id', e.id, 'entry_no', e.entry_no, 'year', e.year, 'date', e.posting_date,
           'description', e.description, 'amount', e.amt, 'by_account', e.by_account,
           'run_id', (select pr.id from erp.payroll_runs pr where pr.entry_id = e.id),
           'cancels_run', (select pr.id from erp.payroll_runs pr where pr.cancel_entry_id = e.id))
           order by e.posting_date, e.entry_no), '[]'),
         coalesce(sum(e.amt), 0)
    into v_entries, v_ent_total
  from e;

  -- 4 a 6. Cada nómina contabilizada de esos asientos: sus empleados, sus conceptos y sus centros
  for r in select pr.*, (x->>'amount')::numeric as entry_amount
           from jsonb_array_elements(v_entries) x join erp.payroll_runs pr on pr.id = (x->>'run_id')::uuid order by pr.period loop
    select coalesce(jsonb_agg(jsonb_build_object('employee_id', s.employee_id, 'code', em.code, 'name', em.name,
             'contract_type', em.contract_type, 'agreement_group', em.agreement_group,
             'gross', s.salary + s.extra_accrual, 'ss_employer', s.ss_employer, 'ss_employee', s.ss_employee, 'irpf', s.irpf, 'net', s.net,
             'cost', s.salary + s.extra_accrual + s.ss_employer, 'cc_base', s.cc_base, 'cp_base', s.cp_base,
             'lines', coalesce((select jsonb_agg(jsonb_build_object('section', pl.section, 'concept', pl.concept, 'name', pl.name, 'name_en', pl.name_en,
                         'qty', pl.qty, 'price', pl.price, 'base', pl.base, 'pct', pl.pct, 'amount', pl.amount) order by pl.line_no)
                       from erp.payslip_lines pl where pl.run_id = s.run_id and pl.employee_id = s.employee_id), '[]'),
             'earnings_total', coalesce((select sum(pl.amount) from erp.payslip_lines pl where pl.run_id = s.run_id and pl.employee_id = s.employee_id
                                         and pl.section in ('earning', 'accrual')), 0),
             'employer_total', coalesce((select sum(pl.amount) from erp.payslip_lines pl where pl.run_id = s.run_id and pl.employee_id = s.employee_id
                                         and pl.section = 'employer'), 0),
             'has_lines', exists (select 1 from erp.payslip_lines pl where pl.run_id = s.run_id and pl.employee_id = s.employee_id),
             'hours', coalesce((select jsonb_agg(jsonb_build_object('center_code', cc.code, 'center', cc.name, 'center_en', cc.name_en,
                         'normal_hours', ph.normal_hours, 'extra_hours', ph.extra_hours, 'overtime_kind', ph.overtime_kind,
                         'amount', (select sp.amount from erp.payroll_center_split(r.id) sp where sp.employee_id = s.employee_id and sp.center_id = cc.id))
                         order by cc.sort, cc.code)
                       from erp.payroll_hours ph join erp.cost_centers cc on cc.id = ph.center_id
                       where ph.employee_id = s.employee_id and ph.period = r.period), '[]'))
             order by em.code), '[]'),
           coalesce(sum(s.salary + s.extra_accrual + s.ss_employer), 0)
      into v_slips, v_slip_total
    from erp.payslips s join erp.employees em on em.id = s.employee_id where s.run_id = r.id;
    select coalesce(jsonb_agg(jsonb_build_object('center_code', c.code, 'center', c.name, 'center_en', c.name_en, 'hours', c.hours, 'amount', c.amount)
             order by c.sort nulls last, c.code), '[]'), coalesce(sum(c.amount), 0)
      into v_centers, v_cent_total
    from (select sp.center_code as code, cc.name, cc.name_en, cc.sort, sum(sp.hours) as hours, sum(sp.amount) as amount
          from erp.payroll_center_split(r.id) sp left join erp.cost_centers cc on cc.id = sp.center_id
          group by 1, 2, 3, 4) c;
    v_run_amount := r.entry_amount;
    v_runs := v_runs || jsonb_build_object('run_id', r.id, 'period', r.period, 'status', r.status, 'entry_amount', v_run_amount,
      'payslips', v_slips, 'total', v_slip_total, 'diff', v_run_amount - v_slip_total,
      'centers', v_centers, 'centers_total', v_cent_total, 'centers_diff', v_slip_total - v_cent_total);
  end loop;

  return jsonb_build_object('company_id', p_company, 'from', p_from, 'to', p_to,
    'pyg', jsonb_build_object('amount', v_pyg),
    'accounts', jsonb_build_object('items', v_accounts, 'total', v_acc_total, 'diff', v_pyg - v_acc_total),
    'entries', jsonb_build_object('items', v_entries, 'total', v_ent_total, 'diff', v_acc_total - v_ent_total),
    'runs', v_runs);
end $$;

revoke all on function erp.save_agreement(jsonb), erp.copy_agreement(uuid, int, int), erp.save_payroll_hours(jsonb),
  erp.payroll_center_split(uuid), erp.personnel_drilldown(uuid, date, date) from public, anon;
grant execute on function erp.save_agreement(jsonb), erp.copy_agreement(uuid, int, int), erp.save_payroll_hours(jsonb),
  erp.payroll_center_split(uuid), erp.personnel_drilldown(uuid, date, date) to authenticated;

-- ---------------------------------------------------------------------
-- 12) El caso «Salsas Laurisilva»: convenio 2026, plantilla, horas y nómina de ABRIL (§3 del diseño v0.77.0)
--   La plantilla viene del obrador anterior (subrogación, art. 44 ET): por eso su antigüedad es anterior al alta en la
--   empresa (1-1-2026). Pedro 2 trienios, Lucía y Jorge 1, Marta, Luis y Sara 0. IRPF 10 % provisional (v0.78: calculado).
--   Interna: la llaman el cargador y el arreglo de las empresas que ya existen.
-- ---------------------------------------------------------------------
create or replace function erp.cost_case_salsas_payroll(e uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
declare x record; v_emp uuid; n int := 0;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.payroll_runs where company_id = e and period = '2026-04-30' and status = 'posted') then return; end if;
  perform erp.save_agreement(jsonb_build_object('company_id', e, 'year', 2026, 'name', 'Convenio de práctica 2026 (ficticio)',
    'seniority_amount', 30, 'seniority_years', 3, 'extra_payments', 2, 'extra_prorated', true, 'extra_with_seniority', true,
    'overtime_price', 15,
    'groups', '[{"code": "JEFE", "name": "Jefe de planta", "name_en": "Plant manager", "ss_group": 3, "base_salary": 1700},
                {"code": "OFADM", "name": "Oficial administrativo", "name_en": "Administrative officer", "ss_group": 5, "base_salary": 1450},
                {"code": "OF1", "name": "Oficial 1.ª de fábrica", "name_en": "First-class factory worker", "ss_group": 8, "base_salary": 1400},
                {"code": "PEON", "name": "Peón", "name_en": "Labourer", "ss_group": 10, "base_salary": 1300}]'::jsonb,
    'bonuses', '[{"code": "TRANSP", "name": "Plus de transporte", "name_en": "Transport allowance", "amount": 60, "contributes": true}]'::jsonb));
  for x in select * from (values
      ('Pedro', 'JEFE', 'indefinite', '2019-03-01'::date, 3.00, '[{"c": "05", "h": 160, "x": 0}]'),
      ('Lucía', 'OFADM', 'indefinite', '2022-09-01'::date, 1.00, '[{"c": "90", "h": 160, "x": 0}]'),
      ('Marta', 'OF1', 'indefinite', '2024-02-01'::date, 3.00, '[{"c": "02", "h": 160, "x": 6}]'),
      ('Jorge', 'OF1', 'indefinite', '2022-11-02'::date, 3.00, '[{"c": "03", "h": 120, "x": 0}, {"c": "04", "h": 40, "x": 0}]'),
      ('Luis',  'PEON', 'indefinite', '2025-01-07'::date, 3.00, '[{"c": "01", "h": 160, "x": 0}]'),
      ('Sara',  'PEON', 'temporary', '2026-01-01'::date, 3.00, '[{"c": "01", "h": 80, "x": 0}, {"c": "02", "h": 80, "x": 0}]'))
      v(name, grp, contract, senior, atep, hours) loop
    v_emp := erp.save_employee(jsonb_build_object('company_id', e, 'name', x.name, 'contract_type', x.contract, 'hire_date', '2026-01-01',
      'seniority_date', x.senior, 'agreement_group', x.grp, 'extra_payments', 2, 'extra_prorated', true, 'irpf_pct', 10, 'at_ep_pct', x.atep));
    insert into erp.payroll_hours (company_id, employee_id, period, center_id, normal_hours, extra_hours)
    select e, v_emp, '2026-04-30', c.id, (h->>'h')::numeric, (h->>'x')::numeric
    from jsonb_array_elements(x.hours::jsonb) h join erp.cost_centers c on c.company_id = e and c.code = h->>'c';
  end loop;
  perform erp.run_payroll(jsonb_build_object('company_id', e, 'period', '2026-04-30'));
  perform erp.case_mark(e, 24);
end $$;
revoke all on function erp.cost_case_salsas_payroll(uuid) from public, anon;
grant execute on function erp.cost_case_salsas_payroll(uuid) to authenticated;

insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('salsas_laurisilva', 24, 'year', '30 de abril', '30 April', 'Nómina de abril (convenio, horas y cotización completa)', 'April payroll (agreement, hours and full contributions)',
 '640 y 642 a 476, 4751 y 465 · 14.102,65',
 'Seis nóminas con el convenio de práctica: salario base, antigüedad, plus de transporte, prorrata de las pagas y las 6 horas extra de Marta. Cada cuota se calcula aparte. Marta cobra 1.489,22 € netos y a la empresa le cuesta 2.382,75 €. El coste se reparte entre centros por las horas.',
 'Six payslips under the practice agreement: base salary, seniority, transport allowance, prorated extra payments and Marta''s 6 overtime hours. Each contribution is calculated separately. Marta takes home €1,489.22 and costs the company €2,382.75. The cost is allocated to centres by hours.',
 'payroll_slip', null)
on conflict (case_key, n) do update set phase = excluded.phase, date_label = excluded.date_label, date_label_en = excluded.date_label_en,
  title = excluded.title, title_en = excluded.title_en, entry = excluded.entry, why = excluded.why, why_en = excluded.why_en,
  screen = excluded.screen, checklist_code = excluded.checklist_code;

-- El cargador (lo llama erp.load_case, que ya ha comprobado quién lo carga y que la empresa está vacía)
-- v0.74.0: la ficha de costo 2026, las capacidades normales y marzo (en borrador)
-- v0.76.0: y el presupuesto 2026, aprobado (lo único que cambia respecto a la 0113)
-- v0.77.0: y la nómina de abril (convenio, plantilla, horas y nómina contabilizada; lo único que cambia respecto a la 0115)
create or replace function erp.cost_case_salsas(e uuid, p_mode text)
returns void language plpgsql set search_path = erp, public set jit = off as $$
declare
  c text; agri uuid; dist uuid; envs uuid; maq uuid; sumi uuid; gest uuid; cli1 uuid; cli2 uuid;
  f uuid; v_jan uuid; v_feb uuid; v_mar uuid;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.journal_entries j where j.company_id = e) or exists (select 1 from erp.cost_months m where m.company_id = e) then
    raise exception 'Load the case into a new company: this one already has entries';
  end if;
  perform erp.create_fiscal_year(e, 2026) where not exists (select 1 from erp.fiscal_years fy where fy.company_id = e and fy.year = 2026);
  perform erp.setup_taxes(e);
  perform erp.setup_withholdings(e);
  foreach c in array array['57200001:Banco', '60100001:Compras de materias primas', '60200001:Compras de otros aprovisionamientos',
    '62300001:Gestoría', '62500001:Primas de seguros', '62800001:Suministros', '64000001:Sueldos y salarios',
    '64200001:Seguridad Social a cargo de la empresa', '70100001:Ventas de productos terminados', '21300001:Molino',
    '21300002:Envasadora', '35000001:Productos terminados', '71200001:Variación de existencias de productos terminados',
    '33000001:Productos en curso', '71000001:Variación de existencias de productos en curso'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;
  select partner_id into agri from erp.create_partner(e, 'vendor',   'Agrícola Ficticia del Valle SL',     'B38101010');
  select partner_id into dist from erp.create_partner(e, 'vendor',   'Distribuciones Ficticias Atlánticas SL', 'B38102026');
  select partner_id into envs from erp.create_partner(e, 'vendor',   'Envases Ficticios Canarios SL',     'B38103032');
  select partner_id into maq  from erp.create_partner(e, 'vendor',   'Maquinaria Industrial Ficticia SL', 'B38104048');
  select partner_id into sumi from erp.create_partner(e, 'creditor', 'Suministros Ficticios del Norte SL', 'B38105052');
  select partner_id into gest from erp.create_partner(e, 'creditor', 'Gestoría Ficticia Rivero',          erp.syn_nif(38201020));
  select partner_id into cli1 from erp.create_partner(e, 'customer', 'Supermercados Ficticios Isleños SL', 'B38106068');
  select partner_id into cli2 from erp.create_partner(e, 'customer', 'Tienda Gourmet Ficticia SL',        'B38107074');

  -- ============================== ENERO ==============================
  -- 1. Constitución
  perform erp.equity_incorporation(jsonb_build_object('company_id', e, 'date', '2026-01-01', 'capital', 60000, 'bank_account_no', '57200001'));
  perform erp.case_mark(e, 1);
  -- 2. Las dos máquinas: factura y ficha de inmovilizado (10 años: 400 € y 500 € al mes)
  f := erp.case_invoice(e, 'purchase', maq, '2026-01-01', 'MQ-1', 'Molino y envasadora',
         '[{"account_no": "21300001", "amount": 48000, "tax_code": "IGIC7", "description": "Molino"},
           {"account_no": "21300002", "amount": 60000, "tax_code": "IGIC7", "description": "Envasadora"}]');
  perform erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', 'Molino', 'asset_account_no', '21300001', 'cost', 48000,
    'useful_life_months', 120, 'start_date', '2026-01-01', 'acquisition_date', '2026-01-01', 'invoice_id', f));
  perform erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', 'Envasadora', 'asset_account_no', '21300002', 'cost', 60000,
    'useful_life_months', 120, 'start_date', '2026-01-01', 'acquisition_date', '2026-01-01', 'invoice_id', f));
  perform erp.case_mark(e, 2);
  -- 3. Compras de materiales (601 y 602). AF-67: la verdura y el aceite, con IGIC 0 %
  perform erp.case_invoice(e, 'purchase', agri, '2026-01-05', 'AG-1', 'Verdura de enero',
    '[{"account_no": "60100001", "amount": 1500, "tax_code": "IGIC0", "description": "Pimiento rojo · 500 kg"},
      {"account_no": "60100001", "amount": 1600, "tax_code": "IGIC0", "description": "Pimiento verde y cilantro · 400 kg"},
      {"account_no": "60100001", "amount": 1200, "tax_code": "IGIC0", "description": "Pimienta picona · 200 kg"}]');
  perform erp.case_invoice(e, 'purchase', dist, '2026-01-05', 'DA-1', 'Aceite, vinagre y especias de enero',
    '[{"account_no": "60100001", "amount": 6225, "tax_code": "IGIC0", "description": "Aceite · 1.245 kg"},
      {"account_no": "60100001", "amount": 330, "tax_code": "IGIC7", "description": "Vinagre · 330 kg"},
      {"account_no": "60100001", "amount": 1080, "tax_code": "IGIC7", "description": "Sal y especias · 135 kg"}]');
  perform erp.case_invoice(e, 'purchase', envs, '2026-01-07', 'EN-1', 'Envases de enero',
    '[{"account_no": "60200001", "amount": 3240, "tax_code": "IGIC7", "description": "Frasco y tapa · 10.800 u"},
      {"account_no": "60200001", "amount": 540, "tax_code": "IGIC7", "description": "Etiqueta · 10.800 u"},
      {"account_no": "60200001", "amount": 540, "tax_code": "IGIC7", "description": "Caja de cartón · 900 u"}]');
  perform erp.case_mark(e, 3);
  -- 4. Suministros (628) y gestoría (623, con retención)
  perform erp.case_invoice(e, 'purchase', sumi, '2026-01-31', 'SU-1', 'Suministros de enero',
    '[{"account_no": "62800001", "amount": 200, "tax_code": "IGIC7", "description": "Agua y limpieza"},
      {"account_no": "62800001", "amount": 890, "tax_code": "IGIC7", "description": "Energía"},
      {"account_no": "62800001", "amount": 180, "tax_code": "IGIC7", "description": "Otros suministros"}]');
  perform erp.case_invoice(e, 'purchase', gest, '2026-01-31', 'GE-1', 'Gestoría de enero',
    '[{"account_no": "62300001", "amount": 300, "tax_code": "IGIC7"}]', 'IRPF15');
  perform erp.case_mark(e, 4);
  -- 5. Nóminas (simplificado: sueldos y Seguridad Social, pagados en el mes)
  perform erp.case_entry(e, '2026-01-31', 'Nóminas de enero (sueldos y Seguridad Social, simplificado)',
    '[["64000001", 10000, 0], ["64200001", 3100, 0], ["57200001", 0, 13100]]');
  perform erp.case_mark(e, 5);
  -- 6. Seguro de la fábrica, exento
  perform erp.case_entry(e, '2026-01-31', 'Seguro de la fábrica · enero', '[["62500001", 450, 0], ["57200001", 0, 450]]');
  perform erp.case_mark(e, 6);
  -- 7. Amortización de enero
  perform erp.post_depreciation(e, '2026-01-31');
  perform erp.case_mark(e, 7);
  -- 8. Ventas de enero (AF-68: el tipo de las ventas de mojo, pendiente de validar)
  perform erp.case_invoice(e, 'sale', cli1, '2026-01-20', null, 'Mojos · enero',
    '[{"account_no": "70100001", "amount": 21000, "tax_code": "IGIC7", "description": "Mojo rojo · 350 cajas"},
      {"account_no": "70100001", "amount": 17360, "tax_code": "IGIC7", "description": "Mojo verde · 280 cajas"}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-01-25', null, 'Mojo picón · enero',
    '[{"account_no": "70100001", "amount": 10500, "tax_code": "IGIC7", "description": "Mojo picón · 150 cajas"}]');
  perform erp.case_mark(e, 8);

  -- ============================= FEBRERO =============================
  -- 10. Compras de febrero: el pimiento verde, a 4,30 €/kg
  perform erp.case_invoice(e, 'purchase', agri, '2026-02-05', 'AG-2', 'Verdura de febrero',
    '[{"account_no": "60100001", "amount": 1500, "tax_code": "IGIC0", "description": "Pimiento rojo · 500 kg"},
      {"account_no": "60100001", "amount": 1720, "tax_code": "IGIC0", "description": "Pimiento verde y cilantro · 400 kg"},
      {"account_no": "60100001", "amount": 1200, "tax_code": "IGIC0", "description": "Pimienta picona · 200 kg"}]');
  perform erp.case_invoice(e, 'purchase', dist, '2026-02-05', 'DA-2', 'Aceite, vinagre y especias de febrero',
    '[{"account_no": "60100001", "amount": 6125, "tax_code": "IGIC0", "description": "Aceite · 1.225 kg"},
      {"account_no": "60100001", "amount": 330, "tax_code": "IGIC7", "description": "Vinagre · 330 kg"},
      {"account_no": "60100001", "amount": 1000, "tax_code": "IGIC7", "description": "Sal y especias · 125 kg"}]');
  perform erp.case_invoice(e, 'purchase', envs, '2026-02-07', 'EN-2', 'Envases de febrero',
    '[{"account_no": "60200001", "amount": 3060, "tax_code": "IGIC7", "description": "Frasco y tapa · 10.200 u"},
      {"account_no": "60200001", "amount": 510, "tax_code": "IGIC7", "description": "Etiqueta · 10.200 u"},
      {"account_no": "60200001", "amount": 510, "tax_code": "IGIC7", "description": "Caja de cartón · 850 u"}]');
  perform erp.case_mark(e, 10);
  -- 11. Suministros y gestoría de febrero
  perform erp.case_invoice(e, 'purchase', sumi, '2026-02-28', 'SU-2', 'Suministros de febrero',
    '[{"account_no": "62800001", "amount": 200, "tax_code": "IGIC7", "description": "Agua y limpieza"},
      {"account_no": "62800001", "amount": 760, "tax_code": "IGIC7", "description": "Energía"},
      {"account_no": "62800001", "amount": 170, "tax_code": "IGIC7", "description": "Otros suministros"}]');
  perform erp.case_invoice(e, 'purchase', gest, '2026-02-28', 'GE-2', 'Gestoría de febrero',
    '[{"account_no": "62300001", "amount": 300, "tax_code": "IGIC7"}]', 'IRPF15');
  perform erp.case_mark(e, 11);
  -- 12. Nóminas de febrero
  perform erp.case_entry(e, '2026-02-28', 'Nóminas de febrero (sueldos y Seguridad Social, simplificado)',
    '[["64000001", 9675, 0], ["64200001", 3000, 0], ["57200001", 0, 12675]]');
  perform erp.case_mark(e, 12);
  -- 13. Seguro de la fábrica de febrero
  perform erp.case_entry(e, '2026-02-28', 'Seguro de la fábrica · febrero', '[["62500001", 450, 0], ["57200001", 0, 450]]');
  perform erp.case_mark(e, 13);
  -- 14. Amortización de febrero
  perform erp.post_depreciation(e, '2026-02-28');
  perform erp.case_mark(e, 14);
  -- 15. Ventas de febrero
  perform erp.case_invoice(e, 'sale', cli1, '2026-02-20', null, 'Mojos · febrero',
    '[{"account_no": "70100001", "amount": 22800, "tax_code": "IGIC7", "description": "Mojo rojo · 380 cajas"},
      {"account_no": "70100001", "amount": 14880, "tax_code": "IGIC7", "description": "Mojo verde · 240 cajas"}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-02-25', null, 'Mojo picón · febrero',
    '[{"account_no": "70100001", "amount": 14700, "tax_code": "IGIC7", "description": "Mojo picón · 210 cajas"}]');
  perform erp.case_mark(e, 15);

  -- ============================== MARZO ==============================
  -- v0.74.0 · El aceite sube a 5,20 €/kg, el pimiento verde vuelve a 4,00 €/kg y se fabrica menos (800 cajas)
  -- 17. Compras de marzo
  perform erp.case_invoice(e, 'purchase', agri, '2026-03-05', 'AG-3', 'Verdura de marzo',
    '[{"account_no": "60100001", "amount": 1500, "tax_code": "IGIC0", "description": "Pimiento rojo · 500 kg"},
      {"account_no": "60100001", "amount": 1400, "tax_code": "IGIC0", "description": "Pimiento verde y cilantro · 350 kg"},
      {"account_no": "60100001", "amount": 600, "tax_code": "IGIC0", "description": "Pimienta picona · 100 kg"}]');
  perform erp.case_invoice(e, 'purchase', dist, '2026-03-05', 'DA-3', 'Aceite, vinagre y especias de marzo',
    '[{"account_no": "60100001", "amount": 5460, "tax_code": "IGIC0", "description": "Aceite · 1.050 kg a 5,20"},
      {"account_no": "60100001", "amount": 280, "tax_code": "IGIC7", "description": "Vinagre · 280 kg"},
      {"account_no": "60100001", "amount": 920, "tax_code": "IGIC7", "description": "Sal y especias · 115 kg"}]');
  perform erp.case_invoice(e, 'purchase', envs, '2026-03-07', 'EN-3', 'Envases de marzo',
    '[{"account_no": "60200001", "amount": 2880, "tax_code": "IGIC7", "description": "Frasco y tapa · 9.600 u"},
      {"account_no": "60200001", "amount": 480, "tax_code": "IGIC7", "description": "Etiqueta · 9.600 u"},
      {"account_no": "60200001", "amount": 480, "tax_code": "IGIC7", "description": "Caja de cartón · 800 u"}]');
  perform erp.case_mark(e, 17);
  -- 18. Suministros y gestoría de marzo
  perform erp.case_invoice(e, 'purchase', sumi, '2026-03-31', 'SU-3', 'Suministros de marzo',
    '[{"account_no": "62800001", "amount": 190, "tax_code": "IGIC7", "description": "Agua y limpieza"},
      {"account_no": "62800001", "amount": 566, "tax_code": "IGIC7", "description": "Energía"},
      {"account_no": "62800001", "amount": 160, "tax_code": "IGIC7", "description": "Otros suministros"}]');
  perform erp.case_invoice(e, 'purchase', gest, '2026-03-31', 'GE-3', 'Gestoría de marzo',
    '[{"account_no": "62300001", "amount": 300, "tax_code": "IGIC7"}]', 'IRPF15');
  perform erp.case_mark(e, 18);
  -- 19. Nóminas de marzo
  perform erp.case_entry(e, '2026-03-31', 'Nóminas de marzo (sueldos y Seguridad Social, simplificado)',
    '[["64000001", 9675, 0], ["64200001", 3000, 0], ["57200001", 0, 12675]]');
  perform erp.case_mark(e, 19);
  -- 20. Seguro de la fábrica de marzo
  perform erp.case_entry(e, '2026-03-31', 'Seguro de la fábrica · marzo', '[["62500001", 450, 0], ["57200001", 0, 450]]');
  perform erp.case_mark(e, 20);
  -- 21. Amortización de marzo
  perform erp.post_depreciation(e, '2026-03-31');
  perform erp.case_mark(e, 21);
  -- 22. Ventas de marzo
  perform erp.case_invoice(e, 'sale', cli1, '2026-03-20', null, 'Mojos · marzo',
    '[{"account_no": "70100001", "amount": 25200, "tax_code": "IGIC7", "description": "Mojo rojo · 420 cajas"},
      {"account_no": "70100001", "amount": 18600, "tax_code": "IGIC7", "description": "Mojo verde · 300 cajas"}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-03-25', null, 'Mojo picón · marzo',
    '[{"account_no": "70100001", "amount": 8400, "tax_code": "IGIC7", "description": "Mojo picón · 120 cajas"}]');
  perform erp.case_mark(e, 22);

  -- La analítica: centros y productos
  perform erp.save_cost_setup(jsonb_build_object('company_id', e,
    'centers', '[
      {"code": "01", "name": "Recepción y limpieza", "name_en": "Receiving and cleaning", "kind": "production", "sort": 10, "out_unit": "kg", "base": "in", "normal_scrap_pct": 10, "normal_capacity": 1000,
       "description": "Lava, limpia y pesa la verdura (merma normal del 10 %)", "description_en": "Washes, cleans and weighs the vegetables (10 % normal scrap)"},
      {"code": "02", "name": "Molienda y mezcla", "name_en": "Grinding and mixing", "kind": "production", "sort": 20, "out_unit": "kg", "base": "out", "normal_capacity": 2500,
       "description": "Muele y mezcla con aceite, vinagre y especias; el mojo reposa antes de envasarse", "description_en": "Grinds and mixes with oil, vinegar and spices; the mojo rests before filling"},
      {"code": "03", "name": "Envasado", "name_en": "Filling", "kind": "production", "sort": 30, "out_unit": "jar", "base": "out", "normal_capacity": 10000,
       "description": "Llena y tapa los frascos de 250 g", "description_en": "Fills and caps the 250 g jars"},
      {"code": "04", "name": "Etiquetado y embalado", "name_en": "Labelling and packing", "kind": "production", "sort": 40, "out_unit": "box", "base": "out", "normal_capacity": 850,
       "description": "Dos procesos en un centro: etiqueta y mete 12 frascos en cada caja", "description_en": "Two processes in one centre: labels and packs 12 jars per box"},
      {"code": "05", "name": "Terminado", "name_en": "Finished goods", "kind": "finished", "sort": 50, "out_unit": "box", "base": "in", "normal_capacity": 850,
       "description": "Recibe lo acabado y acumula lo general de fábrica que no se puede asignar", "description_en": "Receives finished goods and collects the general factory costs that cannot be assigned"},
      {"code": "47", "name": "Mermas", "name_en": "Scrap", "kind": "scrap", "sort": 60,
       "description": "Los kilos perdidos y su coste (informativo)", "description_en": "The kilos lost and their cost (for information)"},
      {"code": "90", "name": "Administración (no incorporable)", "name_en": "Administration (not a production cost)", "kind": "outside", "sort": 90,
       "description": "Lo que no es coste de producción: va a la PyG", "description_en": "What is not a production cost: it goes to the P&L"}]'::jsonb,
    'products', '[
      {"code": "R", "name": "Mojo rojo", "name_en": "Red mojo", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 60},
      {"code": "V", "name": "Mojo verde", "name_en": "Green mojo", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 62},
      {"code": "P", "name": "Mojo picón", "name_en": "Hot mojo", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 70}]'::jsonb));

  -- v0.74.0 · La ficha de costo 2026 (§3.2 del diseño v0.74.0)
  perform erp.cost_case_salsas_standards(e);

  -- El parte de enero
  v_jan := erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 1,
    'inputs', '[
      {"center": "01", "product": "R", "account": "601", "concept": "material", "description": "Pimiento rojo", "quantity": 500, "unit": "kg", "amount": 1500},
      {"center": "01", "product": "V", "account": "601", "concept": "material", "description": "Pimiento verde y cilantro", "quantity": 400, "unit": "kg", "amount": 1600},
      {"center": "01", "product": "P", "account": "601", "concept": "material", "description": "Pimienta picona", "quantity": 200, "unit": "kg", "amount": 1200},
      {"center": "01", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2000},
      {"center": "01", "account": "628", "concept": "other", "description": "Agua y limpieza", "amount": 200},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Aceite", "quantity": 540, "unit": "kg", "amount": 2700},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Aceite", "quantity": 405, "unit": "kg", "amount": 2025},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Aceite", "quantity": 300, "unit": "kg", "amount": 1500},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 150, "unit": "kg", "amount": 150},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 60, "unit": "kg", "amount": 480},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 45, "unit": "kg", "amount": 360},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 30, "unit": "kg", "amount": 240},
      {"center": "02", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 3000},
      {"center": "02", "account": "628", "concept": "other", "description": "Energía", "amount": 650},
      {"center": "02", "account": "681", "concept": "other", "description": "Amortización del molino", "amount": 400},
      {"center": "03", "product": "R", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 4800, "unit": "unit", "amount": 1440},
      {"center": "03", "product": "V", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 3600, "unit": "unit", "amount": 1080},
      {"center": "03", "product": "P", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 2400, "unit": "unit", "amount": 720},
      {"center": "03", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2500},
      {"center": "03", "account": "628", "concept": "other", "description": "Energía", "amount": 240},
      {"center": "03", "account": "681", "concept": "other", "description": "Amortización de la envasadora", "amount": 500},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 4800, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 3600, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 2400, "unit": "unit", "amount": 120},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 400, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 300, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 200, "unit": "unit", "amount": 120},
      {"center": "04", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 1800},
      {"center": "04", "account": "628", "concept": "other", "description": "Otros suministros", "amount": 180},
      {"center": "05", "account": "64", "concept": "labour", "description": "Jefe de planta", "amount": 1800},
      {"center": "05", "account": "625", "concept": "other", "description": "Seguro de la fábrica", "amount": 450},
      {"center": "90", "account": "64", "concept": "labour", "description": "Administración", "amount": 2000},
      {"center": "90", "account": "623", "concept": "other", "description": "Gestoría", "amount": 300}]'::jsonb,
    'flows', '[
      {"center": "01", "product": "R", "qty_in": 500, "qty_out": 450, "qty_scrap": 50},
      {"center": "01", "product": "V", "qty_in": 400, "qty_out": 360, "qty_scrap": 40},
      {"center": "01", "product": "P", "qty_in": 200, "qty_out": 180, "qty_scrap": 20},
      {"center": "02", "product": "R", "qty_in": 450, "qty_out": 1200},
      {"center": "02", "product": "V", "qty_in": 360, "qty_out": 900},
      {"center": "02", "product": "P", "qty_in": 180, "qty_out": 600},
      {"center": "03", "product": "R", "qty_in": 1200, "qty_out": 4800},
      {"center": "03", "product": "V", "qty_in": 900, "qty_out": 3600},
      {"center": "03", "product": "P", "qty_in": 600, "qty_out": 2400},
      {"center": "04", "product": "R", "qty_in": 4800, "qty_out": 400},
      {"center": "04", "product": "V", "qty_in": 3600, "qty_out": 300},
      {"center": "04", "product": "P", "qty_in": 2400, "qty_out": 200},
      {"center": "05", "product": "R", "qty_in": 400, "qty_out": 400},
      {"center": "05", "product": "V", "qty_in": 300, "qty_out": 300},
      {"center": "05", "product": "P", "qty_in": 200, "qty_out": 200}]'::jsonb,
    'sales', '[{"product": "R", "boxes": 350}, {"product": "V", "boxes": 280}, {"product": "P", "boxes": 150}]'::jsonb));

  -- El parte de febrero (§4 del diseño v0.73.0): 20 kg de merma anormal en el verde (CC 01) y 100 kg de mojo verde en
  -- reposo al 50 % de la conversión (CC 02)
  v_feb := erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 2,
    'inputs', '[
      {"center": "01", "product": "R", "account": "601", "concept": "material", "description": "Pimiento rojo", "quantity": 500, "unit": "kg", "amount": 1500},
      {"center": "01", "product": "V", "account": "601", "concept": "material", "description": "Pimiento verde y cilantro", "quantity": 400, "unit": "kg", "amount": 1720},
      {"center": "01", "product": "P", "account": "601", "concept": "material", "description": "Pimienta picona", "quantity": 200, "unit": "kg", "amount": 1200},
      {"center": "01", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2000},
      {"center": "01", "account": "628", "concept": "other", "description": "Agua y limpieza", "amount": 200},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Aceite", "quantity": 540, "unit": "kg", "amount": 2700},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Aceite", "quantity": 385, "unit": "kg", "amount": 1925},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Aceite", "quantity": 300, "unit": "kg", "amount": 1500},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 150, "unit": "kg", "amount": 150},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 60, "unit": "kg", "amount": 480},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 35, "unit": "kg", "amount": 280},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 30, "unit": "kg", "amount": 240},
      {"center": "02", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2900},
      {"center": "02", "account": "628", "concept": "other", "description": "Energía", "amount": 600},
      {"center": "02", "account": "681", "concept": "other", "description": "Amortización del molino", "amount": 400},
      {"center": "03", "product": "R", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 4800, "unit": "unit", "amount": 1440},
      {"center": "03", "product": "V", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 3000, "unit": "unit", "amount": 900},
      {"center": "03", "product": "P", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 2400, "unit": "unit", "amount": 720},
      {"center": "03", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2400},
      {"center": "03", "account": "628", "concept": "other", "description": "Energía", "amount": 160},
      {"center": "03", "account": "681", "concept": "other", "description": "Amortización de la envasadora", "amount": 500},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 4800, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 3000, "unit": "unit", "amount": 150},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 2400, "unit": "unit", "amount": 120},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 400, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 250, "unit": "unit", "amount": 150},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 200, "unit": "unit", "amount": 120},
      {"center": "04", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 1700},
      {"center": "04", "account": "628", "concept": "other", "description": "Otros suministros", "amount": 170},
      {"center": "05", "account": "64", "concept": "labour", "description": "Jefe de planta", "amount": 1675},
      {"center": "05", "account": "625", "concept": "other", "description": "Seguro de la fábrica", "amount": 450},
      {"center": "90", "account": "64", "concept": "labour", "description": "Administración", "amount": 2000},
      {"center": "90", "account": "623", "concept": "other", "description": "Gestoría", "amount": 300}]'::jsonb,
    'flows', '[
      {"center": "01", "product": "R", "qty_in": 500, "qty_out": 450, "qty_scrap": 50},
      {"center": "01", "product": "V", "qty_in": 400, "qty_out": 340, "qty_scrap": 60},
      {"center": "01", "product": "P", "qty_in": 200, "qty_out": 180, "qty_scrap": 20},
      {"center": "02", "product": "R", "qty_in": 450, "qty_out": 1200},
      {"center": "02", "product": "V", "qty_in": 340, "qty_out": 750, "wip_qty": 100, "wip_pct": 50},
      {"center": "02", "product": "P", "qty_in": 180, "qty_out": 600},
      {"center": "03", "product": "R", "qty_in": 1200, "qty_out": 4800},
      {"center": "03", "product": "V", "qty_in": 750, "qty_out": 3000},
      {"center": "03", "product": "P", "qty_in": 600, "qty_out": 2400},
      {"center": "04", "product": "R", "qty_in": 4800, "qty_out": 400},
      {"center": "04", "product": "V", "qty_in": 3000, "qty_out": 250},
      {"center": "04", "product": "P", "qty_in": 2400, "qty_out": 200},
      {"center": "05", "product": "R", "qty_in": 400, "qty_out": 400},
      {"center": "05", "product": "V", "qty_in": 250, "qty_out": 250},
      {"center": "05", "product": "P", "qty_in": 200, "qty_out": 200}]'::jsonb,
    'sales', '[{"product": "R", "boxes": 380}, {"product": "V", "boxes": 240}, {"product": "P", "boxes": 210}]'::jsonb));

  -- v0.74.0 · El parte de marzo (§3.3 del diseño v0.74.0): aceite a 5,20 €/kg; 800 cajas, por debajo de la capacidad
  -- normal; los 100 kg de mojo verde en curso de febrero se terminan. Mano de obra, amortización, jefe de planta y
  -- seguro, fijos; agua, energía y otros, variables (la regla de siempre de erp.cost_default_behavior)
  v_mar := erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 3,
    'inputs', '[
      {"center": "01", "product": "R", "account": "601", "concept": "material", "description": "Pimiento rojo", "quantity": 500, "unit": "kg", "amount": 1500},
      {"center": "01", "product": "V", "account": "601", "concept": "material", "description": "Pimiento verde y cilantro", "quantity": 350, "unit": "kg", "amount": 1400},
      {"center": "01", "product": "P", "account": "601", "concept": "material", "description": "Pimienta picona", "quantity": 100, "unit": "kg", "amount": 600},
      {"center": "01", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2000, "behavior": "fixed"},
      {"center": "01", "account": "628", "concept": "other", "description": "Agua y limpieza", "amount": 190, "behavior": "variable"},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Aceite", "quantity": 540, "unit": "kg", "amount": 2808},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Aceite", "quantity": 360, "unit": "kg", "amount": 1872},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Aceite", "quantity": 150, "unit": "kg", "amount": 780},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 150, "unit": "kg", "amount": 150},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 85, "unit": "kg", "amount": 85},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 45, "unit": "kg", "amount": 45},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 60, "unit": "kg", "amount": 480},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 40, "unit": "kg", "amount": 320},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 15, "unit": "kg", "amount": 120},
      {"center": "02", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2900, "behavior": "fixed"},
      {"center": "02", "account": "628", "concept": "other", "description": "Energía", "amount": 470, "behavior": "variable"},
      {"center": "02", "account": "681", "concept": "other", "description": "Amortización del molino", "amount": 400, "behavior": "fixed"},
      {"center": "03", "product": "R", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 4800, "unit": "unit", "amount": 1440},
      {"center": "03", "product": "V", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 3600, "unit": "unit", "amount": 1080},
      {"center": "03", "product": "P", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 1200, "unit": "unit", "amount": 360},
      {"center": "03", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2400, "behavior": "fixed"},
      {"center": "03", "account": "628", "concept": "other", "description": "Energía", "amount": 96, "behavior": "variable"},
      {"center": "03", "account": "681", "concept": "other", "description": "Amortización de la envasadora", "amount": 500, "behavior": "fixed"},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 4800, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 3600, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 1200, "unit": "unit", "amount": 60},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 400, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 300, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 100, "unit": "unit", "amount": 60},
      {"center": "04", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 1700, "behavior": "fixed"},
      {"center": "04", "account": "628", "concept": "other", "description": "Otros suministros", "amount": 160, "behavior": "variable"},
      {"center": "05", "account": "64", "concept": "labour", "description": "Jefe de planta", "amount": 1675, "behavior": "fixed"},
      {"center": "05", "account": "625", "concept": "other", "description": "Seguro de la fábrica", "amount": 450, "behavior": "fixed"},
      {"center": "90", "account": "64", "concept": "labour", "description": "Administración", "amount": 2000},
      {"center": "90", "account": "623", "concept": "other", "description": "Gestoría", "amount": 300}]'::jsonb,
    'flows', '[
      {"center": "01", "product": "R", "qty_in": 500, "qty_out": 450, "qty_scrap": 50},
      {"center": "01", "product": "V", "qty_in": 350, "qty_out": 315, "qty_scrap": 35},
      {"center": "01", "product": "P", "qty_in": 100, "qty_out": 90, "qty_scrap": 10},
      {"center": "02", "product": "R", "qty_in": 450, "qty_out": 1200},
      {"center": "02", "product": "V", "qty_in": 315, "qty_out": 900},
      {"center": "02", "product": "P", "qty_in": 90, "qty_out": 300},
      {"center": "03", "product": "R", "qty_in": 1200, "qty_out": 4800},
      {"center": "03", "product": "V", "qty_in": 900, "qty_out": 3600},
      {"center": "03", "product": "P", "qty_in": 300, "qty_out": 1200},
      {"center": "04", "product": "R", "qty_in": 4800, "qty_out": 400},
      {"center": "04", "product": "V", "qty_in": 3600, "qty_out": 300},
      {"center": "04", "product": "P", "qty_in": 1200, "qty_out": 100},
      {"center": "05", "product": "R", "qty_in": 400, "qty_out": 400},
      {"center": "05", "product": "V", "qty_in": 300, "qty_out": 300},
      {"center": "05", "product": "P", "qty_in": 100, "qty_out": 100}]'::jsonb,
    'sales', '[{"product": "R", "boxes": 420}, {"product": "V", "boxes": 300}, {"product": "P", "boxes": 120}]'::jsonb));

  -- 9 y 16. Cerrar enero y luego febrero (en «hasta el cierre», los dos quedan en borrador: los cierra quien estudia)
  if p_mode = 'full' then
    perform erp.close_cost_month(v_jan);
    perform erp.close_cost_month(v_feb);
  end if;
  -- 23. Marzo queda en borrador en los dos modos: se cierra después de febrero (v0.74.0)

  -- v0.76.0 · El presupuesto 2026 (§3.1 del diseño v0.76.0), aprobado, en los dos modos
  perform erp.cost_case_salsas_budget(e);

  -- v0.77.0 · 24. La nómina de abril (§3 del diseño v0.77.0), en los dos modos
  perform erp.cost_case_salsas_payroll(e);
end $$;

-- Las empresas del caso que ya existen no reciben abril (como marzo en la 0113: hace falta quien lo carga, el admin):
-- para verlo, se crea la empresa del caso otra vez.
