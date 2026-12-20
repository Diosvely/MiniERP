-- =====================================================================
-- erp.asset_exchange · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0129_fixed_assets_leasing   →   la vigente es la de 0129_fixed_assets_leasing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.asset_exchange(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  a          erp.fixed_assets;
  pv         jsonb;
  v_date     date := (p->>'date')::date;
  v_comm     boolean;
  v_new_acc  erp.gl_accounts;
  v_old_no   text;
  v_fy       uuid;
  v_catch_e  uuid;
  v_sale     record;
  v_buy      record;
  v_cost     numeric;
  v_res      numeric := 0;
  v_adj      numeric := 0;
  v_lines    jsonb;
  v_e        record;
  v_new      record;
  v_id       uuid;
begin
  if p->'commercial' is null or jsonb_typeof(p->'commercial') <> 'boolean' then
    raise exception 'Say whether the exchange is commercial (do the cash flows of the asset really change?)';
  end if;
  v_comm := (p->>'commercial')::boolean;
  select * into a from erp.fixed_assets where id = (p->>'asset_id')::uuid for update;
  if not found then raise exception 'Asset not found'; end if;
  if not erp.can_write(a.company_id) then raise exception 'No permission to register fixed assets in this company'; end if;
  pv := erp.asset_exchange_preview(p);
  if exists (select 1 from erp.asset_events x where x.asset_id = a.id and x.event_date >= v_date) then
    raise exception 'Asset % has a later impairment or adjustment', a.code;
  end if;
  if exists (select 1 from erp.asset_depreciations d where d.asset_id = a.id and d.period_end >= v_date) then
    raise exception 'Asset % is already depreciated after %: cancel that depreciation first', a.code, v_date - 1;
  end if;
  if coalesce(btrim(p->>'new_name'), '') = '' then raise exception 'The asset received needs a name'; end if;
  if coalesce((p->>'useful_life_months')::int, 0) <= 0 then raise exception 'The useful life must be at least one month'; end if;
  select * into v_new_acc from erp.gl_accounts where company_id = a.company_id and account_no = p->>'new_asset_account_no' and account_type = 'posting';
  if not found or left(v_new_acc.account_no, 2) not in ('20', '21', '22') or left(v_new_acc.account_no, 3) in ('210', '220') then
    raise exception 'Choose the account of the asset received (20x, 21x or 22x, not land)';
  end if;
  if v_new_acc.id = a.asset_account_id then
    raise exception 'The asset received needs its own account (not % of the asset handed over)', v_new_acc.account_no;
  end if;
  v_old_no := (select account_no from erp.gl_accounts where id = a.asset_account_id);
  v_cost := case when v_comm then (pv#>>'{commercial,cost}')::numeric else (pv#>>'{non_commercial,cost}')::numeric end;
  if v_comm then v_res := (pv#>>'{commercial,result}')::numeric;
  else v_adj := v_cost - (pv->>'fair_value_given')::numeric - (pv->>'cash_paid')::numeric; v_res := (pv#>>'{non_commercial,loss}')::numeric;
  end if;

  -- (1) La amortización del entregado hasta el día anterior
  if (pv->>'catch_up')::numeric > 0 then
    select id into v_fy from erp.fiscal_years where company_id = a.company_id and (v_date - 1) between starting_date and ending_date;
    if v_fy is null then raise exception 'No fiscal year for date %', v_date - 1; end if;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
    values (a.company_id, v_fy, v_date - 1, left('Amortización hasta la permuta · ' || a.code || ' · ' || a.name, 250)) returning id into v_catch_e;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
      (v_catch_e, a.company_id, 1, a.expense_account_id, (pv->>'catch_up')::numeric, 0, 'Amortización hasta la permuta'),
      (v_catch_e, a.company_id, 2, a.depreciation_account_id, 0, (pv->>'catch_up')::numeric, 'Amortización hasta la permuta');
    insert into erp.asset_depreciations (asset_id, company_id, period_end, amount, entry_id)
    values (a.id, a.company_id, v_date - 1, (pv->>'catch_up')::numeric, v_catch_e);
    perform set_config('erp.asset_engine', 'on', true);
    perform erp.post_entry(v_catch_e);
    perform set_config('erp.asset_engine', 'off', true);
  end if;

  -- (2) y (3) Las dos operaciones de IGIC / IVA: la entrega y la compra
  select * into v_sale from erp.post_invoice(jsonb_build_object('company_id', a.company_id, 'invoice_type', 'sale', 'document_kind', 'invoice',
    'partner_id', p->'debtor_id', 'invoice_date', v_date, 'description', left('Permuta · entrega de ' || a.code || ' · ' || a.name, 250),
    'lines', jsonb_build_array(jsonb_build_object('account_no', v_old_no, 'amount', pv->'fair_value_given', 'tax_code', pv->>'tax_code',
                                                  'description', 'Entrega en permuta · ' || a.name))));
  select * into v_buy from erp.post_invoice(jsonb_build_object('company_id', a.company_id, 'invoice_type', 'purchase', 'document_kind', 'invoice',
    'partner_id', p->'creditor_id', 'invoice_date', v_date, 'external_document_no', coalesce(nullif(btrim(p->>'external_document_no'), ''), 'PERMUTA-' || a.code),
    'description', left('Permuta · compra de ' || btrim(p->>'new_name'), 250),
    'lines', jsonb_build_array(jsonb_build_object('account_no', v_new_acc.account_no,
                                                  'amount', (pv->>'fair_value_given')::numeric + (pv->>'cash_paid')::numeric,
                                                  'tax_code', pv->>'tax_code', 'description', btrim(p->>'new_name')))));

  -- (4) La permuta: se cancela lo que queda del entregado y sale el resultado (comercial) o se ajusta el coste del recibido
  v_lines := jsonb_build_array(jsonb_build_object('a', a.depreciation_account_id, 'd', (pv->>'accumulated')::numeric));
  if (pv->>'impairment')::numeric > 0 then
    v_lines := v_lines || jsonb_build_object('a', erp.asset_impairment_account(a.company_id, v_old_no, 'allowance'), 'd', (pv->>'impairment')::numeric);
  end if;
  if v_adj > 0 then v_lines := v_lines || jsonb_build_object('a', v_new_acc.id, 'd', v_adj); end if;
  if v_res < 0 then v_lines := v_lines || jsonb_build_object('a', erp.asset_result_account(a.company_id, v_old_no, v_res), 'd', -v_res); end if;
  v_lines := v_lines || jsonb_build_object('a', a.asset_account_id, 'c', a.cost - (pv->>'fair_value_given')::numeric);
  if v_adj < 0 then v_lines := v_lines || jsonb_build_object('a', v_new_acc.id, 'c', -v_adj); end if;
  if v_res > 0 then v_lines := v_lines || jsonb_build_object('a', erp.asset_result_account(a.company_id, v_old_no, v_res), 'c', v_res); end if;
  -- si el valor razonable supera el coste, la cuenta del entregado queda al Debe
  if a.cost - (pv->>'fair_value_given')::numeric < 0 then
    v_lines := (select jsonb_agg(case when (x->>'a')::uuid = a.asset_account_id and x ? 'c'
                                      then jsonb_build_object('a', a.asset_account_id, 'd', -(x->>'c')::numeric) else x end)
                from jsonb_array_elements(v_lines) x);
  end if;
  perform set_config('erp.asset_engine', 'on', true);
  select * into v_e from erp.bill_post(a.company_id, v_date,
    'Permuta ' || case when v_comm then 'comercial' else 'no comercial' end || ' · ' || a.code || ' por ' || btrim(p->>'new_name'),
    a.code, v_lines);
  perform set_config('erp.asset_engine', 'off', true);
  update erp.fixed_assets set status = 'disposed', disposal_date = v_date, disposal_price = (pv->>'fair_value_given')::numeric,
                              disposal_invoice_id = v_sale.invoice_id, disposal_entry_id = v_e.entry_id
  where id = a.id;

  -- El bien recibido: su ficha, con la factura de la compra
  select f.asset_id, f.code into v_new from erp.create_fixed_asset(jsonb_build_object('company_id', a.company_id, 'name', btrim(p->>'new_name'),
    'asset_account_no', v_new_acc.account_no, 'cost', v_cost, 'residual_value', coalesce(nullif(p->>'residual_value', '')::numeric, 0),
    'useful_life_months', (p->>'useful_life_months')::int, 'start_date', v_date, 'acquisition_date', v_date,
    'invoice_id', v_buy.invoice_id, 'class_code', nullif(p->>'class_code', ''))) f;

  insert into erp.asset_operations (company_id, kind, op_date, description, given_asset_id, received_asset_id, sale_invoice_id,
                                    purchase_invoice_id, entry_ids, data)
  values (a.company_id, 'exchange', v_date, 'Permuta de ' || a.code || ' por ' || btrim(p->>'new_name'), a.id, v_new.asset_id,
          v_sale.invoice_id, v_buy.invoice_id, array_remove(array[v_catch_e, v_e.entry_id], null),
          pv || jsonb_build_object('chosen', case when v_comm then 'commercial' else 'non_commercial' end, 'received_cost', v_cost,
                                   'result', v_res, 'cost_adjustment', v_adj))
  returning id into v_id;
  return pv || jsonb_build_object('operation_id', v_id, 'chosen', case when v_comm then 'commercial' else 'non_commercial' end,
    'received_cost', v_cost, 'result', v_res, 'entry_no', v_e.entry_no, 'new_asset_code', v_new.code,
    'sale_invoice_no', v_sale.invoice_no, 'purchase_invoice_no', v_buy.invoice_no);
end $function$
;
