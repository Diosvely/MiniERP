-- =====================================================================
-- erp.bill_check_settlement · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0107_bills_discount_factoring   →   la vigente es la de 0107_bills_discount_factoring
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bill_check_settlement(p_total numeric, p_interest numeric, p_fee numeric)
 RETURNS void
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
begin
  if coalesce(p_interest, 0) < 0 or coalesce(p_fee, 0) < 0 then raise exception 'Interest and fees cannot be negative'; end if;
  if coalesce(p_interest, 0) + coalesce(p_fee, 0) >= p_total then
    raise exception 'Interest and fees must be less than the nominal amount (%)', p_total;
  end if;
end $function$
;
