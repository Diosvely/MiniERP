-- =====================================================================
-- erp.reopen_cost_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0111_process_costing 0112_process_costing_wip   →   la vigente es la de 0112_process_costing_wip
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.reopen_cost_month(p_month uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare m erp.cost_months; v_rev uuid; v_wrev uuid; v_no int; v_wno int; v_date date;
begin
  select * into m from erp.cost_months where id = p_month for update;
  if not found or not erp.can_write(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  if m.status <> 'closed' then raise exception 'This costing month is not closed'; end if;
  if exists (select 1 from erp.cost_months x where x.company_id = m.company_id and x.status = 'closed'
             and (x.year, x.month) > (m.year, m.month)) then
    raise exception 'A later costing month is closed: reopen it first';
  end if;
  if m.close_entry_id is not null then
    select posting_date into v_date from erp.journal_entries where id = m.close_entry_id;
    v_no := erp.adjust_reverse(m.close_entry_id, v_date, 'Mes de costes reabierto');
    select reversed_by into v_rev from erp.journal_entries where id = m.close_entry_id;
    delete from erp.case_entries where entry_id = m.close_entry_id;
  end if;
  if m.wip_entry_id is not null then
    select posting_date into v_date from erp.journal_entries where id = m.wip_entry_id;
    v_wno := erp.adjust_reverse(m.wip_entry_id, v_date, 'Mes de costes reabierto');
    select reversed_by into v_wrev from erp.journal_entries where id = m.wip_entry_id;
    delete from erp.case_entries where entry_id = m.wip_entry_id;
  end if;
  delete from erp.cost_valuations where month_id = m.id;
  delete from erp.cost_wip where month_id = m.id;
  update erp.cost_months set status = 'draft', closed_at = null, reverse_entry_id = v_rev, wip_reverse_entry_id = v_wrev where id = m.id;
  return jsonb_build_object('month_id', m.id, 'entry_no', v_no, 'wip_entry_no', v_wno);
end $function$
;
