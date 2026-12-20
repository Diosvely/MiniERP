-- =====================================================================
-- erp.budget_cash_at · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0124_master_budget   →   la vigente es la de 0124_master_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_cash_at(p_budget uuid, p_date date)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce(b.cash_opening, 0) + coalesce((select sum(case when l.kind = 'collection' then l.amount else -l.amount end)
           from erp.budget_cash_lines l where l.budget_id = b.id and l.cash_date >= b.cash_opening_date and l.cash_date <= p_date), 0)
  from erp.budgets b where b.id = p_budget;
$function$
;
