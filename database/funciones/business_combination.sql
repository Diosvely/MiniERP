-- =====================================================================
-- erp.business_combination · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0129_fixed_assets_leasing   →   la vigente es la de 0129_fixed_assets_leasing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.business_combination(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date    date := (p->>'date')::date;
  v_seller  text := btrim(coalesce(p->>'seller', ''));
  pv        jsonb;
  x         jsonb;
  v_acc     erp.gl_accounts;
  v_gw_acc  uuid;
  v_pay     uuid;
  v_lines   jsonb := '[]';
  v_e       record;
  v_cards   jsonb := '[]';
  v_new     record;
  v_gw      record;
  v_life    int;
  v_id      uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register fixed assets in this company'; end if;
  if v_date is null then raise exception 'The date of the purchase is required'; end if;
  if v_seller = '' then raise exception 'Name the business you buy'; end if;
  pv := erp.business_combination_preview(p);
  if (pv->>'goodwill')::numeric < 0 then
    raise exception 'The price (%) is lower than the fair value of the assets (%): that is not goodwill, review the values', pv->>'price', pv->>'assets_total';
  end if;
  v_life := (pv->>'goodwill_life_months')::int;
  if v_life <= 0 then raise exception 'The useful life of the goodwill must be at least one month'; end if;
  for x in select * from jsonb_array_elements(p->'assets') loop
    select * into v_acc from erp.gl_accounts where company_id = v_company and account_no = x->>'asset_account_no' and account_type = 'posting';
    if not found or left(v_acc.account_no, 2) not in ('20', '21', '22') or left(v_acc.account_no, 3) = '204' then
      raise exception 'Choose the account of each asset (20x, 21x or 22x; the goodwill goes alone to 204)';
    end if;
    if coalesce(btrim(x->>'name'), '') = '' or coalesce((x->>'useful_life_months')::int, 0) <= 0 then
      raise exception 'Each asset needs a name and a useful life';
    end if;
    v_lines := v_lines || jsonb_build_object('a', v_acc.id, 'd', round((x->>'fair_value')::numeric, 2));
  end loop;
  v_gw_acc := erp.adjust_account(v_company, '204', 'Fondo de comercio');
  if (pv->>'goodwill')::numeric > 0 then v_lines := v_lines || jsonb_build_object('a', v_gw_acc, 'd', (pv->>'goodwill')::numeric); end if;
  v_pay := case when nullif(btrim(p->>'payable_account_no'), '') is not null
                then erp.loan_account(v_company, p->>'payable_account_no', '523', 'Proveedores de inmovilizado a corto plazo', '^(523|173|57)')
                else erp.adjust_account(v_company, '523', 'Proveedores de inmovilizado a corto plazo') end;
  v_lines := v_lines || jsonb_build_object('a', v_pay, 'c', (pv->>'price')::numeric);
  select * into v_e from erp.bill_post(v_company, v_date, left('Compra del negocio ' || v_seller, 250), 'NEGOCIO', v_lines);
  for x in select * from jsonb_array_elements(p->'assets') loop
    select f.asset_id, f.code into v_new from erp.create_fixed_asset(jsonb_build_object('company_id', v_company, 'name', btrim(x->>'name'),
      'asset_account_no', x->>'asset_account_no', 'cost', x->'fair_value', 'useful_life_months', (x->>'useful_life_months')::int,
      'start_date', v_date, 'acquisition_date', v_date)) f;
    v_cards := v_cards || jsonb_build_object('asset_id', v_new.asset_id, 'code', v_new.code, 'name', btrim(x->>'name'), 'fair_value', x->'fair_value');
  end loop;
  if (pv->>'goodwill')::numeric > 0 then
    select f.asset_id, f.code into v_gw from erp.create_fixed_asset(jsonb_build_object('company_id', v_company,
      'name', left('Fondo de comercio · ' || v_seller, 200), 'asset_account_no', (select account_no from erp.gl_accounts where id = v_gw_acc),
      'cost', pv->'goodwill', 'useful_life_months', v_life, 'start_date', v_date, 'acquisition_date', v_date)) f;
  end if;
  insert into erp.asset_operations (company_id, kind, op_date, description, goodwill_asset_id, entry_ids, data)
  values (v_company, 'business_combination', v_date, 'Compra del negocio ' || v_seller, v_gw.asset_id, array[v_e.entry_id],
          pv || jsonb_build_object('seller', v_seller, 'assets', v_cards, 'goodwill_code', v_gw.code))
  returning id into v_id;
  return pv || jsonb_build_object('operation_id', v_id, 'entry_no', v_e.entry_no, 'assets', v_cards, 'goodwill_code', v_gw.code);
end $function$
;
