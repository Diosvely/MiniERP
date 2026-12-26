-- =====================================================================
-- erp.hotel_payroll_case · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_payroll_case(p_company uuid, p_months integer DEFAULT 3)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
end $function$
;
