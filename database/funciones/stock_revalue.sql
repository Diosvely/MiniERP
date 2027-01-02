-- =====================================================================
-- erp.stock_revalue · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex 0137_errors_estimates_related 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_revalue(p_material uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_last record; v_co uuid;
begin
  select company_id into v_co from erp.materials where id = p_material;
  with v as (select * from erp.stock_valuate(p_material))
  update erp.stock_moves m set qty = v.qty, unit_cost = v.unit_cost, amount = v.amount, balance_qty = v.balance_qty,
    balance_value = v.balance_value, avg_cost = v.avg_cost, lots = v.lots, spent_amount = v.spent   -- 0166
  from v where v.move_id = m.id;
  delete from erp.stock_lots where material_id = p_material;
  select v.* into v_last from erp.stock_valuate(p_material) with ordinality v order by v.ordinality desc limit 1;   -- 0137
  if found and v_last.method = 'fifo' then
    insert into erp.stock_lots (company_id, material_id, move_id, lot_date, unit_cost, qty_in, qty_left)
    select v_co, p_material, nullif(l->>'move_id', '')::uuid, (l->>'date')::date, (l->>'cost')::numeric,
           (l->>'qty_in')::numeric, (l->>'qty')::numeric
    from jsonb_array_elements(v_last.state) l;
  end if;
end $function$
;
