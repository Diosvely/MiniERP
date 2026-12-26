-- =====================================================================
-- erp.irpf_compute · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0117_payroll_irpf 0118_payroll_termination 0139_workforce_capacity 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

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
