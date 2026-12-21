-- =====================================================================
-- erp.online_kpis · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.online_kpis(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_from date; v_to date; d jsonb; v_ch jsonb; v_orders numeric; v_product numeric; v_shipping numeric; v_expected numeric; v_actual numeric;
  v_ship_cost numeric; v_comm numeric; v_contrib numeric; v_net numeric; v_result numeric; v_com_acc text[];
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  d := erp.departmental_pl(p_company, p_year, p_month);
  with s as (
    select ad.department_id, sum(l.orders) as orders, sum(l.base) as product, sum(l.shipping) as shipping
    from erp.daily_sales_lines l join erp.daily_sales ds on ds.id = l.daily_sales_id join erp.goods_families f on f.id = l.family_id
    left join erp.account_departments ad on ad.company_id = p_company and ad.gl_account_id = f.sales_account_id
    where ds.company_id = p_company and ds.sale_date between v_from and v_to group by ad.department_id),
  c as (
    select dp.code, dp.name, dp.name_en, dp.sort, coalesce(s.orders, 0) as orders, (x->>'revenue')::numeric as revenue, (x->>'result')::numeric as contribution
    from erp.departments dp join jsonb_array_elements(d->'departments') x on x->>'code' = dp.code left join s on s.department_id = dp.id
    where dp.company_id = p_company and dp.kind = 'operating' and exists (select 1 from erp.goods_families f join erp.account_departments ad
      on ad.gl_account_id = f.sales_account_id where f.company_id = p_company and ad.department_id = dp.id))
  select (select coalesce(sum(orders), 0) from s), (select coalesce(sum(product), 0) from s), (select coalesce(sum(shipping), 0) from s),
         (select coalesce(sum(contribution), 0) from c),
         (select coalesce(jsonb_agg(jsonb_build_object('code', c.code, 'name', c.name, 'name_en', c.name_en, 'orders', c.orders, 'revenue', c.revenue,
            'contribution', c.contribution, 'per_order', erp.contribution_per_order(c.contribution, c.orders)) order by c.sort, c.code), '[]'::jsonb) from c)
    into v_orders, v_product, v_shipping, v_contrib, v_ch;
  select coalesce(sum(x.expected), 0), coalesce(sum(x.actual), 0) into v_expected, v_actual from erp.return_figures(p_company, p_year, p_month) x;
  select coalesce(array_agg(g.account_no), '{}') into v_com_acc from erp.payment_intermediaries i join erp.gl_accounts g on g.id = i.commission_account_id
  where i.company_id = p_company;
  -- envío y aduanas (624 y 623 que no sea la comisión de un intermediario) y comisiones (626 y la 623 de los intermediarios), solo
  -- en los departamentos que venden
  select coalesce(sum((l->>'cost')::numeric) filter (where l->>'account_no' ~ '^624' or (l->>'account_no' ~ '^623' and l->>'account_no' <> all (v_com_acc))), 0),
         coalesce(sum((l->>'cost')::numeric) filter (where l->>'account_no' ~ '^626' or l->>'account_no' = any (v_com_acc)), 0)
    into v_ship_cost, v_comm from jsonb_array_elements(d->'departments') x, jsonb_array_elements(x->'lines') l where x->>'kind' = 'operating';
  v_net := (d#>>'{totals,operating_revenue}')::numeric; v_result := (d#>>'{totals,result}')::numeric;
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', v_to - v_from + 1, 'template', 'online', 'counted', true,
    'facts', jsonb_build_object('orders', v_orders, 'product', v_product, 'shipping', v_shipping, 'net_revenue', v_net, 'result', v_result, 'channels', v_ch),
    'kpis', jsonb_build_array(
      jsonb_build_object('code', 'orders', 'unit', 'count', 'value', v_orders, 'parts', jsonb_build_object('days', v_to - v_from + 1), 'channels', v_ch),
      jsonb_build_object('code', 'avg_order', 'unit', 'eur', 'value', case when v_orders > 0 then round((v_product + v_shipping) / v_orders, 2) end,
        'parts', jsonb_build_object('product', v_product, 'shipping', v_shipping, 'orders', v_orders)),
      jsonb_build_object('code', 'return_expected', 'unit', 'pct', 'value', case when v_product > 0 then round(v_expected / v_product * 100, 2) end,
        'parts', jsonb_build_object('expected', v_expected, 'product', v_product)),
      jsonb_build_object('code', 'return_actual', 'unit', 'pct', 'value', case when v_product > 0 then round(v_actual / v_product * 100, 2) end,
        'parts', jsonb_build_object('actual', v_actual, 'product', v_product)),
      jsonb_build_object('code', 'shipping_per_order', 'unit', 'eur', 'value', case when v_orders > 0 then round(v_ship_cost / v_orders, 2) end,
        'parts', jsonb_build_object('shipping_cost', v_ship_cost, 'orders', v_orders)),
      jsonb_build_object('code', 'contribution_per_order', 'unit', 'eur', 'value', erp.contribution_per_order(v_contrib, v_orders),
        'parts', jsonb_build_object('contribution', v_contrib, 'orders', v_orders), 'channels', v_ch),
      jsonb_build_object('code', 'online_fees', 'unit', 'pct', 'value', case when v_product > 0 then round(v_comm / v_product * 100, 2) end,
        'parts', jsonb_build_object('fees', v_comm, 'product', v_product)),
      jsonb_build_object('code', 'result_on_revenue', 'unit', 'pct', 'value', case when v_net > 0 then round(v_result / v_net * 100, 2) end,
        'parts', jsonb_build_object('result', v_result, 'net_revenue', v_net))));
end $function$
;
