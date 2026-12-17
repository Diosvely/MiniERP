-- =====================================================================
-- erp.stock_active · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex   →   la vigente es la de 0120_stock_kardex
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_active(p_company uuid, p_year integer, p_month integer)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select exists (select 1 from erp.stock_settings s where s.company_id = p_company
                 and make_date(p_year, p_month, 1) >= date_trunc('month', s.start_date)::date);
$function$
;
