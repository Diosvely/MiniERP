-- =====================================================================
-- erp.termination_compute · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0118_payroll_termination 0119_labour_variance 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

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
