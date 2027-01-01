-- =====================================================================
-- erp.tg_application_within_pending · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0160_refunds_and_locks   →   la vigente es la de 0160_refunds_and_locks
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.tg_application_within_pending()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare r record; v_pend numeric;
begin
  perform pg_advisory_xact_lock(hashtext('open/' || q.invoice_id)) from (select distinct n.invoice_id from nuevas n order by 1) q;
  for r in select n.invoice_id, n.amount, i.invoice_no from nuevas n join erp.invoices i on i.id = n.invoice_id order by 1 loop
    v_pend := erp.invoice_pending(r.invoice_id);   -- con esta aplicación ya dentro
    if r.amount > 0 and v_pend < -0.005 then
      raise exception 'Invoice % only has % pending (you applied %)', r.invoice_no, v_pend + r.amount, r.amount;
    end if;
    if r.amount < 0 and v_pend > 0.005 then
      raise exception 'Invoice % only has % to return (you wrote %)', r.invoice_no, -(v_pend + r.amount), -r.amount;
    end if;
  end loop;
  return null;
end $function$
;
