-- =====================================================================
-- erp.tax_due_date · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0154_chat_taxes   →   la vigente es la de 0154_chat_taxes
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.tax_due_date(p_form text, p_period_end date)
 RETURNS date
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case when p_form = '200' then (p_period_end + 1 + interval '6 months')::date + 24
              when p_form = '420' and extract(month from p_period_end) = 12 then p_period_end + 31
              when p_form = '303' and extract(month from p_period_end) = 12 then p_period_end + 30
              else p_period_end + 20 end;
$function$
;
