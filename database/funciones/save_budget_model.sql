-- =====================================================================
-- erp.save_budget_model · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_budget_model(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_year int := (p->>'year')::int; v_engine text := p->>'engine'; h jsonb := coalesce(p->'assumptions', '{}'); v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null or v_year not between 2000 and 2100 then raise exception 'Choose the year'; end if;
  if v_engine is null or v_engine not in ('factory', 'retail', 'online', 'hotel', 'services', 'construction') then raise exception 'Unknown budget engine: %', coalesce(v_engine, '—'); end if;
  perform erp.budget_check_assumptions(v_engine, h);
  insert into erp.budget_models (company_id, year, engine, assumptions) values (v_company, v_year, v_engine, h)
  on conflict (company_id, year) do update set engine = excluded.engine, assumptions = excluded.assumptions,
    daily = case when erp.budget_models.purpose = 'daily' then '{}' else erp.budget_models.daily end, purpose = 'budget', updated_at = now() returning id into v_id;
  return erp.budget_build(v_id);
end $function$
;
