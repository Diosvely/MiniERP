-- =====================================================================
-- erp.check_advance_credit · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0160_refunds_and_locks   →   la vigente es la de 0160_refunds_and_locks
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.check_advance_credit(p_invoice uuid, p_amount numeric)
 RETURNS void
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare v erp.invoices; v_pend numeric := erp.advance_pending(p_invoice); v_stay text;
begin
  select * into v from erp.invoices where id = p_invoice;
  select st.code into v_stay from erp.stays st where st.deposit_invoice_id = p_invoice and st.status not in ('invoiced', 'no_show', 'cancelled') limit 1;
  if v_stay is not null then raise exception 'Advance % is the deposit of booking %: cancel the booking instead', v.invoice_no, v_stay; end if;
  if round(p_amount, 2) > v_pend + 0.005 then
    raise exception 'Only % of advance % is left to correct (you wrote %)', greatest(v_pend, 0), coalesce(v.external_document_no, v.invoice_no), round(p_amount, 2);
  end if;
end $function$
;
