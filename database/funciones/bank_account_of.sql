-- =====================================================================
-- erp.bank_account_of · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bank_account_of(p_company uuid, p_no text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce(nullif(btrim(p_no), ''), (select g.account_no from erp.gl_accounts g where g.company_id = p_company
    and g.account_type = 'posting' and g.account_no like '572%' order by g.account_no limit 1));
$function$
;
