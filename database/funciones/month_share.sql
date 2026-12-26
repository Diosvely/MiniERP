-- =====================================================================
-- erp.month_share · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.month_share(p_amount numeric, p_days integer, p_month_days integer)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when p_days >= p_month_days then p_amount else round(p_amount * p_days / p_month_days, 2) end;
$function$
;
