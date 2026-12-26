-- =====================================================================
-- erp.save_in_kind_meals · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_in_kind_meals(p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v numeric := round(coalesce(nullif(p->>'meals_month', '')::numeric, 0), 2);
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register payroll in this company'; end if;
  if v < 0 then raise exception 'The value of the meals cannot be negative'; end if;
  insert into erp.in_kind_settings (company_id, meals_month, meals_taxable, meals_contributes)
  values (v_company, v, coalesce((p->>'meals_taxable')::boolean, false), coalesce((p->>'meals_contributes')::boolean, true))
  on conflict (company_id) do update set meals_month = excluded.meals_month, meals_taxable = excluded.meals_taxable, meals_contributes = excluded.meals_contributes;
end $function$
;
