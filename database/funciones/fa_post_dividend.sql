-- =====================================================================
-- erp.fa_post_dividend · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_post_dividend(p jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v       erp.financial_assets;
  v_date  date := (p->>'date')::date;
  v_gross numeric := round(nullif(p->>'amount', '')::numeric, 2);
  v_pct   numeric := coalesce(nullif(p->>'withholding_pct', '')::numeric, 19);
  v_pre   boolean := coalesce((p->>'pre_acquisition')::boolean, false);
  v_wh    numeric;
  v_cash  erp.gl_accounts;
  v_cr    uuid;
  v_e     record;
  st      jsonb;
begin
  v := erp.fa_open((p->>'asset_id')::uuid, v_date);
  if v.instrument <> 'equity' then raise exception 'Only equity instruments pay dividends'; end if;
  if v_gross is null or v_gross <= 0 then raise exception 'The dividend must be greater than zero'; end if;
  if v_pct < 0 or v_pct > 100 then raise exception 'The withholding must be between 0 %% and 100 %%'; end if;
  st := erp.fa_state(v.id);
  if v_pre and v_gross > (st->>'gross')::numeric then
    raise exception 'A dividend from profits before the purchase cannot exceed the investment (%)', st->>'gross';
  end if;
  v_cash := erp.bill_cash(v.company_id, coalesce(p->>'cash_account_no', ''));
  v_wh := round(v_gross * v_pct / 100, 2);
  v_cr := case when v_pre then v.account_id
               else erp.adjust_account(v.company_id, '760', 'Ingresos de participaciones en instrumentos de patrimonio') end;
  select * into v_e from erp.bill_post(v.company_id, v_date,
    'Dividendo de ' || v.name || case when v_pre then ' (beneficios anteriores a la compra: reduce la inversión)' else '' end,
    v.code, jsonb_build_array(
      jsonb_build_object('a', v_cash.id, 'd', v_gross - v_wh),
      jsonb_build_object('a', erp.adjust_account(v.company_id, '473', 'Hacienda Pública, retenciones y pagos a cuenta'), 'd', v_wh),
      jsonb_build_object('a', v_cr, 'c', v_gross)));
  insert into erp.financial_asset_events (asset_id, company_id, kind, event_date, amount, gross_change, cash, withholding, pnl, entry_id, detail)
  values (v.id, v.company_id, 'dividend', v_date, v_gross, case when v_pre then -v_gross else 0 end, v_gross - v_wh, v_wh,
          case when v_pre then 0 else v_gross end, v_e.entry_id,
          jsonb_build_object('pre_acquisition', v_pre, 'withholding_pct', v_pct, 'profits_year', p->'profits_year', 'cash_account_id', v_cash.id));
  return v_e.entry_no;
end $function$
;
