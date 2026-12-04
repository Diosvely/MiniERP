-- =====================================================================
-- erp.bill_state_account · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0107_bills_discount_factoring   →   la vigente es la de 0107_bills_discount_factoring
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bill_state_account(v erp.bills, p_state text)
 RETURNS uuid
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select case when p_state = 'factored' then erp.bill_account(v.company_id, '432', null)
              else erp.bill_account(v.company_id, erp.bill_root(v.direction, bp.partner_type), p_state) end
  from erp.business_partners bp where bp.id = v.partner_id;
$function$
;
