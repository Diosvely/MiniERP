-- =====================================================================
-- erp.save_goods_family · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_goods_family(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code    text := upper(btrim(p->>'code'));
  v_name    text := btrim(p->>'name');
  v_margin  numeric := nullif(btrim(p->>'target_margin'), '')::numeric;
  v_tax     text := upper(btrim(p->>'tax_code'));
  v_days    int := coalesce(nullif(btrim(p->>'payment_days'), '')::int, 60);
  v_tt      text;
  v_id      uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Family code: up to 8 letters or digits'; end if;
  if nullif(v_name, '') is null then raise exception 'Name the family'; end if;
  if v_margin is null or v_margin < 0 or v_margin >= 100 then raise exception 'The target margin is a percentage from 0 to 99.99'; end if;
  if v_days < 0 or v_days > 60 then
    raise exception 'Payment days from 0 to 60 (Law 3/2004: 60 days at most; Law 7/1996, art. 17.3: 30 days for perishable food)';
  end if;
  select case when tax_territory = 'canary_islands' then 'IGIC' else 'VAT' end into v_tt from erp.companies where id = v_company;
  if not exists (select 1 from erp.tax_codes t where t.code = v_tax and t.tax_type = v_tt) then
    raise exception 'Choose a % rate for the family', v_tt;
  end if;
  insert into erp.goods_families (company_id, code, name, name_en, stock_account_id, purchase_account_id, sales_account_id,
                                  variation_account_id, rebate_account_id, target_margin, tax_code, payment_days, sort)
  values (v_company, v_code, v_name, nullif(btrim(p->>'name_en'), ''),
          erp.retail_account(v_company, p->>'stock_account_no', '300', 'Mercaderías · ' || v_name),
          erp.retail_account(v_company, p->>'purchase_account_no', '600', 'Compras · ' || v_name),
          erp.retail_account(v_company, p->>'sales_account_no', case when btrim(p->>'sales_account_no') like '705%' then '705' else '700' end, 'Ventas · ' || v_name),
          erp.retail_account(v_company, p->>'variation_account_no', '610', 'Variación de existencias · ' || v_name),
          case when nullif(btrim(p->>'rebate_account_no'), '') is not null
               then erp.retail_account(v_company, p->>'rebate_account_no', '609', 'Rappels por compras · ' || v_name) end,
          round(v_margin, 2), v_tax, v_days, coalesce(nullif(btrim(p->>'sort'), '')::int, 0))
  on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en,
    target_margin = excluded.target_margin, tax_code = excluded.tax_code, payment_days = excluded.payment_days,
    sort = excluded.sort, rebate_account_id = coalesce(excluded.rebate_account_id, erp.goods_families.rebate_account_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'code', v_code);
end $function$
;
