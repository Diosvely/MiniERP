-- =====================================================================
-- erp.post_termination · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0118_payroll_termination 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.post_termination(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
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
          case when p->>'cause' in ('unfair', 'objective') then nullif(p->>'agreed_indemnity', '')::numeric end,   -- AF-96
          v_run, 'posted', e.end_date, c)
  returning id into v_id;
  update erp.employees set end_date = v_date where id = e.id;   -- §2.7: de baja; no entra en las nóminas siguientes
  return jsonb_build_object('termination_id', v_id, 'run_id', v_run, 'entry_no', v_no, 'net', c->'net', 'gross', c->'gross');
end $function$
;
