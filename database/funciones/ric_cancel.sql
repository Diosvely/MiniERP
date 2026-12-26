-- =====================================================================
-- erp.ric_cancel · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0145_ric_replacement_reserve   →   la vigente es la de 0145_ric_replacement_reserve
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.ric_cancel(p_allocation uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare a erp.ric_allocations;
begin
  select * into a from erp.ric_allocations where id = p_allocation;
  if a.id is null or not erp.can_write(a.company_id) then raise exception 'No permission to change the RIC of this company'; end if;
  if erp.ric_distribution_of(a.id) is not null then raise exception 'The result of % is already distributed: undo it first in Equity operations', a.year; end if;
  if exists (select 1 from erp.ric_investments i where i.allocation_id = a.id and i.in_service_date is not null) then raise exception 'This RIC already has investments in use: delete them first'; end if;
  if exists (select 1 from erp.corporate_tax_returns r join erp.fiscal_years f on f.id = r.fiscal_year_id where f.company_id = a.company_id and f.year = a.year and r.status = 'posted') then
    perform erp.corporate_tax_cancel(a.company_id, a.year);
  end if;
  delete from erp.corporate_tax_adjustments x where x.company_id = a.company_id and x.origin = 'ric' and x.source_id = a.id;
  delete from erp.ric_allocations where id = a.id;   -- su plan, en cascada
  return jsonb_build_object('year', a.year, 'amount', a.amount);
end $function$
;
