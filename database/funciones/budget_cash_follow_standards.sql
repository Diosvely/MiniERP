-- =====================================================================
-- erp.budget_cash_follow_standards · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0124_master_budget   →   la vigente es la de 0124_master_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_cash_follow_standards()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := coalesce(new.company_id, old.company_id); v_year int := coalesce(new.year, old.year); v_id uuid;
begin
  if coalesce(current_setting('erp.deleting_company', true), 'off') = 'on' then return null; end if;
  for v_id in select id from erp.budgets where company_id = v_company and year = v_year and status = 'approved' loop
    perform erp.budget_cash_build(v_id);
  end loop;
  return null;
end $function$
;
