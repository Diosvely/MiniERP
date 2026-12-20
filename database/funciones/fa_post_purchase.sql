-- =====================================================================
-- erp.fa_post_purchase · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_post_purchase(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code    text := btrim(coalesce(p->>'code', ''));
  v_name    text := btrim(coalesce(p->>'name', ''));
  v_ins     text := p->>'instrument';
  v_cat     text := p->>'category';
  v_date    date := (p->>'purchase_date')::date;
  v_qty     numeric := nullif(p->>'quantity', '')::numeric;
  v_price   numeric := round(coalesce(nullif(p->>'price', '')::numeric, nullif(p->>'unit_price', '')::numeric * nullif(p->>'quantity', '')::numeric), 2);
  v_costs   numeric := round(coalesce(nullif(p->>'costs', '')::numeric, 0), 2);
  v_nom     numeric := nullif(p->>'nominal', '')::numeric;
  v_cpn     numeric := nullif(p->>'coupon_rate', '')::numeric;
  v_mat     date := nullif(p->>'maturity_date', '')::date;
  v_cash    erp.gl_accounts;
  v_acc     uuid;
  v_init    numeric;
  v_rate    numeric;
  v_id      uuid;
  v_e       record;
  v_lines   jsonb;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code = '' or v_name = '' then raise exception 'The financial asset needs a code and a name'; end if;
  if v_ins not in ('equity', 'debt') then raise exception 'Unknown instrument: %', coalesce(v_ins, '—'); end if;
  if v_cat not in ('trading', 'amortized_cost', 'cost') then raise exception 'Unknown category: %', coalesce(v_cat, '—'); end if;
  if v_date is null then raise exception 'The date is required'; end if;
  if v_price is null or v_price <= 0 then raise exception 'The purchase price must be greater than zero'; end if;
  if v_costs < 0 then raise exception 'Transaction costs cannot be negative'; end if;
  if exists (select 1 from erp.financial_assets where company_id = v_company and code = v_code) then
    raise exception 'There is already a financial asset with code %', v_code;
  end if;
  if v_ins = 'equity' then v_nom := null; v_cpn := null; v_mat := null; end if;
  if v_cat = 'amortized_cost' then
    if v_nom is null or v_nom <= 0 or v_cpn is null or v_cpn < 0 or v_mat is null then
      raise exception 'A bond at amortized cost needs its nominal, coupon and maturity';
    end if;
  end if;
  v_cash := erp.bill_cash(v_company, coalesce(p->>'cash_account_no', ''));
  v_acc := erp.fa_account(v_company, v_ins, v_cat, v_date, v_mat);
  -- 2.1.1 y 2.3.1: precio + costes (criterio del ERP) · 2.2.1: en los de negociar, los costes a la PyG
  v_init := case when v_cat = 'trading' then v_price else v_price + v_costs end;
  if v_cat = 'amortized_cost' then
    v_rate := erp.fa_effective_rate(v_init, v_nom, v_cpn, erp.fa_years(v_date, v_mat));
  end if;
  v_lines := jsonb_build_array(jsonb_build_object('a', v_acc, 'd', v_init));
  if v_cat = 'trading' and v_costs > 0 then
    v_lines := v_lines || jsonb_build_object('a', erp.adjust_account(v_company, '669', 'Otros gastos financieros'), 'd', v_costs);
  end if;
  v_lines := v_lines || jsonb_build_object('a', v_cash.id, 'c', v_price + v_costs);
  select * into v_e from erp.bill_post(v_company, v_date, 'Compra de ' || v_name, v_code, v_lines);
  insert into erp.financial_assets (company_id, code, name, instrument, category, purchase_date, quantity, price, costs, nominal,
                                    coupon_rate, maturity_date, initial_value, effective_rate, account_id, purchase_entry_id)
  values (v_company, v_code, v_name, v_ins, v_cat, v_date, v_qty, v_price, v_costs, v_nom, v_cpn, v_mat, v_init, v_rate, v_acc, v_e.entry_id)
  returning id into v_id;
  insert into erp.financial_asset_events (asset_id, company_id, kind, event_date, amount, gross_change, cash, pnl, entry_id, detail)
  values (v_id, v_company, 'purchase', v_date, v_price, v_init, -(v_price + v_costs),
          case when v_cat = 'trading' then -v_costs else 0 end, v_e.entry_id,
          jsonb_build_object('costs', v_costs, 'costs_to_pl', v_cat = 'trading', 'cash_account_id', v_cash.id));
  return v_id;
end $function$
;
