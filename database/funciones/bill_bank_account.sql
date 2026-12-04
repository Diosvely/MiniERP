-- =====================================================================
-- erp.bill_bank_account · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0107_bills_discount_factoring   →   la vigente es la de 0107_bills_discount_factoring
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bill_bank_account(p_company uuid, p_kind text, p_what text)
 RETURNS uuid
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select case
    when p_kind = 'discount' and p_what = 'debt'     then erp.adjust_account(p_company, '5208', 'Deudas por efectos descontados')
    when p_kind = 'factoring' and p_what = 'debt'    then erp.adjust_account(p_company, '5209', 'Deudas por operaciones de factoring')
    when p_kind = 'discount' and p_what = 'interest' then erp.adjust_account(p_company, '6653', 'Intereses por descuento de efectos en otras entidades de crédito')
    when p_kind = 'factoring' and p_what = 'interest' then erp.adjust_account(p_company, '6657', 'Intereses por operaciones de factoring con otras entidades de crédito')
    when p_what = 'fee' then erp.adjust_account(p_company, '626', 'Servicios bancarios y similares')
  end;
$function$
;
