-- =====================================================================
-- erp.bill_root · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio   →   la vigente es la de 0106_bills_portfolio
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bill_root(p_direction text, p_partner_type text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case
    when p_direction = 'receivable' and p_partner_type = 'customer' then '431'
    when p_direction = 'receivable' and p_partner_type = 'debtor'   then '441'
    when p_direction = 'payable'    and p_partner_type = 'vendor'   then '401'
    when p_direction = 'payable'    and p_partner_type = 'creditor' then '411'
  end;
$function$
;
