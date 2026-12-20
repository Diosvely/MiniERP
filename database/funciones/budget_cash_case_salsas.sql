-- =====================================================================
-- erp.budget_cash_case_salsas · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0124_master_budget 0125_management_forecast 0126_forecast_accuracy   →   la vigente es la de 0126_forecast_accuracy
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_cash_case_salsas(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_id uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  insert into erp.budget_cash_rules (company_id, concept, days, pay_day, rate, materials)
  select e, d.concept, d.days, d.pay_day, d.rate,
         case d.concept when 'purchases_fresh' then array['Pimiento rojo', 'Pimiento verde y cilantro']
                        when 'purchases_food' then array['Aceite', 'Pimienta picona']
                        when 'purchases_packaging' then array['Frasco y tapa', 'Etiqueta', 'Caja de cartón'] else '{}' end
  from erp.budget_cash_rule_defaults() d
  on conflict (company_id, concept) do nothing;
  select id into v_id from erp.budgets where company_id = e and year = 2026;
  if v_id is null then return; end if;
  update erp.budgets set cash_opening_date = date '2026-07-01', cash_opening = 20000
   where id = v_id and cash_opening_date is null;
  perform erp.budget_cash_build(v_id);
end $function$
;
