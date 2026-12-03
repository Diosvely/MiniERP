-- =====================================================================
-- erp.partner_payment_delay · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0104_treasury_forecast   →   la vigente es la de 0104_treasury_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.partner_payment_delay(p_partner uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select greatest(0, coalesce(round(sum((p.payment_date - coalesce(i.due_date, i.invoice_date)) * a.amount)
                                      / nullif(sum(a.amount), 0)), 0))::int
  from erp.payment_applications a
  join erp.payments p on p.id = a.payment_id
  join erp.invoices i on i.id = a.invoice_id
  where i.partner_id = p_partner and erp.can_read(i.company_id)
    and p.cancelled_on is null and p.cancel_entry_id is null and a.unapplied_on is null;
$function$
;
