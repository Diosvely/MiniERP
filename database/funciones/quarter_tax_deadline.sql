-- =====================================================================
-- erp.quarter_tax_deadline · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0104_treasury_forecast   →   la vigente es la de 0104_treasury_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.quarter_tax_deadline(p_date date)
 RETURNS date
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case when extract(quarter from p_date) = 4 then make_date(extract(year from p_date)::int + 1, 1, 30)
              else (date_trunc('quarter', p_date) + interval '3 months')::date + 19 end;
$function$
;
