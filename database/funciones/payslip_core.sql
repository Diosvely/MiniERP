-- =====================================================================
-- erp.payslip_core · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0117_payroll_irpf 0139_workforce_capacity 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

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
