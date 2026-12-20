-- =====================================================================
-- erp.asset_exchange_preview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0129_fixed_assets_leasing   →   la vigente es la de 0129_fixed_assets_leasing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.asset_exchange_preview(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  a        erp.fixed_assets;
  v_date   date := (p->>'date')::date;
  v_to     date;
  v_fv     numeric := round(nullif(p->>'fair_value_given', '')::numeric, 2);
  v_cash   numeric := round(coalesce(nullif(p->>'cash_paid', '')::numeric, 0), 2);
  v_fvr    numeric := round(nullif(p->>'fair_value_received', '')::numeric, 2);
  v_rate   numeric;
  v_posted numeric; v_catch numeric; v_acc numeric; v_imp numeric; v_nbv numeric;
  v_nc_cost numeric; v_out numeric; v_in numeric;
begin
  select * into a from erp.fixed_assets where id = (p->>'asset_id')::uuid;
  if not found or not erp.can_read(a.company_id) then raise exception 'Asset not found'; end if;
  if a.status <> 'active' then raise exception 'Asset % is already disposed', a.code; end if;
  if v_date is null then raise exception 'The exchange date is required'; end if;
  if v_date <= a.start_date then raise exception 'The exchange date must be after the start date of %', a.code; end if;
  if v_fv is null or v_fv < 0 then raise exception 'Give the fair value of the asset you hand over'; end if;
  if v_cash < 0 then raise exception 'The cash paid cannot be negative'; end if;
  if v_fv + v_cash <= 0 then raise exception 'The asset received must have a value: fair value given plus cash paid'; end if;
  if v_fvr is not null and v_fvr <= 0 then raise exception 'The fair value of the asset received must be greater than zero'; end if;
  select rate_pct into v_rate from erp.tax_codes where code = coalesce(nullif(p->>'tax_code', ''), '—');
  if v_rate is null then raise exception 'Choose the tax code of the exchange (two operations: a delivery and a purchase)'; end if;
  -- El bien entregado se amortiza hasta el día anterior (el día de la permuta ya no es nuestro)
  v_to := v_date - 1;
  v_posted := erp.asset_posted(a.id);
  v_catch := greatest(erp.asset_depr_at(a.id, v_to) - v_posted, 0);
  v_acc := v_posted + v_catch;
  v_imp := erp.asset_impairment_at(a.id, v_to);
  v_nbv := a.cost - v_acc - v_imp;
  v_nc_cost := v_nbv + v_cash;
  v_out := round(v_fv * v_rate / 100, 2);
  v_in := round((v_fv + v_cash) * v_rate / 100, 2);
  return jsonb_build_object(
    'asset_code', a.code, 'asset_name', a.name, 'cost', a.cost, 'depreciated_to', v_to, 'posted', v_posted, 'catch_up', v_catch,
    'accumulated', v_acc, 'impairment', v_imp, 'net_book_value', v_nbv, 'fair_value_given', v_fv, 'cash_paid', v_cash,
    'fair_value_received', v_fvr, 'tax_code', p->>'tax_code', 'tax_rate', v_rate,
    'commercial', jsonb_build_object('cost', v_fv + v_cash, 'result', v_fv - v_nbv),
    'non_commercial', jsonb_build_object('cost', case when v_fvr is not null and v_fvr < v_nc_cost then v_fvr else v_nc_cost end,
                                         'capped', v_fvr is not null and v_fvr < v_nc_cost,
                                         'loss', case when v_fvr is not null and v_fvr < v_nc_cost then v_fvr - v_nc_cost else 0 end),
    'tax', jsonb_build_object('output_base', v_fv, 'output', v_out, 'input_base', v_fv + v_cash, 'input', v_in),
    'payable', v_fv + v_cash + v_in, 'receivable', v_fv + v_out, 'net_payable', v_cash + v_in - v_out);
end $function$
;
