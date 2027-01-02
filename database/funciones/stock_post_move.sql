-- =====================================================================
-- erp.stock_post_move · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex 0121_job_order_costing 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_post_move(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_kind text := p->>'kind';
  v_date date := nullif(p->>'date', '')::date;
  v_qty numeric := round((p->>'qty')::numeric, 3);
  v_amount numeric;
  v_mat erp.materials; v_center erp.cost_centers; v_issue erp.stock_moves;
  v_bal numeric; v_left numeric; v_id uuid;
  v_order erp.work_orders;   -- 0121: el pedido del vale
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into v_mat from erp.materials where company_id = v_company
    and (id = nullif(p->>'material_id', '')::uuid or code = upper(btrim(p->>'material')));
  if not found then raise exception 'Unknown material: %', coalesce(p->>'material', p->>'material_id'); end if;
  if v_kind is null or v_kind not in ('purchase', 'issue', 'return', 'vendor_return', 'price') then raise exception 'Move type: purchase, issue voucher or return'; end if;
  if v_qty is null or v_qty < 0 or (v_qty = 0 and v_kind <> 'price') then raise exception 'The quantity must be greater than zero'; end if;
  -- las compras entran solo desde la factura recibida (erp.post_invoice, con material y cantidad en la línea)
  if v_kind in ('purchase', 'vendor_return', 'price') and (coalesce(current_setting('erp.invoice_engine', true), '') <> 'on' or nullif(p->>'invoice_id', '') is null) then
    raise exception 'Purchases enter the warehouse from the received invoice (lines with material and quantity)';
  end if;
  perform erp.stock_check_move(v_company, v_mat.id, v_date);
  -- 0121 · el vale a un pedido (o la devolución de un vale de un pedido): el pedido tiene que seguir abierto
  if v_kind = 'issue' and nullif(btrim(p->>'order'), '') is not null then
    select * into v_order from erp.work_orders where company_id = v_company and code = upper(btrim(p->>'order'));
    if not found then raise exception 'Unknown order: %', p->>'order'; end if;
    perform erp.order_check_move(v_order, v_date);
  end if;
  select coalesce((select m.balance_qty from erp.stock_moves m where m.material_id = v_mat.id order by m.move_date desc, m.seq desc limit 1), 0)
  into v_bal;

  if v_kind = 'purchase' then
    v_amount := round(coalesce((p->>'amount')::numeric, v_qty * (p->>'price')::numeric), 2);
    if v_amount is null or v_amount <= 0 then raise exception 'The purchase needs its amount without taxes'; end if;
  elsif v_kind in ('vendor_return', 'price') then   -- 0166: los abonos del proveedor
    v_amount := round((p->>'amount')::numeric, 2);
    if v_amount is null or v_amount <= 0 then raise exception 'The credit memo needs its amount without taxes'; end if;
  elsif v_kind = 'issue' then
    select * into v_center from erp.cost_centers where company_id = v_company
      and (code = upper(btrim(p->>'center')) or (nullif(btrim(p->>'center'), '') is null and id = v_order.center_id));   -- 0121: el taller del pedido
    if not found then raise exception 'Choose the cost centre of the voucher'; end if;
    if v_center.kind <> 'production' then raise exception 'Materials go to a production centre (not to %)', v_center.code; end if;
    -- sin stock negativo
    if v_qty > v_bal then
      raise exception 'Not enough stock: there are % % of % and the voucher asks for %', v_bal, v_mat.unit, v_mat.code, v_qty;
    end if;
  else
    select * into v_issue from erp.stock_moves where id = nullif(p->>'return_of', '')::uuid and material_id = v_mat.id and kind = 'issue';
    if not found then raise exception 'Choose the issue voucher the material comes back from'; end if;
    select v_issue.qty_input - coalesce(sum(r.qty_input), 0) into v_left from erp.stock_moves r where r.return_of = v_issue.id;
    if v_qty > v_left then raise exception 'That voucher has only % % left to return', v_left, v_mat.unit; end if;
    select * into v_center from erp.cost_centers where id = v_issue.center_id;
    if v_issue.order_id is not null then   -- 0121: vuelve al pedido del vale, si sigue abierto
      select * into v_order from erp.work_orders where id = v_issue.order_id;
      perform erp.order_check_move(v_order, v_date);
    end if;
  end if;

  insert into erp.stock_moves (company_id, material_id, move_date, kind, qty_input, amount_input, center_id, return_of,
                               invoice_id, invoice_line, note, order_id, credit_of)
  values (v_company, v_mat.id, v_date, v_kind, v_qty, v_amount, v_center.id, v_issue.id,
          nullif(p->>'invoice_id', '')::uuid, (p->>'invoice_line')::smallint, nullif(btrim(p->>'note'), ''), v_order.id,
          nullif(p->>'credit_of', '')::uuid)
  returning id into v_id;
  perform erp.stock_revalue(v_mat.id);
  return erp.stock_move_json(v_id);
end $function$
;
