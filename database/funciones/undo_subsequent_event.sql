-- =====================================================================
-- erp.undo_subsequent_event · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.undo_subsequent_event(p_event uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare e erp.subsequent_events; v_fy erp.fiscal_years; v uuid;
begin
  select * into e from erp.subsequent_events where id = p_event for update;
  if e.id is null or not erp.can_write(e.company_id) then raise exception 'Subsequent event not found (or no permission)'; end if;
  if e.status <> 'active' then raise exception 'This subsequent event is already undone'; end if;
  select * into v_fy from erp.fiscal_years where company_id = e.company_id and year = e.year;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', e.year; end if;
  if exists (select 1 from erp.accounts_formulations where company_id = e.company_id and year = e.year) then
    raise exception 'The annual accounts of % are already formulated', e.year;
  end if;
  if e.kind = 'adjusts' and exists (select 1 from erp.corporate_tax_returns where fiscal_year_id = v_fy.id and status = 'posted') then
    raise exception 'The corporate tax of % is already posted: cancel it first', e.year;
  end if;
  if cardinality(e.impairment_ids) > 0 then
    perform set_config('erp.event_engine', 'on', true);
    foreach v in array e.impairment_ids loop perform erp.cancel_impairment(v); end loop;
    perform set_config('erp.event_engine', 'off', true);
  else
    foreach v in array e.entry_ids loop perform erp.adjust_reverse(v, v_fy.ending_date, 'Hecho posterior deshecho'); end loop;
  end if;
  update erp.subsequent_events set status = 'cancelled' where id = e.id;
end $function$
;
