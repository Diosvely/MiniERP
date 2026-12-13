-- =====================================================================
-- erp.irpf_active_months · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0117_payroll_irpf   →   la vigente es la de 0117_payroll_irpf
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.irpf_active_months(p_hire date, p_end date, p_year integer, p_from integer, p_to integer)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select count(*)::int from generate_series(greatest(p_from, 1), least(p_to, 12)) m
  where p_hire <= (make_date(p_year, m, 1) + interval '1 month - 1 day')::date and (p_end is null or p_end >= make_date(p_year, m, 1));
$function$
;
