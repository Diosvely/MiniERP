-- =====================================================================
-- erp.stock_reopen_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex   →   la vigente es la de 0120_stock_kardex
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_reopen_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_sm erp.stock_months; v_no int; v_date date;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'Warehouse not found (or no permission)'; end if;
  select * into v_sm from erp.stock_months where company_id = p_company and year = p_year and month = p_month for update;
  if not found or v_sm.status <> 'closed' then raise exception 'The warehouse of this month is not closed'; end if;
  if exists (select 1 from erp.stock_months x where x.company_id = p_company and x.status = 'closed' and (x.year, x.month) > (p_year, p_month)) then
    raise exception 'A later warehouse month is closed: reopen it first';
  end if;
  if v_sm.entry_id is not null then
    select posting_date into v_date from erp.journal_entries where id = v_sm.entry_id;
    v_no := erp.adjust_reverse(v_sm.entry_id, v_date, 'Cierre de almacén reabierto');
    delete from erp.case_entries where entry_id = v_sm.entry_id;
  end if;
  update erp.stock_months set status = 'reopened',
    reverse_entry_id = (select reversed_by from erp.journal_entries where id = v_sm.entry_id), closed_at = null
  where id = v_sm.id;
  return jsonb_build_object('entry_no', v_no);
end $function$
;
