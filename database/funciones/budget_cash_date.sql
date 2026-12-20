-- =====================================================================
-- erp.budget_cash_date · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0124_master_budget   →   la vigente es la de 0124_master_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_cash_date(p_year integer, p_month integer, p_rule text, p_days integer DEFAULT NULL::integer, p_pay_day integer DEFAULT NULL::integer)
 RETURNS date
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case p_rule
    when 'days'       then make_date(p_year, p_month, 15) + coalesce(p_days, 0)
    when 'month_end'  then (make_date(p_year, p_month, 1) + interval '1 month' - interval '1 day')::date
    when 'next_month' then (make_date(p_year, p_month, 1) + interval '2 month' - interval '1 day')::date
    when 'quarter'    then (select q + least(coalesce(p_pay_day, 20), extract(day from q + interval '1 month' - interval '1 day')::int) - 1
                            from (select (make_date(p_year, ((p_month - 1) / 3) * 3 + 1, 1) + interval '3 month')::date as q) x)
  end;
$function$
;
