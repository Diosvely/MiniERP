-- =====================================================================
-- erp.expense_label · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0115_budget   →   la vigente es la de 0115_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.expense_label(p_company uuid, p_scope text, p_account text, p_en boolean DEFAULT false)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce(
    (select case when p_en then d.label_en else d.label end from erp.expense_behaviour_defaults() d where d.scope = p_scope and d.prefix = p_account),
    (select g.name from erp.gl_accounts g where g.company_id = p_company and g.account_no like p_account || '%'
     order by length(g.account_no), g.account_no limit 1));
$function$
;
