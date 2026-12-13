-- =====================================================================
-- erp.expense_behaviour_of · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0114_contribution_margin   →   la vigente es la de 0114_contribution_margin
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.expense_behaviour_of(p_company uuid, p_scope text, p_account text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select x.behavior from (
    select b.prefix, b.behavior, 0 as o from erp.expense_behaviour b
    where b.company_id = p_company and b.scope = p_scope and btrim(p_account) like b.prefix || '%'
    union all
    select d.prefix, d.behavior, 1 from erp.expense_behaviour_defaults() d
    where d.scope = p_scope and btrim(p_account) like d.prefix || '%') x
  order by length(x.prefix) desc, x.o
  limit 1;
$function$
;
