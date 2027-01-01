-- =====================================================================
-- erp.advance_pending · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0103_treasury_accounts_transfers_advances 0133_online_store_case 0143_hotel_bookings_daily_close 0160_refunds_and_locks   →   la vigente es la de 0160_refunds_and_locks
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.advance_pending(p_invoice uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select i.total_base
       + coalesce((select sum(il.sign * il.amount) from erp.invoice_lines il where il.advance_invoice_id = i.id), 0)   -- 0160: con signo, porque una rectificativa lo puede devolver
       - coalesce((select sum(il.amount) from erp.invoice_lines il join erp.invoices c on c.id = il.invoice_id
                   where c.corrected_invoice_id = i.id and c.document_kind = 'credit_memo'), 0)
       -- 0133 · AF-138: el depósito que se queda el hotel por un no-show ya no se descuenta de nada. v1.7.0: ni el de una reserva anulada
       - coalesce((select sum(st.deposit) from erp.stays st where st.deposit_invoice_id = i.id and st.status in ('no_show', 'cancelled')), 0)
  from erp.invoices i where i.id = p_invoice;
$function$
;
