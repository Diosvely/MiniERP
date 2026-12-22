-- =====================================================================
-- erp.undo_prior_period_adjustment · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.undo_prior_period_adjustment(p_correction uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare a erp.prior_period_adjustments; r record; m record; c erp.stock_method_changes;
begin
  select * into a from erp.prior_period_adjustments where id = p_correction for update;
  if a.id is null or not erp.can_write(a.company_id) then raise exception 'Adjustment not found (or no permission)'; end if;
  if a.status <> 'active' then raise exception 'Adjustment % is already undone', a.code; end if;
  if exists (select 1 from erp.fiscal_years where company_id = a.company_id and a.adjustment_date between starting_date and ending_date and status <> 'open') then
    raise exception 'Fiscal year % is closed', extract(year from a.adjustment_date)::int;
  end if;
  select * into c from erp.stock_method_changes where adjustment_id = a.id;
  if c.adjustment_id is not null and exists (select 1 from erp.stock_moves where company_id = a.company_id and move_date >= make_date(c.year, 1, 1)) then
    raise exception 'There are warehouse moves with the new method: the change cannot be undone';
  end if;
  for r in select distinct x.entry_id, e.posting_date from erp.prior_period_releases x join erp.journal_entries e on e.id = x.entry_id
           where x.adjustment_id = a.id order by e.posting_date desc loop
    perform erp.adjust_reverse(r.entry_id, r.posting_date, 'Imputación deshecha');
  end loop;
  delete from erp.prior_period_releases where adjustment_id = a.id;
  if a.entry_id is not null then perform erp.adjust_reverse(a.entry_id, a.adjustment_date, 'Ajuste deshecho'); end if;
  if c.adjustment_id is not null then
    delete from erp.stock_method_changes where adjustment_id = a.id;
    delete from erp.stock_methods where company_id = a.company_id and year = c.year;
    if erp.stock_method(a.company_id, c.year) <> a.details->>'from' then
      insert into erp.stock_methods (company_id, year, method) values (a.company_id, c.year, a.details->>'from');
    end if;
    for m in select id from erp.materials where company_id = a.company_id loop perform erp.stock_revalue(m.id); end loop;
  end if;
  update erp.prior_period_adjustments set status = 'cancelled' where id = a.id;
  return erp.prior_adjust_json(a.id);
end $function$
;
