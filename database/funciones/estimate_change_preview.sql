-- =====================================================================
-- erp.estimate_change_preview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.estimate_change_preview(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare a erp.fixed_assets; v_date date := nullif(p->>'date', '')::date; v_life int; v_res numeric; v_nbv numeric; v_gone numeric; v_closed date;
begin
  select * into a from erp.fixed_assets where id = nullif(p->>'asset_id', '')::uuid;
  if a.id is null or not erp.can_read(a.company_id) then raise exception 'Asset not found'; end if;
  if a.status <> 'active' then raise exception 'Asset % is already disposed', a.code; end if;
  if v_date is null then raise exception 'The date is required'; end if;
  select max(ending_date) into v_closed from erp.fiscal_years where company_id = a.company_id and status = 'closed';
  if v_closed is not null and v_date <= v_closed then
    raise exception 'A change of estimate is never retroactive: choose a date after the last closing (%)', v_closed;
  end if;
  if not exists (select 1 from erp.fiscal_years where company_id = a.company_id and v_date between starting_date and ending_date and status = 'open') then
    raise exception 'No fiscal year for date %', v_date;
  end if;
  if v_date <= a.start_date then raise exception 'The date must be later than the start of the depreciation (%)', a.start_date; end if;
  if exists (select 1 from erp.asset_estimate_changes c where c.asset_id = a.id and c.effective_date >= v_date) then
    raise exception 'Asset % already has a change of estimate from that date', a.code;
  end if;
  perform erp.asset_event_check(a, v_date - 1);   -- amortizado justo hasta el día antes, ni más ni menos
  v_life := coalesce(nullif(p->>'new_life_months', '')::int, a.useful_life_months);
  v_res := coalesce(round(nullif(p->>'new_residual', '')::numeric, 2), a.residual_value);
  v_nbv := erp.asset_net_value_at(a.id, v_date - 1);
  v_gone := erp.asset_months_at(a.useful_life_months, a.start_date, v_date - 1);
  if v_life = a.useful_life_months and v_res = a.residual_value then raise exception 'Nothing changes: write a new useful life or a new residual value'; end if;
  if v_gone >= a.useful_life_months then raise exception 'Asset % is fully depreciated', a.code; end if;
  if v_life <= v_gone then raise exception 'The new useful life (% months) must be longer than the time already used (% months)', v_life, round(v_gone, 1); end if;
  if v_res < 0 or v_res >= v_nbv then raise exception 'The new residual value must be between 0 and the net book value (%)', v_nbv; end if;
  return jsonb_build_object('asset_id', a.id, 'code', a.code, 'name', a.name, 'date', v_date, 'net_value', v_nbv,
    'old_life_months', a.useful_life_months, 'new_life_months', v_life, 'old_residual', a.residual_value, 'new_residual', v_res,
    'months_used', v_gone, 'months_left', v_life - v_gone,
    'old_monthly', round((v_nbv - a.residual_value) / (a.useful_life_months - v_gone), 2), 'new_monthly', round((v_nbv - v_res) / (v_life - v_gone), 2),
    'old_yearly', round((v_nbv - a.residual_value) / (a.useful_life_months - v_gone) * least(12, a.useful_life_months - v_gone), 2),
    'new_yearly', round((v_nbv - v_res) / (v_life - v_gone) * least(12, v_life - v_gone), 2));
end $function$
;
