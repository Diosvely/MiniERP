-- =====================================================================
-- erp.budget_case_model · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_case_model(p_company uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_case text; h jsonb; v_id uuid;
begin
  select case_key into v_case from erp.companies where id = p_company;
  h := erp.budget_case_assumptions(v_case);
  if h is null or exists (select 1 from erp.budget_models where company_id = p_company and year = 2027) then return; end if;
  insert into erp.budget_models (company_id, year, engine, assumptions)
  values (p_company, 2027, case v_case when 'tajinaste_rojo' then 'retail' when 'malpais_cosmetica' then 'online' when 'cardon_azul' then 'hotel' when 'mareta_alta' then 'services' else 'construction' end, h) returning id into v_id;
  perform erp.budget_model_fill(v_id);
end $function$
;
