-- =====================================================================
-- erp.undo_estimate_change · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.undo_estimate_change(p_change uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare c erp.asset_estimate_changes;
begin
  select * into c from erp.asset_estimate_changes where id = p_change for update;
  if c.id is null or not erp.can_write(c.company_id) then raise exception 'Change of estimate not found (or no permission)'; end if;
  if exists (select 1 from erp.asset_estimate_changes x where x.asset_id = c.asset_id and x.effective_date > c.effective_date)
     or exists (select 1 from erp.asset_events e where e.asset_id = c.asset_id and e.event_date >= c.effective_date)
     or exists (select 1 from erp.asset_depreciations d where d.asset_id = c.asset_id and d.period_end >= c.effective_date) then
    raise exception 'The asset already has depreciation or changes after %: cancel them first', c.effective_date;
  end if;
  update erp.fixed_assets set useful_life_months = c.old_life_months, residual_value = c.old_residual where id = c.asset_id;
  delete from erp.asset_estimate_changes where id = c.id;
end $function$
;
