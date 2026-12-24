-- =====================================================================
-- erp.flash_status · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_status(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_case text; v_date date;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select case_key into v_case from erp.companies where id = p_company; v_date := erp.flash_default_date(p_company);
  return jsonb_build_object('engine', erp.flash_engine_of(p_company, extract(year from v_date)::int), 'default_date', v_date,
    'loading', exists (select 1 from erp.case_loads l where l.company_id = p_company and l.next_month <= l.last_month),
    'can_setup', erp.is_admin(p_company) and case v_case when 'salsas_laurisilva' then exists (select 1 from erp.cost_products where company_id = p_company and code = 'V') and not exists (select 1 from erp.operating_plan_lines where company_id = p_company and year = 2027 and month = 3)
        else v_case in ('tajinaste_rojo', 'malpais_cosmetica', 'cardon_azul', 'mareta_alta', 'jable_oscuro') and not exists (select 1 from erp.budget_models where company_id = p_company and year = 2026) end);
end $function$
;
