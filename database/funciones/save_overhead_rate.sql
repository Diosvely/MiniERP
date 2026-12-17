-- =====================================================================
-- erp.save_overhead_rate · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_overhead_rate(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := (p->>'year')::int;
  v_fixed numeric := round((p->>'budget_fixed')::numeric, 2);
  v_var numeric := round((p->>'budget_variable')::numeric, 2);
  v_hours numeric := round((p->>'normal_hours')::numeric, 2);
  v_old erp.overhead_rates; r erp.overhead_rates;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null or v_year not between 2000 and 2100 then raise exception 'Choose the year of the rate'; end if;
  if v_fixed is null or v_var is null or v_fixed < 0 or v_var < 0 then raise exception 'Enter the budgeted fixed and variable overhead of the year'; end if;
  if v_hours is null or v_hours <= 0 then raise exception 'Enter the machine hours at normal capacity (more than zero)'; end if;
  select * into v_old from erp.overhead_rates where company_id = v_company and year = v_year;
  if found and (v_old.budget_fixed, v_old.budget_variable, v_old.normal_hours) is distinct from (v_fixed, v_var, v_hours)
     and exists (select 1 from erp.order_hours h where h.company_id = v_company and extract(year from h.work_date) = v_year) then
    raise exception 'The rate of % is fixed before the year starts: there are orders with hours already, so it cannot change', v_year;
  end if;
  insert into erp.overhead_rates (company_id, year, budget_fixed, budget_variable, normal_hours)
  values (v_company, v_year, v_fixed, v_var, v_hours)
  on conflict (company_id, year) do update set budget_fixed = excluded.budget_fixed, budget_variable = excluded.budget_variable,
    normal_hours = excluded.normal_hours, updated_at = now()
  returning * into r;
  return jsonb_build_object('year', r.year, 'budget_fixed', r.budget_fixed, 'budget_variable', r.budget_variable,
    'normal_hours', r.normal_hours, 'rate', r.rate, 'rate_fixed', r.rate_fixed, 'rate_variable', r.rate_variable);
end $function$
;
