-- =====================================================================
-- erp.save_fixed_contract · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0125_management_forecast   →   la vigente es la de 0125_management_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_fixed_contract(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if nullif(btrim(p->>'concept'), '') is null then raise exception 'The concept is required'; end if;
  insert into erp.fixed_contracts (company_id, concept, concept_en, scope, account, amount, start_date, end_date)
  values (v_company, btrim(p->>'concept'), p->>'concept_en', coalesce(p->>'scope', 'factory'), btrim(p->>'account'),
          (p->>'amount')::numeric, (p->>'start_date')::date, (p->>'end_date')::date)
  on conflict (company_id, concept, start_date) do update set concept_en = excluded.concept_en, scope = excluded.scope,
    account = excluded.account, amount = excluded.amount, end_date = excluded.end_date
  returning id into v_id;
  return v_id;
end $function$
;
