-- =====================================================================
-- erp.save_irpf_opening · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0117_payroll_irpf   →   la vigente es la de 0117_payroll_irpf
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_irpf_opening(p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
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
end $function$
;
