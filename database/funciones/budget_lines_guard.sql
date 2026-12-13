-- =====================================================================
-- erp.budget_lines_guard · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0115_budget   →   la vigente es la de 0115_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_lines_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_status text;
begin
  if coalesce(current_setting('erp.deleting_company', true), 'off') = 'on' then return coalesce(new, old); end if;
  select status into v_status from erp.budgets where id = coalesce(new.budget_id, old.budget_id);
  if v_status = 'approved' then raise exception 'This budget is approved: return it to draft to change it'; end if;
  return coalesce(new, old);
end $function$
;
