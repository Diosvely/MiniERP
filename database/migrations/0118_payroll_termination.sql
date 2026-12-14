-- =====================================================================
-- 0118 · v0.79.0 · NÓMINA III: liquidación, finiquito e indemnización (ADR 0090)
-- ---------------------------------------------------------------------
-- Diseño v0.79.0 (13-12-2026), la última de la serie de nómina (0.77: cotización; 0.78: IRPF).
-- Criterios de Control (AF-88): finiquito e indemnización por separado; exenta solo la legal; el fin de contrato
-- temporal no está exento; la indemnización en la 641, visible en el zoom.
--   · erp.terminations: la baja de cada empleado (causa, vacaciones disfrutadas, improcedencia reconocida, lo pactado).
--   · erp.termination_compute / erp.termination_calc: cada paso del §2 (finiquito, vacaciones, salario regulador,
--     indemnización con sus topes, liquidación complementaria de cotización e IRPF regularizado al cese).
--   · erp.termination_compare: la misma persona con cada tipo de cese (la primera simulación de la serie).
--   · erp.post_termination: el asiento del §2.6 (640, 641 y 642 contra 476, 4751 y 465) y la baja del empleado.
--     La liquidación se guarda como una «nómina» de un solo trabajador (payroll_runs.kind = 'termination'): así la ven
--     sus pagos, el modelo 111, la comprobación de la 465 / 476 y el zoom. Se deshace con erp.cancel_payroll.
--   · erp.personnel_drilldown: la partida 6 baja también a la 641, a la liquidación y a cada concepto.
--   · AF-89: al regularizar también rige el tipo mínimo (2 % / 15 %). AF-90: −600 € con más de dos descendientes.
--   · Caso «Salsas Laurisilva»: Luis, despido objetivo el 31-05-2026 (§3). El plus de transporte pasa a extrasalarial
--     (§2.3 del diseño: no entra en el salario regulador ni en el día de vacaciones); sigue cotizando y tributando.
-- Pruebas: fase 102 (nueva) y fase 101 (AF-89 y AF-90). Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Las bajas: una por empleado (la contabilizada), con su causa y lo que la cambia
-- ---------------------------------------------------------------------
create table if not exists erp.terminations (
  id                  uuid primary key default gen_random_uuid(),
  company_id          uuid not null references erp.companies(id) on delete cascade,
  employee_id         uuid not null references erp.employees(id) on delete cascade,
  termination_date    date not null,
  cause               text not null check (cause in ('resignation', 'disciplinary', 'temporary_end', 'objective', 'unfair')),
  vacation_days_taken numeric(6,2) not null default 0 check (vacation_days_taken >= 0),
  recognized          boolean not null default false,   -- improcedencia reconocida en conciliación o sentencia (art. 7.e LIRPF)
  agreed_indemnity    numeric(15,2) check (agreed_indemnity >= 0),   -- lo pactado, si es más que la legal
  run_id              uuid references erp.payroll_runs(id) on delete set null,
  status              text not null default 'posted' check (status in ('posted', 'cancelled')),
  prev_end_date       date,                              -- la fecha de baja que tenía la ficha (para deshacer)
  detail              jsonb,                             -- el cálculo paso a paso, tal como se contabilizó
  created_at          timestamptz not null default now()
);
comment on table erp.terminations is 'Employee terminations: cause, unused holidays and the settlement (finiquito) and severance pay posted';
create unique index if not exists terminations_one_posted on erp.terminations (employee_id) where status = 'posted';
create index if not exists terminations_company on erp.terminations (company_id);
create index if not exists terminations_run on erp.terminations (run_id);
alter table erp.terminations enable row level security;
drop policy if exists read on erp.terminations;
create policy read on erp.terminations for select to authenticated using (erp.can_read(company_id));
revoke all on erp.terminations from anon, public;
grant select on erp.terminations to authenticated;

-- Una liquidación se guarda como una «nómina» de un solo trabajador (kind = 'termination'): así su asiento, sus pagos,
-- el modelo 111, las comprobaciones de la 465 / 476 y el zoom la ven como a las demás.
alter table erp.payroll_runs add column if not exists kind text not null default 'monthly';
alter table erp.payroll_runs drop constraint if exists payroll_runs_kind_check;
alter table erp.payroll_runs add constraint payroll_runs_kind_check check (kind in ('monthly', 'termination'));
drop index if exists erp.payroll_runs_one_per_month;
create unique index if not exists payroll_runs_one_per_month on erp.payroll_runs (company_id, period) where status = 'posted' and kind = 'monthly';
-- La indemnización va aparte del salario (641, no 640)
alter table erp.payslips add column if not exists indemnity numeric(15,2) not null default 0;
alter table erp.payslip_lines drop constraint if exists payslip_lines_section_check;
alter table erp.payslip_lines add constraint payslip_lines_section_check
  check (section in ('earning', 'accrual', 'extra_paid', 'indemnity', 'base', 'employee', 'irpf', 'employer'));

-- La lista de nóminas (la de la 0049) dice además qué es cada una: la del mes o una liquidación (y de quién)
create or replace view erp.v_payroll_runs with (security_invoker = true) as
select r.id, r.company_id, r.period, r.status, e.entry_no, fy.year as fiscal_year,
       ne.entry_no as net_payment_entry_no, se.entry_no as ss_payment_entry_no,
       (select count(*) from erp.payslips s where s.run_id = r.id) as employees,
       (select sum(s.salary + s.extra_accrual) from erp.payslips s where s.run_id = r.id) as gross,
       (select sum(s.ss_employer) from erp.payslips s where s.run_id = r.id) as ss_employer,
       (select sum(s.ss_employee + s.ss_employer) from erp.payslips s where s.run_id = r.id) as ss_total,
       (select sum(s.irpf) from erp.payslips s where s.run_id = r.id) as irpf,
       (select sum(s.net) from erp.payslips s where s.run_id = r.id) as net,
       (select sum(s.extra_paid) from erp.payslips s where s.run_id = r.id) as extra_paid,
       r.kind,
       (select sum(s.indemnity) from erp.payslips s where s.run_id = r.id) as indemnity,
       (select em.code || ' · ' || em.name from erp.terminations t join erp.employees em on em.id = t.employee_id where t.run_id = r.id) as termination_of,
       (select t.termination_date from erp.terminations t where t.run_id = r.id) as termination_date
from erp.payroll_runs r
join erp.journal_entries e on e.id = r.entry_id
join erp.fiscal_years fy on fy.id = e.fiscal_year_id
left join erp.journal_entries ne on ne.id = r.net_payment_entry_id
left join erp.journal_entries se on se.id = r.ss_payment_entry_id;
revoke all on erp.v_payroll_runs from anon, public;
grant select on erp.v_payroll_runs to authenticated;

-- ---------------------------------------------------------------------
-- 2) El cálculo (interna): erp.termination_compute(empleado, fecha, causa, vacaciones disfrutadas, reconocida, pactada)
--    §2.1 indemnización · §2.2 finiquito · §2.3 salario regulador · §2.4 cotización · §2.5 IRPF. Devuelve cada paso.
-- ---------------------------------------------------------------------
create or replace function erp.termination_compute(e erp.employees, p_date date, p_cause text, p_taken numeric,
                                                   p_recognized boolean default false, p_agreed numeric default null)
returns jsonb language plpgsql stable set search_path = erp, public as $$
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
  v_exempt_cause boolean; v_bonus numeric := 0;
  -- liquidación complementaria
  v_comp_base numeric; v_cee numeric := 0; v_cer numeric := 0; v_cdet jsonb := '[]';
  -- IRPF
  v_irpf_base numeric; v_quota_base numeric; v_pct numeric; v_irpf numeric;
  v_ee numeric; v_er numeric; v_gross numeric; v_net numeric;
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

  -- ---------- §2.2 · el mes del cese: los días trabajados (mes comercial de 30 días) ----------
  c := erp.payslip_core(e.id, v_period, false);
  v_days := case when p_date = v_period then 30 else least(extract(day from p_date)::int, 30) end;
  f := v_days / 30.0;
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
  else
    v_vday := e.monthly_salary / 30;
  end if;
  v_from := greatest(make_date(v_year, 1, 1), e.hire_date);
  v_dyear := p_date - v_from + 1;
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
      v_cap := case when v_pre_amt > round(24 * v_annual / 12, 2) then least(v_pre_amt, round(42 * v_annual / 12, 2)) else round(24 * v_annual / 12, 2) end;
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
  if v_exempt_cause then v_exempt := least(v_legal, 180000); end if;
  v_tax_ind := v_paid - v_exempt;
  -- lo que tributa, con la reducción del 30 % si se generó en más de dos años (art. 18.2 LIRPF)
  if v_tax_ind > 0 and v_months > 24 then v_red_ind := round(v_tax_ind * 0.30, 2); end if;
  v_ind_irpf := v_tax_ind - v_red_ind;
  if v_paid <> 0 then
    if v_legal <> 0 then
      v_lines := v_lines || jsonb_build_object('section', 'indemnity', 'concept', 'indemnity_legal', 'qty', round(v_months / 12.0, 4),
        'days_per_year', v_dpy, 'price', v_daily, 'amount', v_legal, 'salary_kind', 'non_salary', 'contributes', false,
        'tax', case when v_exempt_cause then 'exempt' else 'taxable' end, 'unit', 'unit', 'variable', false);
    end if;
    if v_excess <> 0 then
      v_lines := v_lines || jsonb_build_object('section', 'indemnity', 'concept', 'indemnity_excess', 'amount', v_excess,
        'salary_kind', 'non_salary', 'contributes', true, 'tax', 'taxable', 'unit', 'unit', 'variable', false);
    end if;
  end if;

  -- ---------- §2.4 · liquidación complementaria: las vacaciones (y el exceso de indemnización) con los mismos tipos ----------
  v_comp_base := v_vac + v_excess;
  if v_comp_base <> 0 then
    v_lines := v_lines || jsonb_build_object('section', 'base', 'concept', 'comp_base', 'amount', v_comp_base);
    for r in select * from erp.ss_rates s where s.year = v_year and s.concept not like 'overtime%' and s.concept not like 'solidarity%'
             and s.concept <> case e.contract_type when 'indefinite' then 'unemployment_temporary' else 'unemployment_indefinite' end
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
end $$;

-- erp.termination_calc(p): el cálculo paso a paso, sin contabilizar (para enseñarlo)
--   p: { employee_id, date, cause, vacation_days_taken, recognized, agreed_indemnity }
create or replace function erp.termination_calc(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = erp, public as $$
declare e erp.employees;
begin
  select * into e from erp.employees where id = (p->>'employee_id')::uuid;
  if e.id is null or not erp.can_read(e.company_id) then raise exception 'Employee not found'; end if;
  return erp.termination_compute(e, (p->>'date')::date, p->>'cause', coalesce((p->>'vacation_days_taken')::numeric, 0),
                                 coalesce((p->>'recognized')::boolean, false), nullif(p->>'agreed_indemnity', '')::numeric);
end $$;

-- erp.termination_compare(empleado, fecha, vacaciones disfrutadas): la misma persona con cada tipo de cese
--   (la primera simulación de la serie): cuánto cobraría, qué tributa y qué cotiza
create or replace function erp.termination_compare(p_employee uuid, p_date date, p_taken numeric default 0)
returns jsonb language plpgsql stable security definer set search_path = erp, public as $$
declare e erp.employees; v_out jsonb := '[]'; k text; x jsonb;
begin
  select * into e from erp.employees where id = p_employee;
  if e.id is null or not erp.can_read(e.company_id) then raise exception 'Employee not found'; end if;
  foreach k in array array['resignation', 'temporary_end', 'objective', 'unfair'] loop
    x := erp.termination_compute(e, p_date, k, coalesce(p_taken, 0), k = 'unfair', null);
    v_out := v_out || jsonb_build_object('cause', k, 'settlement', x->>'gross', 'indemnity', x->'indemnity'->'paid',
      'finiquito', (x->>'gross')::numeric - (x->'indemnity'->>'paid')::numeric,
      'exempt', x->'indemnity'->'exempt', 'taxable', x->'indemnity'->'taxable', 'no_contribution', x->'indemnity'->'no_contribution',
      'days_per_year', x->'indemnity'->'days_per_year', 'capped', x->'indemnity'->'capped',
      'ss_employee', x->'ss_employee', 'irpf', x->'irpf', 'net', x->'net', 'cost', x->'cost',
      'hypothetical', k = 'temporary_end' and e.contract_type <> 'temporary');
  end loop;
  return jsonb_build_object('employee_id', e.id, 'code', e.code, 'name', e.name, 'date', p_date, 'taken', coalesce(p_taken, 0),
                            'contract_type', e.contract_type, 'causes', v_out);
end $$;

-- ---------------------------------------------------------------------
-- 3) Contabilizar la liquidación (§2.6) y dar de baja (§2.7)
--    debe 640 (salario y vacaciones) · 641 (indemnización) · 642 (SS de la empresa, con la complementaria)
--    haber 476 · 4751 · 465 (como la nómina: las pagas pendientes salen de la 465)
-- ---------------------------------------------------------------------
create or replace function erp.post_termination(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare
  e erp.employees; c jsonb; v_date date := (p->>'date')::date; v_period date; v_entry uuid; v_run uuid; v_id uuid; v_no int;
  a640 uuid; a641 uuid; a642 uuid; a476 uuid; a4751 uuid; a465 uuid; x record;
begin
  select * into e from erp.employees where id = (p->>'employee_id')::uuid;
  if e.id is null or not erp.can_write(e.company_id) then raise exception 'No permission to register payroll in this company'; end if;
  if v_date is null then raise exception 'The termination date is required'; end if;
  v_period := (date_trunc('month', v_date) + interval '1 month - 1 day')::date;
  if exists (select 1 from erp.terminations t where t.employee_id = e.id and t.status = 'posted') then
    raise exception 'This employee already has a posted termination: undo it first';
  end if;
  if p->>'cause' = 'temporary_end' and e.contract_type <> 'temporary' then
    raise exception 'The end of a temporary contract needs a temporary contract';
  end if;
  if exists (select 1 from erp.payroll_runs r where r.company_id = e.company_id and r.status = 'posted' and r.kind = 'monthly' and r.period >= v_period) then
    raise exception 'The payroll of % or a later one is already posted: the settlement includes the month, undo it first', to_char(v_period, 'MM/YYYY');
  end if;
  c := erp.termination_compute(e, v_date, p->>'cause', coalesce((p->>'vacation_days_taken')::numeric, 0),
                               coalesce((p->>'recognized')::boolean, false), nullif(p->>'agreed_indemnity', '')::numeric);

  a640 := erp.adjust_account(e.company_id, '640', 'Sueldos y salarios');
  a641 := erp.adjust_account(e.company_id, '641', 'Indemnizaciones');
  a642 := erp.adjust_account(e.company_id, '642', 'Seguridad Social a cargo de la empresa');
  a476 := erp.adjust_account(e.company_id, '476', 'Organismos de la Seguridad Social, acreedores');
  a4751 := erp.adjust_account(e.company_id, '4751', 'Hacienda Pública, acreedora por retenciones practicadas');
  a465 := erp.adjust_account(e.company_id, '465', 'Remuneraciones pendientes de pago');
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e.company_id, erp.adjust_fiscal_year(e.company_id, v_date), v_date, 'Liquidación y finiquito de ' || e.code || ' · ' || e.name)
  returning id into v_entry;
  insert into erp.payroll_runs (company_id, period, entry_id, kind) values (e.company_id, v_period, v_entry, 'termination') returning id into v_run;
  insert into erp.payslips (run_id, employee_id, company_id, salary, extra_accrual, extra_paid, indemnity, ss_base, ss_employee, ss_employer,
                            ss_detail, irpf_pct, irpf, net, warnings, cc_base, cp_base, overtime, employer_cost,
                            irpf_base, irpf_auto, irpf_quota, irpf_detail)
  values (v_run, e.id, e.company_id, (c->'month'->>'salary')::numeric + (c->'holidays'->>'amount')::numeric, (c->'extras'->>'this_month')::numeric,
          (c->'extras'->>'pending')::numeric, (c->'indemnity'->>'paid')::numeric, (c->'month'->>'cc_base')::numeric,
          (c->>'ss_employee')::numeric, (c->>'ss_employer')::numeric, c->'ss_detail', (c->>'irpf_pct')::numeric, (c->>'irpf')::numeric,
          (c->>'net')::numeric, c->'warnings', (c->'month'->>'cc_base')::numeric, (c->'month'->>'cp_base')::numeric,
          (c->'month'->>'overtime')::numeric, (c->>'cost')::numeric, (c->>'irpf_base')::numeric, (c->>'irpf_auto')::boolean,
          (c->>'irpf_quota')::numeric, c->'irpf_detail');
  insert into erp.payslip_lines (run_id, employee_id, company_id, line_no, section, concept, name, name_en, qty, price, base, pct, amount,
                                 salary_kind, contributes, tax, unit, variable)
  select v_run, e.id, e.company_id, o, l->>'section', coalesce(l->>'code', l->>'concept'), l->>'name', l->>'name_en',
         (l->>'qty')::numeric, (l->>'price')::numeric, (l->>'base')::numeric, (l->>'pct')::numeric, (l->>'amount')::numeric,
         l->>'salary_kind', (l->>'contributes')::boolean, l->>'tax', l->>'unit', (l->>'variable')::boolean
  from jsonb_array_elements(c->'lines') with ordinality x(l, o);
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
  select v_entry, e.company_id, row_number() over (order by y.k), y.acc, y.d, y.h, e.code || ' · ' || e.name || ' · ' || y.txt
  from (values
    (1, a640, (c->'month'->>'salary')::numeric, 0::numeric, 'salario del mes del cese'),
    (2, a640, (c->'holidays'->>'amount')::numeric, 0::numeric, 'vacaciones no disfrutadas'),
    (3, a640, (c->'extras'->>'this_month')::numeric, 0::numeric, 'paga extra devengada'),
    (4, a641, (c->'indemnity'->>'paid')::numeric, 0::numeric, 'indemnización'),
    (5, a465, (c->'extras'->>'pending')::numeric, 0::numeric, 'pagas extra pendientes que se pagan'),
    (6, a642, (c->>'ss_employer')::numeric, 0::numeric, 'Seguridad Social a cargo de la empresa (con la liquidación complementaria)'),
    (7, a476, 0::numeric, (c->>'ss_employer')::numeric + (c->>'ss_employee')::numeric, 'cuotas de la Seguridad Social'),
    (8, a4751, 0::numeric, (c->>'irpf')::numeric, 'retención del IRPF'),
    (9, a465, 0::numeric, (c->>'net')::numeric, 'líquido del finiquito'),
    (10, a465, 0::numeric, (c->'extras'->>'this_month')::numeric, 'paga extra devengada')) as y(k, acc, d, h, txt)
  where y.d <> 0 or y.h <> 0;
  v_no := erp.adjust_finish(v_entry);
  insert into erp.terminations (company_id, employee_id, termination_date, cause, vacation_days_taken, recognized, agreed_indemnity,
                                run_id, status, prev_end_date, detail)
  values (e.company_id, e.id, v_date, p->>'cause', coalesce((p->>'vacation_days_taken')::numeric, 0), coalesce((p->>'recognized')::boolean, false),
          nullif(p->>'agreed_indemnity', '')::numeric, v_run, 'posted', e.end_date, c)
  returning id into v_id;
  update erp.employees set end_date = v_date where id = e.id;   -- §2.7: de baja; no entra en las nóminas siguientes
  return jsonb_build_object('termination_id', v_id, 'run_id', v_run, 'entry_no', v_no, 'net', c->'net', 'gross', c->'gross');
end $$;

-- ---------------------------------------------------------------------
-- 4) Deshacer: la de la 0049, que ahora distingue la liquidación (y devuelve el alta al empleado)
-- ---------------------------------------------------------------------
create or replace function erp.cancel_payroll(p_run uuid, p_date date default null)
returns integer language plpgsql security definer set search_path = erp, public as $$
declare r erp.payroll_runs; v_no int; t erp.terminations;
begin
  select * into r from erp.payroll_runs where id = p_run;
  if not found then raise exception 'Payroll not found'; end if;
  if not erp.can_write(r.company_id) then raise exception 'No permission to register payroll in this company'; end if;
  if r.status <> 'posted' then raise exception 'This payroll is already cancelled'; end if;
  if r.ss_payment_entry_id is not null then
    v_no := erp.adjust_reverse(r.ss_payment_entry_id, p_date, 'Pago de seguros sociales deshecho');
    update erp.payroll_runs set ss_payment_entry_id = null where id = r.id;
  elsif r.net_payment_entry_id is not null then
    v_no := erp.adjust_reverse(r.net_payment_entry_id, p_date, 'Pago de la nómina deshecho');
    update erp.payroll_runs set net_payment_entry_id = null where id = r.id;
  elsif r.kind = 'termination' then
    if exists (select 1 from erp.payroll_runs x where x.company_id = r.company_id and x.status = 'posted'
               and ((x.kind = 'monthly' and x.period >= r.period) or (x.kind = 'termination' and x.period > r.period))) then
      raise exception 'Undo the later payrolls first';
    end if;
    select * into t from erp.terminations where run_id = r.id and status = 'posted';
    v_no := erp.adjust_reverse(r.entry_id, coalesce(p_date, t.termination_date, r.period), 'Liquidación anulada');
    update erp.payroll_runs set status = 'cancelled', cancel_entry_id = (select reversed_by from erp.journal_entries where id = r.entry_id)
    where id = r.id;
    if t.id is not null then
      update erp.terminations set status = 'cancelled' where id = t.id;
      update erp.employees set end_date = t.prev_end_date where id = t.employee_id;
    end if;
  else
    if exists (select 1 from erp.payroll_runs x where x.company_id = r.company_id and x.period > r.period and x.status = 'posted') then
      raise exception 'Only the last payroll can be cancelled';
    end if;
    v_no := erp.adjust_reverse(r.entry_id, coalesce(p_date, r.period), 'Nómina anulada');
    update erp.payroll_runs set status = 'cancelled', cancel_entry_id = (select reversed_by from erp.journal_entries where id = r.entry_id)
    where id = r.id;
  end if;
  return v_no;
end $$;

-- El coste de cada trabajador por centro (la de la 0116, con la indemnización)
create or replace function erp.payroll_center_split(p_run uuid)
returns table (employee_id uuid, center_id uuid, center_code text, hours numeric, amount numeric)
language sql stable security definer set search_path = erp, public as $$
  with r as (select * from erp.payroll_runs where id = p_run and erp.can_read(company_id)),
  s as (select ps.employee_id, ps.salary + ps.extra_accrual + ps.indemnity + ps.ss_employer as cost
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
-- 5) Las que miran «la nómina del mes»: solo las mensuales (la liquidación va aparte)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION erp.save_payroll_hours(p jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_period date; x jsonb; v_center uuid; n int := 0;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payroll in this company'; end if;
  if (p->>'period') is null then raise exception 'The month is required'; end if;
  v_period := (date_trunc('month', (p->>'period')::date) + interval '1 month - 1 day')::date;
  if exists (select 1 from erp.payroll_runs r where r.company_id = v_company and r.period = v_period and r.status = 'posted' and r.kind = 'monthly') then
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
             and (m.end_date is null or m.end_date >= v_p.starting_date))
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

CREATE OR REPLACE FUNCTION erp.cash_forecast_rows(p_company uuid, p_date date, p_mode text)
 RETURNS TABLE(line text, flow_date date, amount numeric, estimated boolean, doc_id uuid, doc text, partner text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
#variable_conflict use_column
declare
  v_date  date := coalesce(p_date, current_date);
  v_ws    date := date_trunc('week', coalesce(p_date, current_date))::date;   -- el lunes de la semana (H5)
  v_end   date;
  v_bal   numeric;
  v_run   record;
  v_net   numeric; v_ss numeric; v_irpf numeric; v_old numeric; v_new numeric; v_pref text; v_line text;
  m       date;
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed'; end if;
  if p_mode not in ('due', 'delay') then raise exception 'Invalid forecast mode: %', p_mode; end if;
  v_end := v_ws + 13 * 7 - 1;

  -- Saldo inicial: las fichas de caja y banco abiertas · crédito: descubiertos y lo que queda de las pólizas
  return query
  select 'opening'::text, null::date, coalesce(sum(erp.cash_balance(ca.gl_account_id, v_date)), 0), false, null::uuid, null::text, null::text
  from erp.cash_accounts ca where ca.company_id = p_company and ca.active and ca.kind in ('cash', 'bank');
  return query
  select 'credit'::text, null::date, coalesce(sum(case when ca.kind = 'bank' then ca.limit_amount
                                           else greatest(0, ca.limit_amount + erp.cash_balance(ca.gl_account_id, v_date)) end), 0),
         false, null::uuid, null::text, null::text
  from erp.cash_accounts ca where ca.company_id = p_company and ca.active and ca.kind in ('bank', 'credit_line');

  -- Cobros y pagos de las partidas abiertas (H1, H2)
  return query
  select case when o.invoice_type = 'sale' and o.due_date < v_date then 'overdue_collections'
              when o.invoice_type = 'sale' then 'collections' else 'payments' end,
         case when o.invoice_type = 'sale' and o.due_date < v_date then o.due_date
              when o.invoice_type = 'sale' and p_mode = 'delay' then o.due_date + erp.partner_payment_delay(o.partner_id)
              when o.invoice_type = 'sale' then o.due_date
              else greatest(o.due_date, v_date) end,
         (case when o.invoice_type = 'sale' then o.pending else -o.pending end)::numeric,
         false, o.invoice_id, coalesce(o.external_document_no, o.invoice_no), o.partner_name
  from erp.open_items(p_company, v_date) o
  where abs(o.pending) > 0.005;

  -- 0106 · los efectos vivos (D8): a cobrar, en su vencimiento (los impagados, como cobros vencidos, con los gastos
  -- repercutidos); a pagar, en su vencimiento. El banco cobra la remesa al vencimiento: no cambia la fecha.
  return query
  select case when b.direction = 'receivable' and (b.status = 'unpaid' or b.due_date < v_date) then 'overdue_collections'
              when b.direction = 'receivable' then 'collections' else 'payments' end,
         case when b.direction = 'payable' then greatest(b.due_date, v_date) else b.due_date end,
         (case when b.direction = 'receivable' then b.amount + b.expenses else -b.amount end)::numeric,
         false, b.id, erp.bill_label(b.instrument, b.bill_no), bp.name
  from erp.bills b join erp.business_partners bp on bp.id = b.partner_id
  where b.company_id = p_company and b.status in ('portfolio', 'collection', 'unpaid') and b.issue_date <= v_date;

  -- Cuotas de préstamos y leasing
  return query
  select 'loans'::text, s.due_date, -s.payment::numeric, false, l.id, coalesce(l.description, l.kind) || ' · ' || s.n, null::text
  from erp.loan_schedule s join erp.loans l on l.id = s.loan_id
  where s.company_id = p_company and s.due_date between v_date and v_end;

  -- IVA/IGIC liquidado sin pagar (4750) y retenciones (4751): lo del trimestre anterior, en su plazo (vencido: ya);
  -- lo del trimestre en curso, en el suyo
  for v_pref, v_line in select * from (values ('4750', 'tax'), ('4751', 'withholdings')) x loop
    select * into v_old, v_new from erp.forecast_split(p_company, v_pref, v_date, date_trunc('quarter', v_date)::date);
    if v_old > 0.005 then
      return query select v_line, greatest(v_date, erp.quarter_tax_deadline((date_trunc('quarter', v_date) - interval '1 day')::date)),
                          -v_old, false, null::uuid, v_pref, null::text;
    end if;
    if v_new > 0.005 then
      return query select v_line, erp.quarter_tax_deadline(v_date), -v_new, false, null::uuid, v_pref, null::text;
    end if;
  end loop;
  -- H6 · el IVA/IGIC del trimestre en curso, estimado: 477 − 472 a la fecha (a devolver no cuenta)
  select coalesce(sum(jl.credit - jl.debit), 0) into v_bal
  from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  join erp.fiscal_years fy on fy.id = e.fiscal_year_id
  where g.company_id = p_company and (g.account_no like '477%' or g.account_no like '472%') and e.status = 'posted'
    and e.posting_date <= v_date and v_date between fy.starting_date and fy.ending_date;
  if v_bal > 0.005 then
    return query select 'tax'::text, erp.quarter_tax_deadline(v_date), -v_bal, true, null::uuid, '477 − 472'::text, null::text;
  end if;

  -- Seguridad Social (476): lo de antes de este mes, a fin de mes; lo de este mes, a fin del siguiente ·
  -- sueldos pendientes (465): ya
  select * into v_old, v_new from erp.forecast_split(p_company, '476', v_date, date_trunc('month', v_date)::date);
  if v_old > 0.005 then
    return query select 'social_security'::text, (date_trunc('month', v_date) + interval '1 month - 1 day')::date,
                        -v_old, false, null::uuid, '476'::text, null::text;
  end if;
  if v_new > 0.005 then
    return query select 'social_security'::text, (date_trunc('month', v_date) + interval '2 months - 1 day')::date,
                        -v_new, false, null::uuid, '476'::text, null::text;
  end if;
  select coalesce(sum(jl.credit - jl.debit), 0) into v_bal
  from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  join erp.fiscal_years fy on fy.id = e.fiscal_year_id
  where g.company_id = p_company and g.account_no like '465%' and e.status = 'posted' and e.posting_date <= v_date
    and v_date between fy.starting_date and fy.ending_date;
  if v_bal > 0.005 then
    return query select 'payroll'::text, v_date, -v_bal, false, null::uuid, '465'::text, null::text;
  end if;

  -- H3 · las nóminas de los meses que vienen, repitiendo la última (neto a fin de mes, Seguridad Social al mes
  -- siguiente, IRPF en el plazo de su trimestre)
  select r.* into v_run from erp.payroll_runs r
  where r.company_id = p_company and r.status = 'posted' and r.kind = 'monthly' and r.period <= v_end order by r.period desc limit 1;
  if found then
    select coalesce(sum(jl.credit - jl.debit) filter (where g.account_no like '465%'), 0),
           coalesce(sum(jl.credit - jl.debit) filter (where g.account_no like '476%'), 0),
           coalesce(sum(jl.credit - jl.debit) filter (where g.account_no like '4751%'), 0)
      into v_net, v_ss, v_irpf
    from erp.journal_lines jl join erp.gl_accounts g on g.id = jl.gl_account_id where jl.entry_id = v_run.entry_id;
    m := (date_trunc('month', v_run.period) + interval '2 months - 1 day')::date;   -- el fin del mes siguiente
    while m <= v_end loop
      if m >= v_date and v_net > 0 then return query select 'payroll'::text, m, -v_net, true, null::uuid, to_char(m, 'MM/YYYY'), null::text; end if;
      if (date_trunc('month', m) + interval '2 months - 1 day')::date between v_date and v_end and v_ss > 0 then
        return query select 'social_security'::text, (date_trunc('month', m) + interval '2 months - 1 day')::date, -v_ss, true, null::uuid,
                                       to_char(m, 'MM/YYYY'), null::text;
      end if;
      if erp.quarter_tax_deadline(m) between v_date and v_end and v_irpf > 0 then
        return query select 'withholdings'::text, erp.quarter_tax_deadline(m), -v_irpf, true, null::uuid, to_char(m, 'MM/YYYY'), null::text;
      end if;
      m := (date_trunc('month', m) + interval '2 months - 1 day')::date;
    end loop;
  end if;

  -- Impuesto sobre Sociedades (4752): el 25 de julio (ejercicio natural)
  select coalesce(sum(jl.credit - jl.debit), 0) into v_bal
  from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  where g.company_id = p_company and g.account_no like '4752%' and e.status = 'posted' and e.posting_date <= v_date;
  if v_bal > 0.005 then
    return query select 'corporate_tax'::text,
      case when v_date <= make_date(extract(year from v_date)::int, 7, 25) then make_date(extract(year from v_date)::int, 7, 25)
           else make_date(extract(year from v_date)::int + 1, 7, 25) end, -v_bal, false, null::uuid, '4752'::text, null::text;
  end if;

  -- H4 · partidas manuales, con su repetición
  return query
  select 'manual'::text, d::date, i.amount::numeric, false, i.id, i.description, null::text
  from erp.cash_forecast_items i
  cross join lateral generate_series(i.item_date,
           case i.repeat when 'none' then i.item_date else least(coalesce(i.repeat_until, v_end), v_end) end,
           case i.repeat when 'weekly' then interval '1 week' else interval '1 month' end) d
  where i.company_id = p_company and d::date between v_date and v_end;

  return;
end $function$
;

-- ---------------------------------------------------------------------
-- 6) Zoom en gastos de personal (la de la 0116): la partida 6 baja también a la 641, a la liquidación y a sus conceptos
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION erp.personnel_drilldown(p_company uuid, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
             'gross', s.salary + s.extra_accrual + s.indemnity, 'indemnity', s.indemnity, 'ss_employer', s.ss_employer, 'ss_employee', s.ss_employee, 'irpf', s.irpf, 'net', s.net,
             'cost', s.salary + s.extra_accrual + s.indemnity + s.ss_employer, 'cc_base', s.cc_base, 'cp_base', s.cp_base,
             'lines', coalesce((select jsonb_agg(jsonb_build_object('section', pl.section, 'concept', pl.concept, 'name', pl.name, 'name_en', pl.name_en,
                         'qty', pl.qty, 'price', pl.price, 'base', pl.base, 'pct', pl.pct, 'amount', pl.amount, 'tax', pl.tax, 'contributes', pl.contributes) order by pl.line_no)
                       from erp.payslip_lines pl where pl.run_id = s.run_id and pl.employee_id = s.employee_id), '[]'),
             'earnings_total', coalesce((select sum(pl.amount) from erp.payslip_lines pl where pl.run_id = s.run_id and pl.employee_id = s.employee_id
                                         and pl.section in ('earning', 'accrual', 'indemnity')), 0),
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
           coalesce(sum(s.salary + s.extra_accrual + s.indemnity + s.ss_employer), 0)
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
      'kind', r.kind, 'termination', (select jsonb_build_object('id', t.id, 'date', t.termination_date, 'cause', t.cause) from erp.terminations t where t.run_id = r.id),
      'payslips', v_slips, 'total', v_slip_total, 'diff', v_run_amount - v_slip_total,
      'centers', v_centers, 'centers_total', v_cent_total, 'centers_diff', v_slip_total - v_cent_total);
  end loop;

  return jsonb_build_object('company_id', p_company, 'from', p_from, 'to', p_to,
    'pyg', jsonb_build_object('amount', v_pyg),
    'accounts', jsonb_build_object('items', v_accounts, 'total', v_acc_total, 'diff', v_pyg - v_acc_total),
    'entries', jsonb_build_object('items', v_entries, 'total', v_ent_total, 'diff', v_acc_total - v_ent_total),
    'runs', v_runs);
end $function$
;

-- ---------------------------------------------------------------------
-- 7) Control sobre la v0.78.0 (las cifras del caso no cambian)
--    AF-90 · erp.irpf_quota (la de la 0117): con más de dos descendientes, la base para calcular el tipo baja 600 €
--    AF-89 · erp.irpf_compute (la de la 0117): al regularizar, el tipo mínimo como en el primer cálculo
-- ---------------------------------------------------------------------
create or replace function erp.irpf_quota(pr erp.irpf_params, e erp.employees, p_retrib numeric, p_ss numeric)
returns jsonb language plpgsql immutable set search_path = erp, public as $$
declare
  v_kids int := least(e.descendants, 2);
  v_excl numeric; v_net numeric; v_red numeric := 0; v_base numeric; t jsonb;
  v_desc numeric := 0; v_u3 numeric; v_asc numeric; v_dis numeric; v_min numeric; i int;
  v_sb numeric; v_sm numeric; v_qs numeric; v_l43 numeric; v_quota numeric;
  v_large numeric := case when e.descendants > 2 then 600 else 0 end;   -- v0.79.0 · AF-90: más de dos descendientes (art. 83.3 RIRPF)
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
  v_base := greatest(v_net - pr.other_expenses - v_red - v_large, 0);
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
  return jsonb_build_object('retrib', p_retrib, 'ss', p_ss, 'net_income', v_net, 'reduction', v_red, 'other_expenses', pr.other_expenses, 'large_family', v_large,
    'base', v_base, 'min', jsonb_build_object('personal', pr.personal_min, 'descendants', v_desc, 'under3', v_u3, 'ascendants', v_asc,
    'disability', v_dis, 'total', v_min), 'scale_base', v_sb, 'scale_min', v_sm, 'quota_scale', v_qs, 'exclusion_limit', v_excl,
    'below_limit', p_retrib <= v_excl, 'limit43', v_l43, 'limit43_applies', v_l43 is not null and v_l43 < v_qs and p_retrib > v_excl,
    'quota', v_quota);
end $$;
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
    v_pct := greatest(v_pct, 0);   -- art. 87: lo retenido no se devuelve
    -- v0.79.0 · AF-89: al regularizar también rige el tipo mínimo (art. 86.2 RIRPF), como en el primer cálculo
    --   (irpf_general_pct): solo si las retribuciones pasan del límite excluyente (AF-91 no se toca)
    if not (q->>'below_limit')::boolean then
      v_pct := greatest(v_pct, case when e.special_relation then pr.min_pct_special when e.short_contract then pr.min_pct_short else 0 end);
    end if;
    v_pct := least(v_pct, pr.max_pct); v_mode := 'regularized';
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

-- ---------------------------------------------------------------------
-- 8) La nómina del mes (la de la 0117): una por mes entre las mensuales, y sin quien ya tiene su liquidación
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
end $$;

revoke all on function erp.termination_compute(erp.employees, date, text, numeric, boolean, numeric), erp.termination_calc(jsonb),
  erp.termination_compare(uuid, date, numeric), erp.post_termination(jsonb) from public, anon;
grant execute on function erp.termination_compute(erp.employees, date, text, numeric, boolean, numeric), erp.termination_calc(jsonb),
  erp.termination_compare(uuid, date, numeric), erp.post_termination(jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 9) El caso «Salsas Laurisilva» (la de la 0117): Luis con su antigüedad del 01-03-2024 (sin trienios: abril no cambia),
--    el plus de transporte extrasalarial y, tras abril, su liquidación de mayo (§3). Las nóminas de mayo de los demás
--    no forman parte del caso.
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
                  "salary_kind": "non_salary", "tax": "taxable", "unit": "month", "variable": false}]'::jsonb));
  for x in select * from (values
      ('Pedro', 'JEFE', 'indefinite', '2019-03-01'::date, 1.95, '[{"c": "05", "h": 160, "x": 0}]', 2, 2, 1, true, false),
      ('Lucía', 'OFADM', 'indefinite', '2022-09-01'::date, 1.50, '[{"c": "90", "h": 160, "x": 0}]', 1, 1, 0, true, false),
      ('Marta', 'OF1', 'indefinite', '2024-02-01'::date, 1.95, '[{"c": "02", "h": 160, "x": 6}]', 3, 0, 0, false, false),
      ('Jorge', 'OF1', 'indefinite', '2022-11-02'::date, 1.95, '[{"c": "03", "h": 120, "x": 0}, {"c": "04", "h": 40, "x": 0}]', 3, 1, 0, false, false),
      ('Luis',  'PEON', 'indefinite', '2024-03-01'::date, 1.95, '[{"c": "01", "h": 160, "x": 0}]', 3, 0, 0, false, false),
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
  -- v0.79.0 · 25. Luis: despido objetivo por causas económicas el 31-05-2026, sin vacaciones disfrutadas (§3 del diseño)
  perform erp.post_termination(jsonb_build_object('employee_id', (select id from erp.employees where company_id = e and name = 'Luis'),
    'date', '2026-05-31', 'cause', 'objective', 'vacation_days_taken', 0));
  perform erp.case_mark(e, 25);
end $$;
revoke all on function erp.cost_case_salsas_payroll(uuid) from public, anon;
grant execute on function erp.cost_case_salsas_payroll(uuid) to authenticated;

insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('salsas_laurisilva', 25, 'year', '31 de mayo', '31 May', 'Baja de Luis: despido objetivo, finiquito e indemnización', 'Luis leaves: objective dismissal, settlement and severance pay',
 '640, 641 y 642 a 476 y 465 · 5.047,60',
 'Despido objetivo por causas económicas: 20 días por año. El finiquito (salario de mayo y 12,41 días de vacaciones) tributa y cotiza; la indemnización legal, 2.243,84 €, va a la 641 y no paga IRPF ni Seguridad Social. Luis ya no llega al mínimo para retener: en mayo se le retiene 0, pero lo de enero a abril no se devuelve en la nómina (se recupera en la renta). Cobra 4.220,82 €.',
 'Objective dismissal for economic reasons: 20 days per year. The settlement (May salary and 12.41 days of holidays) is taxed and contributes; the legal severance pay, €2,243.84, goes to account 641 and pays neither IRPF nor Social Security. Luis no longer reaches the withholding threshold: May withholds 0, but January to April is not refunded in the payslip (it comes back in the tax return). He receives €4,220.82.',
 'payroll_termination', null)
on conflict (case_key, n) do update set phase = excluded.phase, date_label = excluded.date_label, date_label_en = excluded.date_label_en,
  title = excluded.title, title_en = excluded.title_en, entry = excluded.entry, why = excluded.why, why_en = excluded.why_en,
  screen = excluded.screen, checklist_code = excluded.checklist_code;

-- Las empresas del caso que ya existen no cambian (su abril ya está contabilizado): para ver la baja de Luis, se crea la
-- empresa del caso otra vez (como en la 0116 y la 0117).
