-- =====================================================================
-- erp.expense_behaviour_apply · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0114_contribution_margin   →   la vigente es la de 0114_contribution_margin
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.expense_behaviour_apply(p_company uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare n int;
begin
  update erp.cost_inputs i
     set behavior = erp.expense_behaviour_of(i.company_id, erp.expense_scope(c.kind), i.account)
    from erp.cost_months m, erp.cost_centers c
   where m.id = i.month_id and c.id = i.center_id and i.company_id = p_company and m.status = 'draft'
     and i.concept <> 'material'
     and i.behavior is distinct from erp.expense_behaviour_of(i.company_id, erp.expense_scope(c.kind), i.account);
  get diagnostics n = row_count;
  return n;
end $function$
;
