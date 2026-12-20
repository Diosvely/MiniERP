-- =====================================================================
-- erp.budget_cash_rules_of · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0124_master_budget   →   la vigente es la de 0124_master_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_cash_rules_of(p_company uuid)
 RETURNS TABLE(concept text, sort integer, pay_rule text, days integer, pay_day integer, rate numeric, account text, party text, kind text, materials text[], saved boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select d.concept, d.sort, d.pay_rule,
         case when d.pay_rule = 'days' then coalesce(r.days, d.days) end,
         case when d.pay_rule = 'quarter' then coalesce(r.pay_day, d.pay_day) end,
         coalesce(r.rate, d.rate), d.account, d.party, d.kind, coalesce(r.materials, '{}'), r.company_id is not null
  from erp.budget_cash_rule_defaults() d
  left join erp.budget_cash_rules r on r.company_id = p_company and r.concept = d.concept;
$function$
;
