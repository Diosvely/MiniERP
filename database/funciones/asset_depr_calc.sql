-- =====================================================================
-- erp.asset_depr_calc · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0165_assets_by_invoice_line   →   la vigente es la de 0165_assets_by_invoice_line
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.asset_depr_calc(p_asset uuid, p_date date, p_impairment boolean)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  a      erp.fixed_assets;
  e      record;
  v_t    date;        -- inicio del tramo
  v_d    numeric;     -- amortizado al inicio del tramo
  v_rem  numeric;     -- lo que queda por amortizar al inicio del tramo
  v_at   numeric;
  v_life int; v_res numeric;   -- 0137: la vida y el residual vigentes en cada tramo
begin
  select * into a from erp.fixed_assets where id = p_asset;
  if not found or p_date < a.start_date then return 0; end if;
  select c.old_life_months, c.old_residual into v_life, v_res from erp.asset_estimate_changes c where c.asset_id = a.id order by c.effective_date limit 1;
  v_life := coalesce(v_life, a.useful_life_months); v_res := coalesce(v_res, a.residual_value);
  if not exists (select 1 from erp.asset_events x where x.asset_id = a.id and x.event_date <= p_date)
     and not exists (select 1 from erp.asset_estimate_changes c where c.asset_id = a.id and c.effective_date <= p_date) then
    return erp.asset_accumulated_at(erp.asset_cost_at(a.id, p_date), v_res, v_life, a.start_date, p_date);
  end if;
  v_t := a.start_date - 1; v_d := 0;      -- el día antes de empezar: 0 meses transcurridos
  v_rem := erp.asset_cost_at(a.id, a.start_date) - v_res;   -- 0165: lo abonado hasta ese día ya está en el coste inicial
  for e in
    select x.event_date as d, x.created_at as at, 0 as ord, case x.kind when 'impairment' then -x.amount else x.amount end as delta, null::int as life
    from erp.asset_events x where x.asset_id = a.id and x.event_date <= p_date
      and case x.kind when 'cost_adjustment' then x.event_date > a.start_date else p_impairment end   -- 0165
    union all
    select c.effective_date - 1, c.created_at, 1, c.old_residual - c.new_residual, c.new_life_months
    from erp.asset_estimate_changes c where c.asset_id = a.id and c.effective_date <= p_date
    order by 1, 3, 2
  loop
    v_at := erp.asset_tranche_at(v_life, a.start_date, v_t, v_d, v_rem, e.d);
    v_rem := v_rem - (v_at - v_d) + e.delta;
    v_d := v_at; v_t := e.d; v_life := coalesce(e.life, v_life);
  end loop;
  return erp.asset_tranche_at(v_life, a.start_date, v_t, v_d, v_rem, p_date);
end $function$
;
