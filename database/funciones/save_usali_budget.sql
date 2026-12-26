-- =====================================================================
-- erp.save_usali_budget · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0147_usali_statement   →   la vigente es la de 0147_usali_statement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_usali_budget(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_concept text := btrim(p->>'concept'); x jsonb; v_acc uuid; v_n int := 0; v_w numeric;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if not exists (select 1 from erp.budget_model_lines l where l.company_id = v_company and l.section in ('income', 'variable', 'fixed', 'tax') and coalesce(l.label, l.concept) = v_concept) then
    raise exception 'That line is not in the budget of this company'; end if;
  delete from erp.usali_budget_accounts a where a.company_id = v_company and a.concept = v_concept;
  for x in select * from jsonb_array_elements(coalesce(p->'parts', '[]')) loop
    select g.id into v_acc from erp.gl_accounts g where g.company_id = v_company and g.account_no = btrim(x->>'account_no') and g.account_type = 'posting' and g.account_no ~ '^[67]';
    if v_acc is null then raise exception 'Choose an income or expense account of this company (groups 6 and 7)'; end if;
    v_w := coalesce(nullif(btrim(x->>'weight'), '')::numeric, 1);
    if v_w <= 0 then raise exception 'The share of each account must be greater than zero'; end if;
    insert into erp.usali_budget_accounts (company_id, concept, gl_account_id, weight) values (v_company, v_concept, v_acc, v_w)
    on conflict (company_id, concept, gl_account_id) do update set weight = erp.usali_budget_accounts.weight + excluded.weight;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('concept', v_concept, 'accounts', v_n);
end $function$
;
