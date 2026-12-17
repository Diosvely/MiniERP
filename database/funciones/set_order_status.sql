-- =====================================================================
-- erp.set_order_status · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.set_order_status(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_status text := p->>'status';
  v_date date := nullif(p->>'date', '')::date;
  o erp.work_orders; v_last date; v_inv uuid := nullif(p->>'invoice_id', '')::uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into o from erp.work_orders where company_id = v_company and code = upper(btrim(p->>'order')) for update;
  if not found then raise exception 'Unknown order: %', p->>'order'; end if;
  if v_status is null or v_status not in ('open', 'finished', 'delivered') then raise exception 'Status: open, finished or delivered'; end if;
  if v_status = 'open' then
    if o.status = 'open' then raise exception 'Order % is already open', o.code; end if;
    if erp.order_month_closed(v_company, o.finish_date) then raise exception 'The month where order % was finished is closed: reopen it first', o.code; end if;
    update erp.work_orders set status = 'open', finish_date = null, delivery_date = null, invoice_id = null where id = o.id;
    return jsonb_build_object('code', o.code, 'status', 'open');
  end if;
  if v_date is null then raise exception 'Choose the date'; end if;
  if erp.order_month_closed(v_company, v_date) then raise exception 'The order month of that date is closed: reopen it first'; end if;
  select max(d) into v_last from (select h.work_date as d from erp.order_hours h where h.order_id = o.id
                                  union all select m.move_date from erp.stock_moves m where m.order_id = o.id) x;
  if v_last > v_date then raise exception 'Order % still has costs on %: it cannot be finished before', o.code, v_last; end if;
  if v_status = 'finished' then
    if o.status <> 'open' then raise exception 'Order % is already finished', o.code; end if;
    update erp.work_orders set status = 'finished', finish_date = v_date where id = o.id;
  else
    if o.status = 'delivered' then raise exception 'Order % is already delivered', o.code; end if;
    if v_inv is not null and not exists (select 1 from erp.invoices i where i.id = v_inv and i.company_id = v_company and i.invoice_type = 'sale') then
      raise exception 'The delivery invoice must be a sales invoice of this company';
    end if;
    if o.finish_date is not null and v_date < o.finish_date then raise exception 'Order % was finished on %', o.code, o.finish_date; end if;
    update erp.work_orders set status = 'delivered', finish_date = coalesce(finish_date, v_date), delivery_date = v_date,
      invoice_id = coalesce(v_inv, invoice_id) where id = o.id;
  end if;
  return jsonb_build_object('code', o.code, 'status', v_status, 'date', v_date);
end $function$
;
