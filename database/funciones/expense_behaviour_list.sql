-- =====================================================================
-- erp.expense_behaviour_list · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0114_contribution_margin   →   la vigente es la de 0114_contribution_margin
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.expense_behaviour_list(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  with keys as (
    select d.scope, d.prefix from erp.expense_behaviour_defaults() d
    union select b.scope, b.prefix from erp.expense_behaviour b where b.company_id = p_company
    union select distinct erp.expense_scope(c.kind), btrim(i.account)
          from erp.cost_inputs i join erp.cost_centers c on c.id = i.center_id
          where i.company_id = p_company and i.concept <> 'material' and c.kind <> 'scrap')
  select jsonb_agg(jsonb_build_object('scope', k.scope, 'prefix', k.prefix,
           'behavior', erp.expense_behaviour_of(p_company, k.scope, k.prefix),
           'default', (select d.behavior from erp.expense_behaviour_defaults() d where d.scope = k.scope and k.prefix like d.prefix || '%'
                       order by length(d.prefix) desc limit 1),
           'changed', exists (select 1 from erp.expense_behaviour b where b.company_id = p_company and b.scope = k.scope and b.prefix = k.prefix),
           'label', coalesce((select d.label from erp.expense_behaviour_defaults() d where d.scope = k.scope and d.prefix = k.prefix),
                             (select g.name from erp.gl_accounts g where g.company_id = p_company and g.account_no like k.prefix || '%'
                              order by length(g.account_no), g.account_no limit 1)),
           'label_en', (select d.label_en from erp.expense_behaviour_defaults() d where d.scope = k.scope and d.prefix = k.prefix),
           'in_use', exists (select 1 from erp.cost_inputs i join erp.cost_centers c on c.id = i.center_id
                             where i.company_id = p_company and btrim(i.account) = k.prefix and erp.expense_scope(c.kind) = k.scope))
           order by k.scope desc, k.prefix)
  into v from keys k;
  return jsonb_build_object('company_id', p_company, 'rows', coalesce(v, '[]'));
end $function$
;
