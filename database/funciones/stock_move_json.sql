-- =====================================================================
-- erp.stock_move_json · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_move_json(p_move uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object('id', m.id, 'date', m.move_date, 'kind', m.kind, 'material', ma.code, 'qty_input', m.qty_input,
    'qty', m.qty, 'unit_cost', m.unit_cost, 'amount', m.amount, 'balance_qty', m.balance_qty, 'balance_value', m.balance_value,
    'avg_cost', m.avg_cost, 'center', c.code, 'return_of', m.return_of, 'invoice_id', m.invoice_id, 'note', m.note, 'lots', m.lots, 'spent', m.spent_amount, 'credit_of', m.credit_of)
  from erp.stock_moves m join erp.materials ma on ma.id = m.material_id left join erp.cost_centers c on c.id = m.center_id
  where m.id = p_move;
$function$
;
