-- =====================================================================
-- erp.stock_rows · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex 0121_job_order_costing 0137_errors_estimates_related 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_rows(p_material uuid, p_method text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('n', v.n, 'id', v.move_id, 'date', v.move_date, 'kind', v.kind, 'method', v.method,
           'qty_input', m.qty_input, 'qty', v.qty, 'unit_cost', v.unit_cost, 'amount', v.amount,
           'balance_qty', v.balance_qty, 'balance_value', v.balance_value, 'avg_cost', v.avg_cost,
           'lots', v.lots, 'state', v.state, 'center', c.code, 'center_name', c.name, 'center_name_en', c.name_en,
           'spent', v.spent, 'credit_of', m.credit_of, 'credit_of_ext', ci.external_document_no, 'return_of', m.return_of, 'return_of_date', ri.move_date, 'order_id', m.order_id, 'order', (select w.code from erp.work_orders w where w.id = m.order_id), 'note', m.note,
           'invoice_id', m.invoice_id, 'invoice_no', i.invoice_no, 'invoice_ext', i.external_document_no,
           'returnable', case when m.kind = 'issue' then m.qty_input - coalesce((select sum(x.qty_input) from erp.stock_moves x where x.return_of = m.id), 0) end)
           order by v.n), '[]')
  from (select row_number() over () as n, s.* from erp.stock_valuate(p_material, p_method) s) v
  left join erp.stock_moves m on m.id = v.move_id   -- 0137: la fila del cambio de criterio no es un movimiento
  left join erp.cost_centers c on c.id = m.center_id
  left join erp.stock_moves ri on ri.id = m.return_of
  left join erp.invoices i on i.id = m.invoice_id
  left join erp.stock_moves cm on cm.id = m.credit_of   -- 0166: la compra a la que corresponde el abono
  left join erp.invoices ci on ci.id = cm.invoice_id;
$function$
;
