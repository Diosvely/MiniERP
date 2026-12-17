-- =====================================================================
-- erp.stock_method · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex   →   la vigente es la de 0120_stock_kardex
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_method(p_company uuid, p_year integer)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce((select m.method from erp.stock_methods m where m.company_id = p_company and m.year <= p_year
                   order by m.year desc limit 1), 'average');
$function$
;
