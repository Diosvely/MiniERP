-- =====================================================================
-- erp.bill_unpaid_account · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0127_closing_cleanup   →   la vigente es la de 0127_closing_cleanup
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bill_unpaid_account(v erp.bills)
 RETURNS uuid
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select case when v.instrument = 'factoring' then bp.gl_account_id
              else erp.bill_account(v.company_id, erp.bill_root(v.direction, bp.partner_type), 'unpaid') end
  from erp.business_partners bp where bp.id = v.partner_id;
$function$
;
