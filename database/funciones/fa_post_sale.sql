-- =====================================================================
-- erp.fa_post_sale · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_post_sale(p jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v       erp.financial_assets;
  v_date  date := (p->>'date')::date;
  v_price numeric;
  v_costs numeric := round(coalesce(nullif(p->>'costs', '')::numeric, 0), 2);
  v_cash  erp.gl_accounts;
  st      jsonb;
  v_res   numeric;
  v_lines jsonb;
  v_imp   record;
  v_e     record;
begin
  v := erp.fa_open((p->>'asset_id')::uuid, v_date);
  v_price := round(coalesce(nullif(p->>'price', '')::numeric, nullif(p->>'unit_price', '')::numeric * v.quantity), 2);
  if v_price is null or v_price <= 0 then raise exception 'The sale price must be greater than zero'; end if;
  if v_costs < 0 then raise exception 'Transaction costs cannot be negative'; end if;
  v_cash := erp.bill_cash(v.company_id, coalesce(p->>'cash_account_no', ''));
  st := erp.fa_state(v.id);
  v_res := v_price - v_costs - (st->>'carrying')::numeric;                -- + beneficio · − pérdida
  v_lines := jsonb_build_array(jsonb_build_object('a', v_cash.id, 'd', v_price - v_costs));
  if (st->>'impairment')::numeric <> 0 then
    select * into v_imp from erp.fa_impairment_accounts(v);
    v_lines := v_lines || jsonb_build_object('a', v_imp.allowance, 'd', (st->>'impairment')::numeric);
  end if;
  v_lines := v_lines || jsonb_build_object('a', v.account_id, 'c', (st->>'gross')::numeric);
  if (st->>'accrued')::numeric <> 0 then
    v_lines := v_lines || jsonb_build_object('a', erp.adjust_account(v.company_id, '546', 'Intereses a corto plazo de valores representativos de deudas'),
                                             'c', (st->>'accrued')::numeric);
  end if;
  if v_res > 0 then
    v_lines := v_lines || jsonb_build_object('a', erp.adjust_account(v.company_id, '766', 'Beneficios en participaciones y valores representativos de deuda'), 'c', v_res);
  elsif v_res < 0 then
    v_lines := v_lines || jsonb_build_object('a', erp.adjust_account(v.company_id, '666', 'Pérdidas en participaciones y valores representativos de deuda'), 'd', -v_res);
  end if;
  select * into v_e from erp.bill_post(v.company_id, v_date, 'Venta de ' || v.name, v.code, v_lines);
  insert into erp.financial_asset_events (asset_id, company_id, kind, event_date, amount, gross_change, accrued_change, impairment_change,
                                          cash, pnl, entry_id, detail)
  values (v.id, v.company_id, 'sale', v_date, v_price, -(st->>'gross')::numeric, -(st->>'accrued')::numeric, -(st->>'impairment')::numeric,
          v_price - v_costs, v_res, v_e.entry_id,
          jsonb_build_object('costs', v_costs, 'carrying', (st->>'carrying')::numeric, 'result', v_res, 'cash_account_id', v_cash.id));
  update erp.financial_assets set status = 'sold', sold_date = v_date where id = v.id;
  return v_e.entry_no;
end $function$
;
