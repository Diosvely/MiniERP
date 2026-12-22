-- =====================================================================
-- erp.prior_tax_effect · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.prior_tax_effect(p_gross numeric, p_rate numeric)
 RETURNS TABLE(tax numeric, net numeric)
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select round(p_gross * p_rate / 100, 2), p_gross - round(p_gross * p_rate / 100, 2);
$function$
;
