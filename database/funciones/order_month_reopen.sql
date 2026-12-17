-- =====================================================================
-- erp.order_month_reopen · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.order_month_reopen(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare om erp.order_months; v_no int; v_date date;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'Order month not found (or no permission)'; end if;
  select * into om from erp.order_months where company_id = p_company and year = p_year and month = p_month for update;
  if not found or om.status <> 'closed' then raise exception 'This order month is not closed'; end if;
  if exists (select 1 from erp.order_months x where x.company_id = p_company and x.status = 'closed' and (x.year, x.month) > (p_year, p_month)) then
    raise exception 'A later order month is closed: reopen it first';
  end if;
  if exists (select 1 from erp.fiscal_years f where f.company_id = p_company and make_date(p_year, p_month, 1) between f.starting_date and f.ending_date and f.status <> 'open') then
    raise exception 'Fiscal year % is closed', p_year;
  end if;
  if om.entry_id is not null then
    select posting_date into v_date from erp.journal_entries where id = om.entry_id;
    v_no := erp.adjust_reverse(om.entry_id, v_date, 'Mes de pedidos reabierto');
    delete from erp.case_entries where entry_id = om.entry_id;
  end if;
  delete from erp.order_adjustments where order_month_id = om.id;
  update erp.order_months set status = 'reopened', closed_at = null,
    reverse_entry_id = (select reversed_by from erp.journal_entries where id = om.entry_id)
  where id = om.id;
  return jsonb_build_object('entry_no', v_no);
end $function$
;
