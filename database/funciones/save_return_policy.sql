-- =====================================================================
-- erp.save_return_policy · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_return_policy(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_from date := nullif(btrim(p->>'valid_from'), '')::date;
  v_rate numeric := nullif(btrim(p->>'return_rate'), '')::numeric;
  v_cost numeric := nullif(btrim(p->>'cost_pct'), '')::numeric;
  v_resale numeric := nullif(btrim(p->>'resale_pct'), '')::numeric;
  f erp.goods_families; o erp.return_policies; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  f := erp.goods_family(v_company, p->>'family');
  if f.id is null then raise exception 'Unknown family: %', p->>'family'; end if;
  if v_from is null then raise exception 'Choose the date from which the policy applies'; end if;
  if v_rate is null or v_rate < 0 or v_rate > 100 then raise exception 'The return rate is a percentage from 0 to 100'; end if;
  v_cost := coalesce(v_cost, 100 - f.target_margin);
  if v_cost < 0 or v_cost > 100 then raise exception 'The cost is a percentage of the price from 0 to 100'; end if;
  if v_resale is null or v_resale < 0 or v_resale > 100 then raise exception 'The resalable share is a percentage from 0 to 100'; end if;
  select * into o from erp.return_policies where family_id = f.id order by valid_from limit 1;   -- las cuentas del canal no cambian
  if o.id is null then
    o.liability_account_id := erp.retail_account(v_company, p->>'liability_account_no', '4999', left('Pasivo por reembolso · ' || f.name, 60));
    o.returns_account_id := erp.retail_account(v_company, p->>'returns_account_no', '708', left('Devoluciones de ventas · ' || f.name, 60));
    o.right_account_id := erp.retail_account(v_company, p->>'right_account_no', '300', left('Derecho a recuperar mercancía · ' || f.name, 60));
    perform erp.assign_like_sales(f.id, o.returns_account_id);
  end if;
  insert into erp.return_policies (company_id, family_id, valid_from, return_rate, cost_pct, resale_pct, liability_account_id, returns_account_id, right_account_id)
  values (v_company, f.id, v_from, round(v_rate, 2), round(v_cost, 2), round(v_resale, 2), o.liability_account_id, o.returns_account_id, o.right_account_id)
  on conflict (family_id, valid_from) do update set return_rate = excluded.return_rate, cost_pct = excluded.cost_pct, resale_pct = excluded.resale_pct
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'family', f.code, 'valid_from', v_from, 'return_rate', round(v_rate, 2));
end $function$
;
