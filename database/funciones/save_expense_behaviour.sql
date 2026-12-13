-- =====================================================================
-- erp.save_expense_behaviour · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0114_contribution_margin 0115_budget   →   la vigente es la de 0115_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_expense_behaviour(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; r jsonb; n int := 0; nf int := 0; v_scope text; v_prefix text; v_beh text;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  for r in select * from jsonb_array_elements(coalesce(p->'rows', '[]'::jsonb)) loop
    v_scope := r->>'scope'; v_prefix := btrim(r->>'prefix'); v_beh := nullif(r->>'behavior', '');
    if v_scope not in ('factory', 'admin') then raise exception 'Choose factory or administration (not %)', v_scope; end if;
    if v_prefix !~ '^6[0-9]{0,7}$' then raise exception 'An expense account starts with 6 (not %)', v_prefix; end if;
    if v_beh is null or v_beh = 'default' then
      delete from erp.expense_behaviour where company_id = v_company and scope = v_scope and prefix = v_prefix;
    elsif v_beh in ('fixed', 'variable') then
      insert into erp.expense_behaviour (company_id, scope, prefix, behavior) values (v_company, v_scope, v_prefix, v_beh)
      on conflict (company_id, scope, prefix) do update set behavior = excluded.behavior;
    else
      raise exception 'A cost is fixed or variable (not %)', v_beh;
    end if;
    n := n + 1;
    if v_scope = 'factory' then nf := nf + 1; end if;
  end loop;
  return jsonb_build_object('rows', n, 'remarked', erp.expense_behaviour_apply(v_company),
    'factory_rows', nf, 'standard_warning', nf > 0);
end $function$
;
