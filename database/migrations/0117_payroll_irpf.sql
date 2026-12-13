-- =====================================================================
-- 0117 · v0.78.0 · NÓMINA II: retención de IRPF con el procedimiento oficial y el recibo explicado (ADR 0089)
-- ---------------------------------------------------------------------
-- Diseño v0.78.0 (13-12-2026), segunda versión de la serie de nómina (0.77: cotización; 0.79: finiquito).
-- Fuente: AEAT, «Retenciones e ingresos a cuenta del IRPF 2026», procedimiento general (arts. 80 a 89 del Reglamento
-- del IRPF), versión vigente hasta el 9-09-2026 (el régimen especial de La Palma no se aplica).
--   · PARÁMETROS POR AÑO (erp.irpf_params): límites excluyentes, reducción por rendimientos del trabajo, escala,
--     mínimos, 2.000 € de otros gastos, límite del 43 %, tipos mínimos (2 % y 15 %) y máximo (47 %). Sin parámetros
--     del año, no se calcula (AF-87: en 2027 cambia el art. 85 del Reglamento).
--   · MODELO 145 (ficticio) en la ficha del empleado: situación familiar, descendientes, ascendientes, discapacidad y
--     contrato de menos de un año. Con «IRPF calculado» la nómina usa erp.irpf_calc; sin él, el % de la ficha (0049).
--   · ACUMULADOS DE PARTIDA (erp.irpf_openings): bruto, Seguridad Social y retenciones de los meses anteriores a la
--     primera nómina del ERP, para que el cálculo del año salga bien en una nómina que empieza a mitad de año.
--   · ATRIBUTOS DE CADA CONCEPTO del convenio: salarial o no, si cotiza, si tributa (o está exento o no sujeto), si va
--     por mes, días, horas o unidades y si es fijo o variable. El salario base puede ir por días («30 × 46,667»).
--   · erp.irpf_calc(empleado, mes): cada paso del cálculo (retribuciones del año, Seguridad Social, rendimiento neto,
--     reducción, base, mínimo, escala, límite del 43 %, cuota, tipo truncado) y la REGULARIZACIÓN (art. 87): si la
--     cuota del año no cambia, se mantiene el tipo; si cambia, (cuota − ya retenido) / lo que falta por cobrar.
--   · erp.payslip_calc usa ese tipo; la nómina guarda la base de IRPF, la cuota del año y los pasos.
--   · AF-84: AT/EP de 2026 (DA 61.ª LGSS): salsas 1,95 % (IT 1,05 + IMS 0,90) y oficina 1,50 % (0,80 + 0,70), que es
--     también el valor por defecto. AF-85: las bases mínimas por grupo, confirmadas (Orden PJC/297/2026, art. 3).
--   · Caso «Salsas Laurisilva»: modelo 145, acumulados de enero a marzo y la nómina de ABRIL con el IRPF calculado.
-- Pruebas: fase 101 (nueva); la fase 100 cambia solo las cifras de abril. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) AF-84 y AF-85
-- ---------------------------------------------------------------------
alter table erp.employees alter column at_ep_pct set default 1.50;   -- oficina, tarifa 2026: IT 0,80 + IMS 0,70
comment on table erp.ss_group_bases is 'Minimum contribution base per contribution group and year (Orden PJC/297/2026, art. 3)';

-- ---------------------------------------------------------------------
-- 2) Parámetros del IRPF por año (procedimiento general de retenciones)
-- ---------------------------------------------------------------------
create table if not exists erp.irpf_params (
  year              int primary key check (year between 2000 and 2100),
  legal_reference   text not null,
  other_expenses    numeric(15,2) not null,            -- otros gastos deducibles (art. 19.2.f LIRPF): 2.000
  limit_pct         numeric(5,2) not null,             -- límite de la cuota: 43 % de lo que pasa del límite excluyente…
  limit_threshold   numeric(15,2) not null,            -- …con retribuciones de hasta 35.200
  min_pct_short     numeric(5,2) not null,             -- tipo mínimo con contrato de menos de un año: 2 %
  min_pct_special   numeric(5,2) not null,             -- tipo mínimo en relaciones laborales especiales: 15 %
  max_pct           numeric(5,2) not null,             -- tipo máximo: 47 %
  personal_min      numeric(15,2) not null,            -- mínimo del contribuyente: 5.550
  descendant_mins   numeric(15,2)[] not null,          -- 1.º, 2.º, 3.º, 4.º y siguientes
  under3_min        numeric(15,2) not null,            -- por cada descendiente menor de 3 años
  ascendant_min     numeric(15,2) not null,            -- por ascendiente mayor de 65
  ascendant75_min   numeric(15,2) not null,            -- además, si es mayor de 75
  disability_min    numeric(15,2) not null,            -- discapacidad del trabajador, 33 % o más
  disability65_min  numeric(15,2) not null,            -- 65 % o más
  exclusion         jsonb not null,                    -- límites excluyentes: { "1": [0 hijos, 1, 2 o más], "2": […], "3": […] }
  reduction         jsonb not null,                    -- reducción por rendimientos del trabajo, por tramos
  scale             jsonb not null                     -- escala de retención: [{ upto, pct }], el último sin upto
);
comment on table erp.irpf_params is 'IRPF withholding parameters per year (general procedure, arts. 80-89 of the IRPF Regulation): without the year, no calculation';
insert into erp.irpf_params (year, legal_reference, other_expenses, limit_pct, limit_threshold, min_pct_short, min_pct_special, max_pct,
  personal_min, descendant_mins, under3_min, ascendant_min, ascendant75_min, disability_min, disability65_min, exclusion, reduction, scale)
values (2026, 'AEAT, Retenciones e ingresos a cuenta del IRPF 2026 (arts. 80 a 89 RIRPF)', 2000, 43, 35200, 2, 15, 47,
  5550, '{2400, 2700, 4000, 4500}', 2800, 1150, 1400, 3000, 9000,
  '{"1": [null, 17644, 18694], "2": [17197, 18130, 19262], "3": [15876, 16342, 16867]}',
  '[{"upto": 14852, "amount": 7302, "from": 0, "coef": 0},
    {"upto": 17673.52, "amount": 7302, "from": 14852, "coef": 1.75},
    {"upto": 19747.49, "amount": 2364.34, "from": 17673.52, "coef": 1.14}]',
  '[{"upto": 12450, "pct": 19}, {"upto": 20200, "pct": 24}, {"upto": 35200, "pct": 30}, {"upto": 60000, "pct": 37},
    {"upto": 300000, "pct": 45}, {"upto": null, "pct": 47}]')
on conflict (year) do update set legal_reference = excluded.legal_reference, other_expenses = excluded.other_expenses,
  limit_pct = excluded.limit_pct, limit_threshold = excluded.limit_threshold, min_pct_short = excluded.min_pct_short,
  min_pct_special = excluded.min_pct_special, max_pct = excluded.max_pct, personal_min = excluded.personal_min,
  descendant_mins = excluded.descendant_mins, under3_min = excluded.under3_min, ascendant_min = excluded.ascendant_min,
  ascendant75_min = excluded.ascendant75_min, disability_min = excluded.disability_min, disability65_min = excluded.disability65_min,
  exclusion = excluded.exclusion, reduction = excluded.reduction, scale = excluded.scale;
alter table erp.irpf_params enable row level security;
drop policy if exists read on erp.irpf_params;
create policy read on erp.irpf_params for select to authenticated using (true);
revoke all on erp.irpf_params from anon, public;
grant select on erp.irpf_params to authenticated;

-- ---------------------------------------------------------------------
-- 3) Modelo 145 (ficticio) en la ficha del empleado
-- ---------------------------------------------------------------------
alter table erp.employees add column if not exists irpf_auto boolean not null default false;   -- ¿IRPF calculado?
alter table erp.employees add column if not exists family_situation smallint not null default 3;
alter table erp.employees add column if not exists descendants smallint not null default 0;
alter table erp.employees add column if not exists descendants_under3 smallint not null default 0;
alter table erp.employees add column if not exists descendants_full boolean not null default false;   -- ¿se computan por entero?
alter table erp.employees add column if not exists ascendants smallint not null default 0;            -- mayores de 65 que conviven
alter table erp.employees add column if not exists ascendants_over75 smallint not null default 0;
alter table erp.employees add column if not exists ascendants_full boolean not null default false;
alter table erp.employees add column if not exists disability smallint not null default 0;            -- 0, 33 o 65 (%)
alter table erp.employees add column if not exists short_contract boolean not null default false;     -- contrato de menos de un año
alter table erp.employees add column if not exists special_relation boolean not null default false;   -- relación laboral especial
alter table erp.employees drop constraint if exists employees_m145_check;
alter table erp.employees add constraint employees_m145_check check (
  family_situation between 1 and 3 and descendants between 0 and 20 and descendants_under3 between 0 and descendants
  and ascendants between 0 and 4 and ascendants_over75 between 0 and ascendants and disability in (0, 33, 65)
  and (family_situation <> 1 or descendants > 0));

-- Datos del recibo que son de la empresa (ficticios): domicilio y código de cuenta de cotización
alter table erp.companies add column if not exists payroll_address text check (length(payroll_address) <= 160);
alter table erp.companies add column if not exists payroll_ccc text check (length(payroll_ccc) <= 40);

-- ---------------------------------------------------------------------
-- 4) Acumulados de partida: lo cobrado y retenido antes de la primera nómina del ERP en el año
-- ---------------------------------------------------------------------
create table if not exists erp.irpf_openings (
  employee_id  uuid not null references erp.employees(id) on delete cascade,
  company_id   uuid not null references erp.companies(id) on delete cascade,
  year         int not null check (year between 2000 and 2100),
  months       int not null check (months between 1 and 11),
  gross        numeric(15,2) not null check (gross >= 0),      -- retribuciones (lo que tributa)
  ss           numeric(15,2) not null check (ss >= 0),         -- Seguridad Social del trabajador
  irpf         numeric(15,2) not null check (irpf >= 0),       -- retenciones practicadas
  irpf_pct     numeric(5,2) not null check (irpf_pct between 0 and 47),   -- el tipo que se aplicaba
  primary key (employee_id, year)
);
comment on table erp.irpf_openings is 'Opening IRPF accumulations (gross, social security and withholdings) of the months before the first payroll of the year';
create index if not exists irpf_openings_company on erp.irpf_openings (company_id);
alter table erp.irpf_openings enable row level security;
drop policy if exists read on erp.irpf_openings;
create policy read on erp.irpf_openings for select to authenticated using (erp.can_read(company_id));
revoke all on erp.irpf_openings from anon, public;
grant select on erp.irpf_openings to authenticated;

-- ---------------------------------------------------------------------
-- 5) Atributos de cada concepto del convenio (§3.2) y salario base por días (§3.3)
-- ---------------------------------------------------------------------
alter table erp.agreement_bonuses add column if not exists salary_kind text not null default 'salary';
alter table erp.agreement_bonuses add column if not exists tax text not null default 'taxable';
alter table erp.agreement_bonuses add column if not exists unit text not null default 'month';
alter table erp.agreement_bonuses add column if not exists variable boolean not null default false;
alter table erp.agreement_bonuses drop constraint if exists agreement_bonuses_attr_check;
alter table erp.agreement_bonuses add constraint agreement_bonuses_attr_check check (
  salary_kind in ('salary', 'non_salary') and tax in ('taxable', 'exempt', 'not_subject') and unit in ('month', 'day', 'hour', 'unit'));
alter table erp.agreement_groups add column if not exists salary_unit text not null default 'month';
alter table erp.agreement_groups drop constraint if exists agreement_groups_unit_check;
alter table erp.agreement_groups add constraint agreement_groups_unit_check check (salary_unit in ('month', 'day'));

-- Cada línea de la nómina guarda también sus atributos (para el recibo y su explicación)
alter table erp.payslip_lines add column if not exists salary_kind text;
alter table erp.payslip_lines add column if not exists contributes boolean;
alter table erp.payslip_lines add column if not exists tax text;
alter table erp.payslip_lines add column if not exists unit text;
alter table erp.payslip_lines add column if not exists variable boolean;

-- La nómina guarda la base del IRPF, si se calculó, la cuota del año que dio el tipo y los pasos del cálculo
alter table erp.payslips add column if not exists irpf_base numeric(15,2);
alter table erp.payslips add column if not exists irpf_auto boolean not null default false;
alter table erp.payslips add column if not exists irpf_quota numeric(15,2);
alter table erp.payslips add column if not exists irpf_detail jsonb;
update erp.payslips set irpf_base = salary + extra_paid where irpf_base is null;

-- ---------------------------------------------------------------------
-- 6) Guardar el convenio (la de la 0116 + los atributos de los conceptos y el salario por días)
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
    insert into erp.agreement_groups (agreement_id, company_id, code, name, name_en, ss_group, base_salary, sort, salary_unit)
    values (v_id, v_company, upper(btrim(x->>'code')), btrim(x->>'name'), nullif(btrim(x->>'name_en'), ''), (x->>'ss_group')::int,
            round((x->>'base_salary')::numeric, 2), i, coalesce(nullif(x->>'salary_unit', ''), 'month'));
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
end $$;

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
  insert into erp.agreement_groups (agreement_id, company_id, code, name, name_en, ss_group, base_salary, sort, salary_unit)
  select v_id, p_company, code, name, name_en, ss_group, base_salary, sort, salary_unit from erp.agreement_groups where agreement_id = a.id;
  insert into erp.agreement_bonuses (agreement_id, company_id, code, name, name_en, amount, contributes, sort, salary_kind, tax, unit, variable)
  select v_id, p_company, code, name, name_en, amount, contributes, sort, salary_kind, tax, unit, variable
  from erp.agreement_bonuses where agreement_id = a.id;
  return v_id;
end $$;

-- ---------------------------------------------------------------------
-- 7) Alta y cambios del empleado (la de la 0116 + el modelo 145; AT/EP por defecto 1,50 %, AF-84)
--   p: { …los de la 0116…, irpf_auto, family_situation, descendants, descendants_under3, descendants_full, ascendants,
--        ascendants_over75, ascendants_full, disability, short_contract, special_relation }
-- ---------------------------------------------------------------------
create or replace function erp.save_employee(p jsonb)
returns uuid language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_id uuid := (p->>'id')::uuid; v_code text;
        v_group text := nullif(upper(btrim(p->>'agreement_group')), ''); v_salary numeric := (p->>'monthly_salary')::numeric;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payroll in this company'; end if;
  if coalesce(btrim(p->>'name'), '') = '' then raise exception 'The employee needs a name'; end if;
  if (p->>'hire_date') is null and v_id is null then raise exception 'The hire date is required'; end if;
  if coalesce((p->>'family_situation')::int, 3) = 1 and coalesce((p->>'descendants')::int, 0) = 0 then
    raise exception 'Family situation 1 needs at least one descendant';
  end if;
  if v_group is not null then
    select g.base_salary into v_salary from erp.agreement_groups g join erp.labor_agreements a on a.id = g.agreement_id
    where g.company_id = v_company and g.code = v_group order by a.year desc limit 1;
    if v_salary is null then raise exception 'The group % is not in the agreement', v_group; end if;
  end if;
  if coalesce(v_salary, 0) <= 0 then raise exception 'The monthly salary must be greater than zero'; end if;
  if v_id is null then
    select 'EMP-' || lpad((count(*) + 1)::text, 4, '0') into v_code from erp.employees where company_id = v_company;
    insert into erp.employees (company_id, code, name, contract_type, hire_date, end_date, monthly_salary, extra_payments, extra_prorated,
                               irpf_pct, at_ep_pct, agreement_group, seniority_date, irpf_auto, family_situation, descendants,
                               descendants_under3, descendants_full, ascendants, ascendants_over75, ascendants_full, disability,
                               short_contract, special_relation)
    values (v_company, v_code, btrim(p->>'name'), coalesce(p->>'contract_type', 'indefinite'), (p->>'hire_date')::date, (p->>'end_date')::date,
            round(v_salary, 2), coalesce((p->>'extra_payments')::int, 2), coalesce((p->>'extra_prorated')::boolean, false),
            coalesce((p->>'irpf_pct')::numeric, 0), coalesce((p->>'at_ep_pct')::numeric, 1.50), v_group,
            coalesce((p->>'seniority_date')::date, (p->>'hire_date')::date),
            coalesce((p->>'irpf_auto')::boolean, false), coalesce((p->>'family_situation')::int, 3), coalesce((p->>'descendants')::int, 0),
            coalesce((p->>'descendants_under3')::int, 0), coalesce((p->>'descendants_full')::boolean, false),
            coalesce((p->>'ascendants')::int, 0), coalesce((p->>'ascendants_over75')::int, 0), coalesce((p->>'ascendants_full')::boolean, false),
            coalesce((p->>'disability')::int, 0), coalesce((p->>'short_contract')::boolean, false), coalesce((p->>'special_relation')::boolean, false))
    returning id into v_id;
  else
    update erp.employees set name = btrim(p->>'name'), contract_type = coalesce(p->>'contract_type', contract_type),
      end_date = (p->>'end_date')::date, monthly_salary = round(v_salary, 2),
      extra_payments = coalesce((p->>'extra_payments')::int, extra_payments), extra_prorated = coalesce((p->>'extra_prorated')::boolean, extra_prorated),
      irpf_pct = coalesce((p->>'irpf_pct')::numeric, irpf_pct), at_ep_pct = coalesce((p->>'at_ep_pct')::numeric, at_ep_pct),
      agreement_group = v_group, seniority_date = coalesce((p->>'seniority_date')::date, seniority_date),
      irpf_auto = coalesce((p->>'irpf_auto')::boolean, irpf_auto),
      family_situation = coalesce((p->>'family_situation')::int, family_situation),
      descendants = coalesce((p->>'descendants')::int, descendants),
      descendants_under3 = coalesce((p->>'descendants_under3')::int, descendants_under3),
      descendants_full = coalesce((p->>'descendants_full')::boolean, descendants_full),
      ascendants = coalesce((p->>'ascendants')::int, ascendants),
      ascendants_over75 = coalesce((p->>'ascendants_over75')::int, ascendants_over75),
      ascendants_full = coalesce((p->>'ascendants_full')::boolean, ascendants_full),
      disability = coalesce((p->>'disability')::int, disability),
      short_contract = coalesce((p->>'short_contract')::boolean, short_contract),
      special_relation = coalesce((p->>'special_relation')::boolean, special_relation)
    where id = v_id and company_id = v_company;
    if not found then raise exception 'Employee not found'; end if;
  end if;
  return v_id;
end $$;

-- Datos de la empresa para el recibo (ficticios)
create or replace function erp.save_payroll_header(p_company uuid, p_address text, p_ccc text)
returns void language plpgsql security definer set search_path = erp, public as $$
begin
  if not erp.can_write(p_company) then raise exception 'No permission to register payroll in this company'; end if;
  update erp.companies set payroll_address = nullif(btrim(p_address), ''), payroll_ccc = nullif(btrim(p_ccc), '') where id = p_company;
end $$;

-- ---------------------------------------------------------------------
-- 8) El cálculo de la nómina SIN el IRPF: erp.payslip_core(empleado, mes, solo_fijo)
--    Es el de la 0116 con los atributos de cada concepto. Con p_fixed = true deja fuera lo que no se puede prever (las
--    horas extra): es el «mes normal» con el que se hace la previsión de los meses que faltan.
--    Devuelve, además de lo de siempre, 'taxable' (lo que tributa del mes, sin la paga extra que se paga), 'irpf_base'
--    (con ella), las líneas hasta las cuotas del trabajador ('lines') y las de la empresa aparte ('employer_lines').
-- ---------------------------------------------------------------------
create or replace function erp.payslip_core(p_employee uuid, p_period date, p_fixed boolean default false)
returns jsonb language plpgsql stable as $$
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
  -- atributos de los conceptos salariales normales: salarial, cotiza, tributa
  k_sal    constant jsonb := '{"salary_kind": "salary", "contributes": true, "tax": "taxable", "variable": false}';
begin
  select * into e from erp.employees where id = p_employee;
  select * into lim from erp.ss_limits where year = v_year;
  if lim.year is null then raise exception 'There are no contribution rates for %: they are published each year (Orden de cotización)', v_year; end if;

  if e.agreement_group is null then
    v_extras := e.extra_payments; v_prorated := e.extra_prorated; v_extra_base := e.monthly_salary;
    v_fixed := e.monthly_salary; v_contrib := e.monthly_salary; v_taxable := e.monthly_salary; v_min := lim.min_base;
    v_lines := v_lines || (jsonb_build_object('section', 'earning', 'concept', 'salary', 'amount', e.monthly_salary, 'unit', 'month') || k_sal);
  else
    select * into ag from erp.labor_agreements where company_id = e.company_id and year = v_year;
    if ag.id is null then raise exception 'There is no labour agreement for %: without the year''s agreement the payroll is not calculated', v_year; end if;
    select * into gr from erp.agreement_groups where agreement_id = ag.id and code = e.agreement_group;
    if gr.code is null then raise exception 'The group % is not in the % agreement', e.agreement_group, v_year; end if;
    v_extras := ag.extra_payments; v_prorated := ag.extra_prorated;
    v_trien := floor(extract(year from age(p_period, coalesce(e.seniority_date, e.hire_date))) / ag.seniority_years)::int;
    v_senior := v_trien * ag.seniority_amount;
    v_extra_base := gr.base_salary + case when ag.extra_with_seniority then v_senior else 0 end;
    v_fixed := gr.base_salary + v_senior; v_contrib := v_fixed; v_taxable := v_fixed;
    -- v0.78.0 · salario por días: «30 × 46,667» (el importe del mes es el mismo)
    v_lines := v_lines || (jsonb_build_object('section', 'earning', 'concept', 'base_salary', 'name', gr.name, 'name_en', gr.name_en,
                                              'amount', gr.base_salary, 'unit', gr.salary_unit)
                           || case when gr.salary_unit = 'day' then jsonb_build_object('qty', 30, 'price', round(gr.base_salary / 30, 3)) else '{}' end
                           || k_sal);
    if v_senior <> 0 then
      v_lines := v_lines || (jsonb_build_object('section', 'earning', 'concept', 'seniority', 'qty', v_trien, 'price', ag.seniority_amount,
                                                'amount', v_senior, 'unit', 'unit') || k_sal);
    end if;
    for b in select * from erp.agreement_bonuses where agreement_id = ag.id and amount <> 0 order by sort loop
      v_fixed := v_fixed + b.amount;
      if b.contributes then v_contrib := v_contrib + b.amount; end if;
      if b.tax = 'taxable' then v_taxable := v_taxable + b.amount; end if;
      v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'bonus', 'code', b.code, 'name', b.name, 'name_en', b.name_en,
                                               'contributes', b.contributes, 'amount', b.amount, 'salary_kind', b.salary_kind, 'tax', b.tax,
                                               'unit', b.unit, 'variable', b.variable);
    end loop;
    select coalesce(min(min_base), lim.min_base) into v_min from erp.ss_group_bases where year = v_year and ss_group = gr.ss_group;
    if not p_fixed then
      select coalesce(sum(h.extra_hours) filter (where h.overtime_kind = 'ordinary'), 0),
             coalesce(sum(h.extra_hours) filter (where h.overtime_kind = 'force_majeure'), 0)
        into v_ot_h, v_ot_fm_h
      from erp.payroll_hours h where h.employee_id = e.id and h.period = p_period;
      v_ot := round(v_ot_h * ag.overtime_price, 2); v_ot_fm := round(v_ot_fm_h * ag.overtime_price, 2);
    end if;
  end if;

  v_prorr := round(v_extra_base * v_extras / 12, 2);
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
  v_amt_r := round(v_cp * e.at_ep_pct / 100, 2); v_er := v_er + v_amt_r;
  v_det := v_det || jsonb_build_object('concept', 'at_ep', 'name', 'Accidentes de trabajo y enfermedades profesionales', 'name_en', 'Work accidents and occupational diseases',
                                       'base', v_cp, 'employer_pct', e.at_ep_pct, 'employee_pct', 0, 'employer', v_amt_r, 'employee', 0);
  for r in select * from erp.ss_rates s where s.year = v_year and s.concept like 'overtime%' order by s.sort loop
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
    'agreement_group', e.agreement_group, 'ss_group', gr.ss_group, 'trienios', v_trien, 'min_base', v_min);
end $$;

-- ---------------------------------------------------------------------
-- 9) Las piezas del IRPF
-- ---------------------------------------------------------------------
-- La escala de retención aplicada a un importe (por tramos, redondeada al céntimo)
create or replace function erp.irpf_scale(p_scale jsonb, p_amount numeric)
returns numeric language sql immutable set search_path = erp, public as $$
  select round(coalesce(sum(greatest(least(p_amount, coalesce((t->>'upto')::numeric, p_amount)) - coalesce(prev, 0), 0) * (t->>'pct')::numeric / 100), 0), 2)
  from (select t, lag((t->>'upto')::numeric) over (order by o) as prev from jsonb_array_elements(p_scale) with ordinality x(t, o)) s;
$$;

-- Meses del año (de p_from a p_to) en los que el empleado está de alta
create or replace function erp.irpf_active_months(p_hire date, p_end date, p_year int, p_from int, p_to int)
returns int language sql immutable as $$
  select count(*)::int from generate_series(greatest(p_from, 1), least(p_to, 12)) m
  where p_hire <= (make_date(p_year, m, 1) + interval '1 month - 1 day')::date and (p_end is null or p_end >= make_date(p_year, m, 1));
$$;

-- La cuota del año para unas retribuciones y una Seguridad Social (art. 85 y 86): cada paso, para enseñarlo
create or replace function erp.irpf_quota(pr erp.irpf_params, e erp.employees, p_retrib numeric, p_ss numeric)
returns jsonb language plpgsql immutable set search_path = erp, public as $$
declare
  v_kids int := least(e.descendants, 2);
  v_excl numeric; v_net numeric; v_red numeric := 0; v_base numeric; t jsonb;
  v_desc numeric := 0; v_u3 numeric; v_asc numeric; v_dis numeric; v_min numeric; i int;
  v_sb numeric; v_sm numeric; v_qs numeric; v_l43 numeric; v_quota numeric;
begin
  -- límite excluyente de su situación (situación 1 sin hijos no existe: se usa la 3)
  v_excl := coalesce((pr.exclusion->(e.family_situation::text)->>v_kids)::numeric, (pr.exclusion->'3'->>v_kids)::numeric);
  -- rendimiento neto y reducción por rendimientos del trabajo (sobre el rendimiento neto antes de los 2.000)
  v_net := p_retrib - p_ss;
  for t in select x from jsonb_array_elements(pr.reduction) x loop
    if v_net <= (t->>'upto')::numeric then
      v_red := round((t->>'amount')::numeric - (t->>'coef')::numeric * (v_net - (t->>'from')::numeric), 2);
      exit;
    end if;
  end loop;
  v_red := greatest(v_red, 0);
  v_base := greatest(v_net - pr.other_expenses - v_red, 0);
  -- mínimo personal y familiar (a la mitad salvo que se computen por entero)
  for i in 1..e.descendants loop v_desc := v_desc + pr.descendant_mins[least(i, array_length(pr.descendant_mins, 1))]; end loop;
  v_u3 := e.descendants_under3 * pr.under3_min;
  if not e.descendants_full then v_desc := v_desc / 2; v_u3 := v_u3 / 2; end if;
  v_asc := e.ascendants * pr.ascendant_min + e.ascendants_over75 * pr.ascendant75_min;
  if not e.ascendants_full then v_asc := v_asc / 2; end if;
  v_dis := case e.disability when 65 then pr.disability65_min when 33 then pr.disability_min else 0 end;
  v_min := pr.personal_min + v_desc + v_u3 + v_asc + v_dis;
  -- cuota = escala(base) − escala(mínimo), con mínimo 0; y el límite del 43 % hasta 35.200
  v_sb := erp.irpf_scale(pr.scale, v_base);
  v_sm := erp.irpf_scale(pr.scale, v_min);
  v_qs := greatest(v_sb - v_sm, 0);
  if p_retrib <= pr.limit_threshold then v_l43 := round(greatest(p_retrib - v_excl, 0) * pr.limit_pct / 100, 2); end if;
  v_quota := case when p_retrib <= v_excl then 0 when v_l43 is not null then least(v_qs, v_l43) else v_qs end;
  return jsonb_build_object('retrib', p_retrib, 'ss', p_ss, 'net_income', v_net, 'reduction', v_red, 'other_expenses', pr.other_expenses,
    'base', v_base, 'min', jsonb_build_object('personal', pr.personal_min, 'descendants', v_desc, 'under3', v_u3, 'ascendants', v_asc,
    'disability', v_dis, 'total', v_min), 'scale_base', v_sb, 'scale_min', v_sm, 'quota_scale', v_qs, 'exclusion_limit', v_excl,
    'below_limit', p_retrib <= v_excl, 'limit43', v_l43, 'limit43_applies', v_l43 is not null and v_l43 < v_qs and p_retrib > v_excl,
    'quota', v_quota);
end $$;

-- El tipo general: cuota / retribuciones × 100, TRUNCADO a dos decimales (AF-86), con los mínimos y el máximo
create or replace function erp.irpf_general_pct(pr erp.irpf_params, e erp.employees, q jsonb)
returns numeric language sql immutable set search_path = erp, public as $$
  select case when (q->>'below_limit')::boolean or (q->>'retrib')::numeric <= 0 then 0
    else least(greatest(trunc((q->>'quota')::numeric / (q->>'retrib')::numeric * 100, 2),
                        case when e.special_relation then pr.min_pct_special when e.short_contract then pr.min_pct_short else 0 end),
               pr.max_pct) end;
$$;

-- El cálculo completo del mes (interna): c es el cálculo del mes sin IRPF (erp.payslip_core)
create or replace function erp.irpf_compute(e erp.employees, p_period date, c jsonb)
returns jsonb language plpgsql stable set search_path = erp, public as $$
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
  v_rest int; v_extra_fc numeric := 0; v_fut numeric; v_retrib numeric; v_ss numeric;
  q jsonb; v_gen numeric; v_pct numeric; v_mode text; v_prev_pct numeric; v_prev_quota numeric; v_prev_src text;
  v_left numeric; v_total int; v_avg_g numeric; v_avg_s numeric; m int;
begin
  select * into pr from erp.irpf_params where year = v_year;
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
  v_rest := erp.irpf_active_months(e.hire_date, e.end_date, v_year, v_month + 1, 12);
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
    v_total := erp.irpf_active_months(e.hire_date, e.end_date, v_year, 1, 12);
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
    v_pct := least(greatest(v_pct, 0), pr.max_pct); v_mode := 'regularized';   -- art. 87: lo retenido no se devuelve
  end if;

  return q || jsonb_build_object('year', v_year, 'month', v_month, 'legal_reference', pr.legal_reference,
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
end $$;

-- erp.irpf_calc(empleado, mes): el cálculo del IRPF de un mes, paso a paso (para enseñarlo)
create or replace function erp.irpf_calc(p_employee uuid, p_period date)
returns jsonb language plpgsql stable security definer set search_path = erp, public as $$
declare e erp.employees; v_period date := (date_trunc('month', p_period) + interval '1 month - 1 day')::date;
begin
  select * into e from erp.employees where id = p_employee;
  if e.id is null or not erp.can_read(e.company_id) then raise exception 'Employee not found'; end if;
  return erp.irpf_compute(e, v_period, erp.payslip_core(e.id, v_period, false))
      || jsonb_build_object('employee_id', e.id, 'code', e.code, 'name', e.name, 'irpf_auto', e.irpf_auto);
end $$;

-- Acumulados de partida «como nóminas normales»: p_months meses del mes normal, con el tipo del procedimiento general
-- (interna; la usan el cargador del caso y erp.irpf_opening_suggest)
create or replace function erp.irpf_opening_calc(p_employee uuid, p_year int, p_months int)
returns jsonb language plpgsql stable set search_path = erp, public as $$
declare e erp.employees; pr erp.irpf_params; f jsonb; q jsonb; v_total int; v_pct numeric;
begin
  select * into e from erp.employees where id = p_employee;
  select * into pr from erp.irpf_params where year = p_year;
  if pr.year is null then raise exception 'There are no IRPF parameters for %: the withholding procedure changes each year and is not assumed', p_year; end if;
  if p_months not between 1 and 11 then raise exception 'The opening months must be between 1 and 11'; end if;
  f := erp.payslip_core(e.id, (make_date(p_year, p_months + 1, 1) + interval '1 month - 1 day')::date, true);
  v_total := erp.irpf_active_months(e.hire_date, e.end_date, p_year, 1, 12);
  q := erp.irpf_quota(pr, e, v_total * (f->>'taxable')::numeric, v_total * (f->>'ss_employee')::numeric);
  v_pct := erp.irpf_general_pct(pr, e, q);
  return jsonb_build_object('months', p_months, 'gross', p_months * (f->>'taxable')::numeric, 'ss', p_months * (f->>'ss_employee')::numeric,
    'irpf', p_months * round((f->>'taxable')::numeric * v_pct / 100, 2), 'irpf_pct', v_pct);
end $$;

create or replace function erp.irpf_opening_suggest(p_employee uuid, p_year int, p_months int)
returns jsonb language plpgsql stable security definer set search_path = erp, public as $$
declare v_company uuid;
begin
  select company_id into v_company from erp.employees where id = p_employee;
  if v_company is null or not erp.can_read(v_company) then raise exception 'Employee not found'; end if;
  return erp.irpf_opening_calc(p_employee, p_year, p_months);
end $$;

-- Guardar (o quitar, con months = 0) los acumulados de partida de un empleado y un año
--   p: { employee_id, year, months, gross, ss, irpf, irpf_pct }
create or replace function erp.save_irpf_opening(p jsonb)
returns void language plpgsql security definer set search_path = erp, public as $$
declare e erp.employees; v_year int := (p->>'year')::int; v_months int := coalesce((p->>'months')::int, 0);
begin
  select * into e from erp.employees where id = (p->>'employee_id')::uuid;
  if e.id is null or not erp.can_write(e.company_id) then raise exception 'No permission to register payroll in this company'; end if;
  if v_year is null then raise exception 'The year is required'; end if;
  if exists (select 1 from erp.payslips s join erp.payroll_runs r on r.id = s.run_id
             where s.employee_id = e.id and r.status = 'posted' and extract(year from r.period) = v_year) then
    raise exception 'There are payrolls posted in % for this employee: undo them to change the opening amounts', v_year;
  end if;
  if v_months = 0 then delete from erp.irpf_openings where employee_id = e.id and year = v_year; return; end if;
  if v_months not between 1 and 11 then raise exception 'The opening months must be between 1 and 11'; end if;
  insert into erp.irpf_openings (employee_id, company_id, year, months, gross, ss, irpf, irpf_pct)
  values (e.id, e.company_id, v_year, v_months, round(coalesce((p->>'gross')::numeric, 0), 2), round(coalesce((p->>'ss')::numeric, 0), 2),
          round(coalesce((p->>'irpf')::numeric, 0), 2), coalesce((p->>'irpf_pct')::numeric, 0))
  on conflict (employee_id, year) do update set months = excluded.months, gross = excluded.gross, ss = excluded.ss,
    irpf = excluded.irpf, irpf_pct = excluded.irpf_pct;
end $$;

-- ---------------------------------------------------------------------
-- 10) La nómina de un empleado en un mes: lo de erp.payslip_core + el IRPF (calculado con el modelo 145 o el % de la ficha)
-- ---------------------------------------------------------------------
create or replace function erp.payslip_calc(p_employee uuid, p_period date)
returns jsonb language plpgsql stable as $$
declare e erp.employees; c jsonb; ic jsonb; v_pct numeric; v_irpf numeric; v_base numeric;
begin
  select * into e from erp.employees where id = p_employee;
  c := erp.payslip_core(p_employee, p_period, false);
  v_base := (c->>'irpf_base')::numeric;
  if e.irpf_auto then
    ic := erp.irpf_compute(e, p_period, c);
    v_pct := (ic->>'pct')::numeric;
  else
    v_pct := e.irpf_pct;
  end if;
  v_irpf := round(v_base * v_pct / 100, 2);
  return (c - 'employer_lines') || jsonb_build_object('irpf_pct', v_pct, 'irpf', v_irpf, 'irpf_auto', e.irpf_auto, 'irpf_detail', ic,
    'irpf_quota', (ic->>'quota')::numeric,
    'net', (c->>'salary')::numeric + (c->>'extra_paid')::numeric - v_irpf - (c->>'ss_employee')::numeric,
    'lines', (c->'lines') || jsonb_build_array(jsonb_build_object('section', 'irpf', 'concept', 'irpf', 'base', v_base, 'pct', v_pct, 'amount', v_irpf))
             || (c->'employer_lines'));
end $$;

-- ---------------------------------------------------------------------
-- 11) Contabilizar la nómina del mes (la de la 0116; v0.78.0: guarda también lo del IRPF y los atributos de las líneas)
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
end $$;

-- Modelo 111 (la de la 0050): las percepciones de las nóminas son ahora la base del IRPF (lo que tributa: sin los
-- conceptos exentos o no sujetos). En las nóminas anteriores es lo mismo que antes (salario + paga extra que se paga).
create or replace function erp.withholding_summary(p_company uuid, p_year int, p_quarter int)
returns table (side text, form text, withholding_code text, rate_pct numeric, recipients int, base numeric, amount numeric)
language sql stable as $$
  select * from (
    select r.side, case r.side when 'withheld' then r.form end as form, r.withholding_code, r.rate_pct,
           count(distinct r.partner_id)::int as recipients, sum(r.withholding_base) as base, sum(r.withholding_amount) as amount
    from erp.v_withholding_register r
    where r.company_id = p_company and r.fiscal_year = p_year and r.quarter = p_quarter
    group by r.side, r.form, r.withholding_code, r.rate_pct
    union all
    select 'withheld', '111', 'payroll', null::numeric, count(distinct s.employee_id)::int, sum(coalesce(s.irpf_base, s.salary + s.extra_paid)), sum(s.irpf)
    from erp.payslips s
    join erp.payroll_runs pr on pr.id = s.run_id
    join erp.journal_entries je on je.id = pr.entry_id
    join erp.fiscal_years f on f.id = je.fiscal_year_id
    where pr.company_id = p_company and pr.status = 'posted' and f.year = p_year
      and extract(quarter from pr.period) = p_quarter
    having count(*) > 0
  ) x
  order by x.side desc, x.form, (x.withholding_code = 'payroll') desc, x.withholding_code;
$$;
revoke execute on function erp.withholding_summary(uuid, int, int) from anon, public;
grant execute on function erp.withholding_summary(uuid, int, int) to authenticated;

revoke all on function erp.payslip_core(uuid, date, boolean), erp.irpf_scale(jsonb, numeric), erp.irpf_active_months(date, date, int, int, int),
  erp.irpf_quota(erp.irpf_params, erp.employees, numeric, numeric), erp.irpf_general_pct(erp.irpf_params, erp.employees, jsonb),
  erp.irpf_compute(erp.employees, date, jsonb), erp.irpf_calc(uuid, date), erp.irpf_opening_calc(uuid, int, int),
  erp.irpf_opening_suggest(uuid, int, int), erp.save_irpf_opening(jsonb), erp.save_payroll_header(uuid, text, text) from public, anon;
grant execute on function erp.payslip_core(uuid, date, boolean), erp.irpf_scale(jsonb, numeric), erp.irpf_active_months(date, date, int, int, int),
  erp.irpf_quota(erp.irpf_params, erp.employees, numeric, numeric), erp.irpf_general_pct(erp.irpf_params, erp.employees, jsonb),
  erp.irpf_compute(erp.employees, date, jsonb), erp.irpf_calc(uuid, date), erp.irpf_opening_calc(uuid, int, int),
  erp.irpf_opening_suggest(uuid, int, int), erp.save_irpf_opening(jsonb), erp.save_payroll_header(uuid, text, text) to authenticated;

-- ---------------------------------------------------------------------
-- 12) El caso «Salsas Laurisilva»: AT/EP corregido (AF-84), modelo 145 y acumulados de enero a marzo (§4.1) y la nómina
--     de ABRIL con el IRPF calculado (§4.4 y §4.5). Los peones cobran por días (30 × 43,333). Marzo no se toca.
-- ---------------------------------------------------------------------
create or replace function erp.cost_case_salsas_payroll(e uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
declare x record; v_emp uuid; o jsonb;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.payroll_runs where company_id = e and period = '2026-04-30' and status = 'posted') then return; end if;
  update erp.companies set payroll_address = 'Polígono Industrial Ficticio, nave 7 · 38000 Santa Cruz de Tenerife (ficticio)',
    payroll_ccc = '38 1234567 89 (ficticio)' where id = e;
  perform erp.save_agreement(jsonb_build_object('company_id', e, 'year', 2026, 'name', 'Convenio de práctica 2026 (ficticio)',
    'seniority_amount', 30, 'seniority_years', 3, 'extra_payments', 2, 'extra_prorated', true, 'extra_with_seniority', true,
    'overtime_price', 15,
    'groups', '[{"code": "JEFE", "name": "Jefe de planta", "name_en": "Plant manager", "ss_group": 3, "base_salary": 1700},
                {"code": "OFADM", "name": "Oficial administrativo", "name_en": "Administrative officer", "ss_group": 5, "base_salary": 1450},
                {"code": "OF1", "name": "Oficial 1.ª de fábrica", "name_en": "First-class factory worker", "ss_group": 8, "base_salary": 1400},
                {"code": "PEON", "name": "Peón", "name_en": "Labourer", "ss_group": 10, "base_salary": 1300, "salary_unit": "day"}]'::jsonb,
    'bonuses', '[{"code": "TRANSP", "name": "Plus de transporte", "name_en": "Transport allowance", "amount": 60, "contributes": true,
                  "salary_kind": "salary", "tax": "taxable", "unit": "month", "variable": false}]'::jsonb));
  for x in select * from (values
      ('Pedro', 'JEFE', 'indefinite', '2019-03-01'::date, 1.95, '[{"c": "05", "h": 160, "x": 0}]', 2, 2, 1, true, false),
      ('Lucía', 'OFADM', 'indefinite', '2022-09-01'::date, 1.50, '[{"c": "90", "h": 160, "x": 0}]', 1, 1, 0, true, false),
      ('Marta', 'OF1', 'indefinite', '2024-02-01'::date, 1.95, '[{"c": "02", "h": 160, "x": 6}]', 3, 0, 0, false, false),
      ('Jorge', 'OF1', 'indefinite', '2022-11-02'::date, 1.95, '[{"c": "03", "h": 120, "x": 0}, {"c": "04", "h": 40, "x": 0}]', 3, 1, 0, false, false),
      ('Luis',  'PEON', 'indefinite', '2025-01-07'::date, 1.95, '[{"c": "01", "h": 160, "x": 0}]', 3, 0, 0, false, false),
      ('Sara',  'PEON', 'temporary', '2026-01-01'::date, 1.95, '[{"c": "01", "h": 80, "x": 0}, {"c": "02", "h": 80, "x": 0}]', 3, 0, 0, false, true))
      v(name, grp, contract, senior, atep, hours, sit, kids, under3, kids_full, short) loop
    v_emp := erp.save_employee(jsonb_build_object('company_id', e, 'name', x.name, 'contract_type', x.contract, 'hire_date', '2026-01-01',
      'seniority_date', x.senior, 'agreement_group', x.grp, 'extra_payments', 2, 'extra_prorated', true, 'irpf_pct', 0, 'at_ep_pct', x.atep,
      'irpf_auto', true, 'family_situation', x.sit, 'descendants', x.kids, 'descendants_under3', x.under3, 'descendants_full', x.kids_full,
      'short_contract', x.short));
    insert into erp.payroll_hours (company_id, employee_id, period, center_id, normal_hours, extra_hours)
    select e, v_emp, '2026-04-30', c.id, (h->>'h')::numeric, (h->>'x')::numeric
    from jsonb_array_elements(x.hours::jsonb) h join erp.cost_centers c on c.company_id = e and c.code = h->>'c';
    -- enero a marzo: tres meses de su nómina normal (sin horas extra), con la retención calculada igual
    o := erp.irpf_opening_calc(v_emp, 2026, 3);
    insert into erp.irpf_openings (employee_id, company_id, year, months, gross, ss, irpf, irpf_pct)
    values (v_emp, e, 2026, 3, (o->>'gross')::numeric, (o->>'ss')::numeric, (o->>'irpf')::numeric, (o->>'irpf_pct')::numeric)
    on conflict (employee_id, year) do nothing;
  end loop;
  perform erp.run_payroll(jsonb_build_object('company_id', e, 'period', '2026-04-30'));
  perform erp.case_mark(e, 24);
end $$;
revoke all on function erp.cost_case_salsas_payroll(uuid) from public, anon;
grant execute on function erp.cost_case_salsas_payroll(uuid) to authenticated;

insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('salsas_laurisilva', 24, 'year', '30 de abril', '30 April', 'Nómina de abril (convenio, horas, cotización e IRPF calculado)', 'April payroll (agreement, hours, contributions and calculated IRPF)',
 '640 y 642 a 476, 4751 y 465 · 14.019,41',
 'Seis nóminas con el convenio de práctica. El IRPF sale del modelo 145 de cada uno con el procedimiento de Hacienda. Marta hace 6 horas extra: su previsión del año sube y su tipo pasa del 9,40 % al 9,60 %. Cobra 1.496,35 € netos y a la empresa le cuesta 2.364,02 €. El coste se reparte entre centros por las horas.',
 'Six payslips under the practice agreement. The IRPF comes from each employee''s form 145 with the tax agency procedure. Marta works 6 overtime hours: her yearly forecast goes up and her rate moves from 9.40 % to 9.60 %. She takes home €1,496.35 and costs the company €2,364.02. The cost is allocated to centres by hours.',
 'payroll_irpf', null)
on conflict (case_key, n) do update set phase = excluded.phase, date_label = excluded.date_label, date_label_en = excluded.date_label_en,
  title = excluded.title, title_en = excluded.title_en, entry = excluded.entry, why = excluded.why, why_en = excluded.why_en,
  screen = excluded.screen, checklist_code = excluded.checklist_code;

-- ---------------------------------------------------------------------
-- 13) Empresas sintéticas (la de la 0087, igual salvo una cosa): sus dos empleados llevan el AT/EP de 1,00 % escrito,
--     el que tenían por defecto. Así, con el nuevo valor por defecto (1,50 %), la misma semilla sigue dando la misma
--     huella publicada en docs/casos-sinteticos.md (fase 81).
-- ---------------------------------------------------------------------
create or replace function erp.synthetic_prepare(p_company uuid, p_seed int, p_profile text, p_months int)
returns jsonb language plpgsql set search_path = erp, public as $$
declare
  e uuid := p_company; n int := 0;   -- n: el contador del azar (cada número se pide una vez y en el mismo orden)
  v_tax text := case when p_profile in ('workshop', 'incidents') then 'IGIC' else 'VAT' end;
  v_gen text := case when p_profile in ('workshop', 'incidents') then 'IGIC7' else 'VAT21' end;
  v_red text := case when p_profile in ('workshop', 'incidents') then 'IGIC3' else 'VAT10' end;
  v_sale_acc text := case p_profile when 'services' then '70500001' else '70000001' end;
  v_end date := (make_date(2026, p_months, 1) + interval '1 month - 1 day')::date;
  cust uuid[] := '{}'; vend uuid[] := '{}'; v_rent uuid; v_adv uuid; v_asset_vendor uuid; v_moroso uuid;
  ev jsonb := '[]'; x jsonb; inv jsonb := '{}'; r record; c text; i int; m int; k int; q int;
  d date; d2 date; v_amt numeric; v_id uuid; v_loan uuid; v_run jsonb := '{}'; v_due numeric; v_entries int;
  v_customers text[] := array['Comercial Teide SL', 'Distribuciones Lagos SL', 'Hostelería Brisa SL', 'Construcciones Roque SL',
    'Clínica Alisio SL', 'Transportes Garajonay SL', 'Academia Faro SL', 'Agencia Marea SL'];
  v_shops text[] := array['Tienda de Ana Ficticia', 'Tienda de Luis Inventado', 'Bazar de Marta Ejemplo'];
  v_vendors text[] := case when p_profile = 'services'
    then array['Papelería Central SL', 'Suministros Digitales SL', 'Limpiezas Brillo SL', 'Formación Abierta SL']
    else array['Mayorista Insular SL', 'Recambios del Sur SL', 'Suministros Atlántico SL', 'Embalajes Costa SL'] end;
  v_exp_acc text[] := case when p_profile = 'services'
    then array['62900001', '62800001', '62200001', '62900001'] else array['60000001', '60000001', '60000001', '62800001'] end;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can generate a synthetic company'; end if;
  if exists (select 1 from erp.journal_entries j where j.company_id = e) then
    raise exception 'Generate into a new company: this one already has entries';
  end if;

  -- Preparación: ejercicio, impuestos, retenciones, cuentas y terceros (como en Configuración y Terceros)
  perform erp.create_fiscal_year(e, 2026);
  perform erp.setup_taxes(e);
  perform erp.setup_withholdings(e);
  foreach c in array array['57200001:Banco', '70000001:Ventas de mercaderías', '70500001:Prestaciones de servicios',
    '60000001:Compras de mercaderías', '62100001:Arrendamientos', '62200001:Reparaciones y conservación',
    '62300001:Servicios de profesionales', '62800001:Suministros', '62900001:Otros servicios',
    '21300001:Maquinaria', '21700001:Equipos para procesos de información'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;
  -- clientes: seis de la lista (cuáles, según la semilla); en comercio, además, tres tiendas en recargo
  n := n + 1; k := erp.syn_int(p_seed, n, 0, 7);   -- desde qué nombre de la lista se empieza
  for i in 1..6 loop
    select partner_id into v_id from erp.create_partner(e, 'customer', v_customers[1 + (i - 1 + k) % 8], erp.syn_cif('B', p_seed * 10 + i));
    cust := cust || v_id;
  end loop;
  if p_profile = 'trade' then
    for i in 1..3 loop
      select partner_id into v_id from erp.create_partner(e, 'customer', v_shops[i], erp.syn_nif(p_seed * 100 + 50 + i));
      update erp.business_partners set equivalence_surcharge = true where id = v_id;
      cust := cust || v_id;
    end loop;
  end if;
  for i in 1..4 loop
    select partner_id into v_id from erp.create_partner(e, 'vendor', v_vendors[i], erp.syn_cif('B', p_seed * 10 + 5000000 + i));
    vend := vend || v_id;
  end loop;
  select partner_id into v_rent from erp.create_partner(e, 'creditor', 'Locales Puerto SL', erp.syn_cif('B', p_seed * 10 + 7000001));
  select partner_id into v_adv  from erp.create_partner(e, 'creditor', 'Asesoría Ficticia', erp.syn_nif(p_seed * 100 + 7));
  select partner_id into v_asset_vendor from erp.create_partner(e, 'vendor',
    case when p_profile = 'services' then 'Equipos Digitales SL' else 'Maquinaria Atlántica SL' end, erp.syn_cif('B', p_seed * 10 + 8000001));
  if p_profile = 'incidents' then
    select partner_id into v_moroso from erp.create_partner(e, 'customer', 'Cliente Moroso SL', erp.syn_cif('B', p_seed * 10 + 9000001));
  end if;
  -- todos cobran y pagan a 30 días (la fecha de vencimiento de cada factura)
  update erp.business_partners set payment_days = 30 where company_id = e;
  -- plantilla: dos personas ficticias desde el 1 de enero (no en comercio: es un mayorista pequeño, sin nóminas)
  if p_profile <> 'trade' then
    n := n + 1;
    perform erp.save_employee(jsonb_build_object('company_id', e, 'name', 'Empleada Ficticia', 'hire_date', '2026-01-01',
      'monthly_salary', erp.syn_amount(p_seed, n, 1600, 2400), 'irpf_pct', 12, 'at_ep_pct', 1.00));
    n := n + 1;
    perform erp.save_employee(jsonb_build_object('company_id', e, 'name', 'Empleado Inventado', 'hire_date', '2026-01-01',
      'monthly_salary', erp.syn_amount(p_seed, n, 1400, 2000), 'irpf_pct', 8, 'at_ep_pct', 1.00));
  end if;

  -- 1. Constitución (Operaciones societarias): capital de 60.000 a 90.000
  n := n + 1;
  perform erp.equity_incorporation(jsonb_build_object('company_id', e, 'date', '2026-01-02',
    'capital', 60000 + 10000 * erp.syn_int(p_seed, n, 0, 3), 'bank_account_no', '57200001'));

  -- 2. El plan de operaciones: cada una con su fecha y su orden dentro del día (o)
  -- el préstamo, el 15 de enero, con cuotas mensuales; y la inversión del mes 1
  n := n + 1;
  ev := ev || jsonb_build_object('d', '2026-01-15', 'o', 1, 'k', 'loan', 'amount', 20000 + 5000 * erp.syn_int(p_seed, n, 0, 4));
  for m in 2..p_months loop
    ev := ev || jsonb_build_object('d', make_date(2026, m, 15), 'o', 5, 'k', 'loan_pay');
  end loop;
  n := n + 1;
  ev := ev || jsonb_build_object('d', '2026-01-20', 'o', 2, 'k', 'asset', 'pid', v_asset_vendor,
    'amount', case when p_profile = 'services' then erp.syn_amount(p_seed, n, 3000, 9000) else erp.syn_amount(p_seed, n, 15000, 40000) end);
  for m in 1..p_months loop
    -- alquiler del local (con retención del 19 %, modelo 115) y su pago, el día 1
    ev := ev || jsonb_build_object('d', make_date(2026, m, 1), 'o', 1, 'k', 'rent', 'ref', 'R' || m, 'pid', v_rent);
    ev := ev || jsonb_build_object('d', make_date(2026, m, 3), 'o', 6, 'k', 'pay', 'ref', 'R' || m);
    -- ventas: de 6 a 10 en el mes, en días crecientes; el cobro, de 5 a 28 días después (antes de vencer)
    n := n + 1;
    k := erp.syn_int(p_seed, n, 6, 10);
    for i in 1..k loop
      d := make_date(2026, m, 1) + ((i * 27) / (k + 1));
      n := n + 1; v_amt := case when p_profile = 'trade' then erp.syn_amount(p_seed, n, 400, 3500) else erp.syn_amount(p_seed, n, 600, 4500) end;
      n := n + 1;
      ev := ev || jsonb_build_object('d', d, 'o', 3, 'k', 'sale', 'ref', 'S' || m || '-' || i,
        'pid', cust[erp.syn_int(p_seed, n, 1, array_length(cust, 1))], 'amount', v_amt,
        'code', case when erp.syn_rand(p_seed, n + 1000000) < 0.85 then v_gen else v_red end);
      n := n + 1;
      d2 := d + erp.syn_int(p_seed, n, 5, 28);
      if d2 <= v_end then ev := ev || jsonb_build_object('d', d2, 'o', 4, 'k', 'collect', 'ref', 'S' || m || '-' || i); end if;
    end loop;
    -- compras y gastos: de 4 a 7 en el mes; el pago, de 10 a 29 días después
    n := n + 1;
    k := erp.syn_int(p_seed, n, 4, 7);
    for i in 1..k loop
      d := make_date(2026, m, 1) + ((i * 26) / (k + 1)) + 1;
      n := n + 1; q := erp.syn_int(p_seed, n, 1, 4);
      n := n + 1;
      ev := ev || jsonb_build_object('d', d, 'o', 2, 'k', 'purchase', 'ref', 'P' || m || '-' || i, 'pid', vend[q],
        'acc', v_exp_acc[q], 'amount', case when p_profile = 'services' then erp.syn_amount(p_seed, n, 80, 900)
                                            else erp.syn_amount(p_seed, n, 300, 2600) end, 'code', v_gen);
      n := n + 1;
      d2 := d + erp.syn_int(p_seed, n, 10, 29);
      if d2 <= v_end then ev := ev || jsonb_build_object('d', d2, 'o', 6, 'k', 'pay', 'ref', 'P' || m || '-' || i); end if;
    end loop;
    -- la asesoría del mes (profesional con IRPF, modelo 111), pagada a los 10 días
    n := n + 1;
    ev := ev || jsonb_build_object('d', make_date(2026, m, 25), 'o', 2, 'k', 'advisor', 'ref', 'A' || m, 'pid', v_adv,
      'amount', erp.syn_amount(p_seed, n, 150, 450));
    if make_date(2026, m, 25) + 10 <= v_end then
      ev := ev || jsonb_build_object('d', make_date(2026, m, 25) + 10, 'o', 6, 'k', 'pay', 'ref', 'A' || m);
    end if;
    -- nóminas: el último día del mes, con el neto pagado ese día y la Seguridad Social el último del mes siguiente
    if p_profile <> 'trade' then
      d := (make_date(2026, m, 1) + interval '1 month - 1 day')::date;
      ev := ev || jsonb_build_object('d', d, 'o', 7, 'k', 'payroll', 'm', m);
      if m > 1 then ev := ev || jsonb_build_object('d', d, 'o', 8, 'k', 'pay_ss', 'm', m - 1); end if;
    end if;
    -- fin de trimestre: amortización y liquidación; el pago de los modelos, el 20 del mes siguiente
    if m % 3 = 0 then
      d := (make_date(2026, m, 1) + interval '1 month - 1 day')::date;
      ev := ev || jsonb_build_object('d', d, 'o', 9, 'k', 'quarter', 'q', m / 3);
      if m < p_months then ev := ev || jsonb_build_object('d', d + 20, 'o', 1, 'k', 'pay_taxes', 'q', m / 3); end if;
    end if;
  end loop;
  -- incidencias sembradas (perfil «incidencias»)
  if p_profile = 'incidents' then
    ev := ev || jsonb_build_object('d', '2026-02-10', 'o', 3, 'k', 'bad_sale', 'pid', v_moroso);   -- nunca se cobra
    ev := ev || jsonb_build_object('d', make_date(2026, 5, 18), 'o', 6, 'k', 'double_pay', 'pid', v_asset_vendor);  -- la máquina, otra vez
    ev := ev || jsonb_build_object('d', v_end, 'o', 10, 'k', 'bad_draft');                  -- un borrador descuadrado
  end if;

  -- 3. El plan se guarda en orden de fecha: las tandas lo ejecutan en ese orden (los mismos asientos con los mismos números)
  insert into erp.synthetic_plan (company_id, seq, d, k, ref, data)
  select e, row_number() over (order by (v->>'d')::date, (v->>'o')::int, v->>'k', v->>'ref'), (v->>'d')::date, v->>'k', v->>'ref', v
  from jsonb_array_elements(ev) v;
  update erp.companies set synthetic_seed = p_seed, synthetic_profile = p_profile, synthetic_months = p_months where id = e;
  return jsonb_build_object('company_id', e, 'seed', p_seed, 'profile', p_profile, 'months', p_months,
    'total', (select count(*) from erp.synthetic_plan where company_id = e));
end $$;


-- Las empresas del caso que ya existen no cambian (su abril ya está contabilizado): para verlo, se crea la empresa del
-- caso otra vez (como en la 0116).
