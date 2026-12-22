-- =====================================================================
-- erp.outlay_register · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.outlay_register(p_invoice uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare i erp.invoices; o record; v_left numeric; v_take numeric;
begin
  select * into i from erp.invoices where id = p_invoice;
  if i.id is null or not erp.can_write(i.company_id) or coalesce(current_setting('erp.invoice_engine', true), '') <> 'on' then
    raise exception 'Invoice not found (or no permission)';
  end if;
  v_left := i.outlay_amount;
  for o in select q.id, q.amount - coalesce((select sum(x.amount) from erp.outlay_bills x where x.outlay_id = q.id), 0) as rest from erp.outlays q
           where q.company_id = i.company_id and q.partner_id = i.partner_id and q.outlay_date <= i.posting_date order by q.outlay_date, q.created_at, q.id for update loop
    exit when v_left <= 0;
    v_take := least(o.rest, v_left);
    if v_take > 0 then
      insert into erp.outlay_bills (company_id, outlay_id, invoice_id, amount) values (i.company_id, o.id, i.id, v_take);
      v_left := v_left - v_take;
    end if;
  end loop;
end $function$
;
