-- =====================================================================
-- erp.fa_year_end · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_year_end(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date    date := (p->>'date')::date;
  a         erp.financial_assets;
  st        jsonb;
  val       jsonb;
  ic        jsonb;
  v_fv      numeric;
  v_rec     numeric;
  v_diff    numeric;
  v_entry   uuid;
  v_imp     record;
  v_out     jsonb := '[]';
  v_name    text;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_date is null then raise exception 'The date is required'; end if;
  for a in select * from erp.financial_assets where company_id = v_company and status = 'active' and purchase_date <= v_date
           order by purchase_date, code for update loop
    select x into val from jsonb_array_elements(coalesce(p->'values', '[]')) x where x->>'asset_id' = a.id::text;
    if exists (select 1 from erp.financial_asset_events e where e.asset_id = a.id and e.event_date > v_date) then
      raise exception 'The date cannot be earlier than the last step of the asset (%)', a.code;
    end if;
    st := erp.fa_state(a.id, v_date);

    if a.category = 'amortized_cost' then
      if not exists (select 1 from erp.financial_asset_events e where e.asset_id = a.id and e.kind = 'interest' and e.event_date = v_date) then
        ic := erp.fa_interest_calc(a.id, v_date);
        if (ic->>'interest')::numeric <> 0 then
          select entry_id into v_entry from erp.bill_post(a.company_id, v_date, 'Intereses por el tipo efectivo de ' || a.name, a.code, jsonb_build_array(
            jsonb_build_object('a', erp.adjust_account(a.company_id, '546', 'Intereses a corto plazo de valores representativos de deudas'), 'd', (ic->>'coupon')::numeric),
            jsonb_build_object('a', a.account_id, 'd', (ic->>'to_investment')::numeric),
            jsonb_build_object('a', erp.adjust_account(a.company_id, '761', 'Ingresos de valores representativos de deuda'), 'c', (ic->>'interest')::numeric)));
        else
          v_entry := null;
        end if;
        insert into erp.financial_asset_events (asset_id, company_id, kind, event_date, amount, gross_change, accrued_change, pnl, entry_id, detail)
        values (a.id, a.company_id, 'interest', v_date, (ic->>'interest')::numeric, (ic->>'to_investment')::numeric, (ic->>'coupon')::numeric,
                (ic->>'interest')::numeric, v_entry, ic);
        v_out := v_out || jsonb_build_object('code', a.code, 'step', 'interest', 'amount', (ic->>'interest')::numeric,
                                             'coupon', (ic->>'coupon')::numeric, 'to_investment', (ic->>'to_investment')::numeric);
        st := erp.fa_state(a.id, v_date);
      end if;
      v_rec := nullif(val->>'recoverable', '')::numeric;
    elsif a.category = 'trading' then
      if exists (select 1 from erp.financial_asset_events e where e.asset_id = a.id and e.kind = 'fair_value' and e.event_date = v_date) then continue; end if;
      v_fv := round(coalesce(nullif(val->>'fair_value', '')::numeric, nullif(val->>'unit_price', '')::numeric * a.quantity), 2);
      if v_fv is null or v_fv < 0 then raise exception 'Give the fair value of % at %', a.code, v_date; end if;
      v_diff := v_fv - (st->>'gross')::numeric;
      v_entry := null;
      if v_diff > 0 then
        select entry_id into v_entry from erp.bill_post(a.company_id, v_date, 'Valor razonable de ' || a.name || ' (beneficio)', a.code, jsonb_build_array(
          jsonb_build_object('a', a.account_id, 'd', v_diff),
          jsonb_build_object('a', erp.adjust_account(a.company_id, '763', 'Beneficios por valoración de instrumentos financieros por su valor razonable'), 'c', v_diff)));
      elsif v_diff < 0 then
        select entry_id into v_entry from erp.bill_post(a.company_id, v_date, 'Valor razonable de ' || a.name || ' (pérdida)', a.code, jsonb_build_array(
          jsonb_build_object('a', erp.adjust_account(a.company_id, '663', 'Pérdidas por valoración de instrumentos financieros por su valor razonable'), 'd', -v_diff),
          jsonb_build_object('a', a.account_id, 'c', -v_diff)));
      end if;
      insert into erp.financial_asset_events (asset_id, company_id, kind, event_date, amount, gross_change, pnl, entry_id, detail)
      values (a.id, a.company_id, 'fair_value', v_date, v_fv, v_diff, v_diff, v_entry,
              jsonb_build_object('fair_value', v_fv, 'previous', (st->>'gross')::numeric, 'unit_price', val->'unit_price'));
      v_out := v_out || jsonb_build_object('code', a.code, 'step', 'fair_value', 'amount', v_diff, 'fair_value', v_fv);
      continue;
    else
      v_rec := nullif(val->>'recoverable', '')::numeric;
    end if;

    -- Deterioro (coste, y coste amortizado si se da el valor actual de los flujos esperados)
    if exists (select 1 from erp.financial_asset_events e where e.asset_id = a.id and e.kind = 'impairment' and e.event_date = v_date) then continue; end if;
    if a.category = 'amortized_cost' and v_rec is null then continue; end if;
    v_rec := round(coalesce(v_rec, (st->>'carrying')::numeric), 2);
    if v_rec < 0 then raise exception 'The recoverable amount cannot be negative'; end if;
    v_diff := (st->>'carrying')::numeric - v_rec;                                   -- + deterioro · − reversión
    if v_diff < 0 then v_diff := -least(-v_diff, (st->>'impairment')::numeric); end if;  -- la reversión, como mucho lo deteriorado
    v_entry := null;
    if v_diff <> 0 then
      select * into v_imp from erp.fa_impairment_accounts(a);
      v_name := case when v_diff > 0 then 'Deterioro de ' else 'Reversión del deterioro de ' end || a.name;
      select entry_id into v_entry from erp.bill_post(a.company_id, v_date, v_name, a.code, case when v_diff > 0 then
        jsonb_build_array(jsonb_build_object('a', v_imp.loss, 'd', v_diff), jsonb_build_object('a', v_imp.allowance, 'c', v_diff))
      else
        jsonb_build_array(jsonb_build_object('a', v_imp.allowance, 'd', -v_diff), jsonb_build_object('a', v_imp.reversal, 'c', -v_diff))
      end);
    end if;
    insert into erp.financial_asset_events (asset_id, company_id, kind, event_date, amount, impairment_change, pnl, entry_id, detail)
    values (a.id, a.company_id, 'impairment', v_date, v_rec, v_diff, -v_diff, v_entry,
            jsonb_build_object('recoverable', v_rec, 'carrying', (st->>'carrying')::numeric));
    v_out := v_out || jsonb_build_object('code', a.code, 'step', 'impairment', 'amount', v_diff, 'recoverable', v_rec);
  end loop;
  return jsonb_build_object('date', v_date, 'steps', v_out);
end $function$
;
