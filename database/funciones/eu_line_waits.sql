-- =====================================================================
-- erp.eu_line_waits · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0163_intra_eu_periods   →   la vigente es la de 0163_intra_eu_periods
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.eu_line_waits(p jsonb, p_category text, p_advance uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when p_category is null or p_category not in ('intra_eu', 'intra_eu_acquisition') then false
              when p_advance is not null then coalesce((select i.advance_for = 'goods' from erp.invoices i where i.id = p_advance), false)
              else coalesce(erp.invoice_advance_for(p) = 'goods', false) end;
$function$
;
