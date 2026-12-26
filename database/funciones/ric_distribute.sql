-- =====================================================================
-- erp.ric_distribute · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0145_ric_replacement_reserve   →   la vigente es la de 0145_ric_replacement_reserve
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.ric_distribute(p_allocation uuid, p_date date)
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
  if erp.ric_distribution_of(a.id) is not null then raise exception 'The result of % is already distributed', a.year; end if;
  if p_date is null or extract(year from p_date) <> a.year + 1 then raise exception 'The result of % is distributed during %', a.year, a.year + 1; end if;
  if not exists (select 1 from erp.fiscal_years f where f.company_id = a.company_id and f.year = a.year and f.status = 'closed') then raise exception 'Close the year % before distributing its result', a.year; end if;
  return erp.equity_distribution(jsonb_build_object('company_id', a.company_id, 'date', p_date, 'dividend', a.dividend, 'legal_reserve', a.legal_reserve));
end $function$
;
