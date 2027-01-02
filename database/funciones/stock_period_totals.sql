-- =====================================================================
-- erp.stock_period_totals · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex 0137_errors_estimates_related 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_period_totals(p_rows jsonb, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  with r as (select x, (x->>'date')::date as d, x->>'kind' as k, (x->>'amount')::numeric as a, (x->>'qty')::numeric as q,
                    coalesce((x->>'spent')::numeric, 0) as s   -- 0166
             from jsonb_array_elements(coalesce(p_rows, '[]')) x),
  op as (select x from r where d < p_from or (d = p_from and k = 'method_change')   -- 0137: el cambio de criterio, en el saldo inicial
         order by d desc, (x->>'n')::int desc limit 1),
  cl as (select x from r where d <= p_to order by d desc, (x->>'n')::int desc limit 1)
  select jsonb_build_object(
    'opening_qty', coalesce((select (x->>'balance_qty')::numeric from op), 0),
    'opening_value', coalesce((select (x->>'balance_value')::numeric from op), 0),
    -- 0166: las compras, ya sin los abonos del proveedor. Un abono baja el almacén (amount) y, por lo ya gastado, el consumo (spent)
    'purchases', coalesce((select sum(case k when 'purchase' then a else -a - s end) from r where d between p_from and p_to and k in ('purchase', 'vendor_return', 'price')), 0),
    'credits', coalesce((select sum(a + s) from r where d between p_from and p_to and k in ('vendor_return', 'price')), 0),
    'spent', coalesce((select sum(s) from r where d between p_from and p_to and k in ('vendor_return', 'price')), 0),
    'purchases_qty', coalesce((select sum(q) from r where d between p_from and p_to and k in ('purchase', 'vendor_return')), 0),
    'issues', coalesce((select sum(a) from r where d between p_from and p_to and k = 'issue'), 0),
    'returns', coalesce((select sum(a) from r where d between p_from and p_to and k = 'return'), 0),
    'consumption', coalesce((select sum(case k when 'issue' then a else -a end) from r where d between p_from and p_to and k in ('issue', 'return')), 0),
    'consumption_qty', coalesce((select sum(-q) from r where d between p_from and p_to and k in ('issue', 'return')), 0),
    'differences', coalesce((select sum(case when q < 0 then a else -a end) from r where d between p_from and p_to and k = 'count'), 0),
    'differences_qty', coalesce((select sum(q) from r where d between p_from and p_to and k = 'count'), 0),
    'closing_qty', coalesce((select (x->>'balance_qty')::numeric from cl), 0),
    'closing_value', coalesce((select (x->>'balance_value')::numeric from cl), 0));
$function$
;
