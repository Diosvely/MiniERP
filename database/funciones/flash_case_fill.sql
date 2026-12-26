-- =====================================================================
-- erp.flash_case_fill · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash 0139_workforce_capacity 0142_recipes_accept_order 0143_hotel_bookings_daily_close 0145_ric_replacement_reserve 0147_usali_statement   →   la vigente es la de 0147_usali_statement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_case_fill(p_company uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_case text; x record; v_id uuid;
begin
  select case_key into v_case from erp.companies where id = p_company;
  if v_case is null or exists (select 1 from erp.case_loads l where l.company_id = p_company and l.next_month <= l.last_month) then return false; end if;
  if v_case = 'salsas_laurisilva' then perform erp.flash_case_salsas(p_company); perform erp.capacity_case_salsas(p_company);   -- v1.0.0
    return exists (select 1 from erp.operating_plan_lines where company_id = p_company and year = 2027 and month = 3); end if;
  if v_case = 'cardon_azul' then perform erp.recipe_case_cardon(p_company); perform erp.hotel_case_bookings(p_company);   -- v1.6.0 y v1.7.0
    insert into erp.ffe_reserve_rules (company_id, pct, start_month) values (p_company, 4, date '2026-01-01') on conflict (company_id) do nothing;   -- v1.9.0
    perform erp.usali_case_cardon(p_company); end if;   -- v1.11.0
  if v_case = 'mareta_alta' then perform erp.capacity_case_mareta(p_company); end if;   -- v1.0.0
  if exists (select 1 from erp.budget_models where company_id = p_company and year = 2026) then return true; end if;
  select * into x from erp.flash_case_plan(v_case);
  if x.engine is null then return false; end if;
  insert into erp.budget_models (company_id, year, engine, assumptions, purpose, daily) values (p_company, 2026, x.engine, x.assumptions, 'daily', x.daily) returning id into v_id;
  perform erp.budget_model_fill(v_id);
  delete from erp.budget_cash_lines where model_id = v_id;   -- es la base del plan diario: no tiene tesorería ni balance
  return true;
end $function$
;
