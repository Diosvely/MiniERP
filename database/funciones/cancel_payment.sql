-- =====================================================================
-- erp.cancel_payment · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0035_payments 0103_treasury_accounts_transfers_advances 0106_bills_portfolio 0160_refunds_and_locks 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cancel_payment(p_payment uuid, p_date date DEFAULT NULL::date, p_reason text DEFAULT NULL::text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_p   erp.payments;
  v_no  int;
begin
  select * into v_p from erp.payments where id = p_payment for update;   -- 0160: dos anulaciones a la vez, no
  if not found or not erp.can_write(v_p.company_id) then raise exception 'Payment not found (or no permission)'; end if;
  if v_p.cancel_entry_id is not null or v_p.cancelled_on is not null then raise exception 'This payment is already cancelled'; end if;
  -- 0106 · la aceptación de un efecto se deshace en la Cartera de efectos (si no, el efecto seguiría vivo)
  if coalesce(current_setting('erp.bill_engine', true), '') <> 'on' and exists (select 1 from erp.bills b where b.payment_id = v_p.id) then
    raise exception 'This payment is a bill: undo it from the bill portfolio';
  end if;

  -- 0167: si ese pago ajustó un anticipo y después se descontó o se devolvió, quitarlo dejaría el anticipo descuadrado
  if exists (select 1 from erp.payment_applications a where a.payment_id = v_p.id and a.unapplied_on is null and a.advance_adjustment <> 0
             and (select coalesce(sum(l.sign * l.amount), 0) from erp.invoice_lines l join erp.invoices f on f.id = l.invoice_id
                  where l.advance_invoice_id = a.invoice_id and f.created_at >= v_p.created_at)
               - (select coalesce(sum(l.amount), 0) from erp.invoice_lines l join erp.invoices c on c.id = l.invoice_id
                  where c.corrected_invoice_id = a.invoice_id and c.created_at >= v_p.created_at) <> 0) then
    raise exception 'The advance of this payment is already deducted: give it back first with a credit memo';
  end if;

  if v_p.linked then
    -- 0103 · H-011: antes se borraba (y con él, qué facturas pagaba). Ahora se marca: el asiento manual se queda como
    -- estaba y las aplicaciones quedan desaplicadas con fecha y usuario
    update erp.payments set cancelled_on = coalesce(p_date, current_date), cancelled_by = auth.uid(),
                            cancel_reason = nullif(btrim(p_reason), '')
    where id = v_p.id;
    -- el vínculo era un error desde el principio: deja de contar desde la fecha del pago (no hay contraasiento)
    update erp.payment_applications set unapplied_on = v_p.payment_date, unapplied_by = auth.uid()
    where payment_id = v_p.id;
    return null;
  end if;

  perform set_config('erp.payment_engine', 'on', true);
  v_no := erp.reverse_entry(v_p.entry_id, coalesce(p_date, v_p.payment_date), coalesce(nullif(btrim(p_reason), ''), 'Pago anulado'));
  perform set_config('erp.payment_engine', 'off', true);
  update erp.payments set cancel_entry_id = (select reversed_by from erp.journal_entries where id = v_p.entry_id),
                          cancelled_on = coalesce(p_date, v_p.payment_date), cancelled_by = auth.uid(),
                          cancel_reason = nullif(btrim(p_reason), '')
  where id = v_p.id;
  update erp.payment_applications set unapplied_on = coalesce(p_date, v_p.payment_date), unapplied_by = auth.uid()
  where payment_id = v_p.id;
  return v_no;
end $function$
;
