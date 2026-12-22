-- =====================================================================
-- erp.related_account · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.related_account(p_company uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to register invoices in this company'; end if;
  return erp.adjust_account(p_company, '113', 'Reservas voluntarias');
end $function$
;
