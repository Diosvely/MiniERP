-- =====================================================================
-- erp.stock_invoice_lines · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex 0121_job_order_costing 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_invoice_lines(p_invoice uuid, p jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_inv erp.invoices; l record; n int := 0; x jsonb; i int := 0; v_credit boolean; v_buy erp.stock_moves; v_buys int; v_doc text;
begin
  select * into v_inv from erp.invoices where id = p_invoice;
  if not found or not erp.can_write(v_inv.company_id) or coalesce(current_setting('erp.invoice_engine', true), '') <> 'on' then
    raise exception 'Invoice not found (or no permission)';
  end if;
  v_credit := v_inv.document_kind = 'credit_memo';   -- 0166: el abono también entra en el almacén
  select coalesce(o.external_document_no, o.invoice_no) into v_doc from erp.invoices o where o.id = v_inv.corrected_invoice_id;
  for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    i := i + 1;
    continue when nullif(btrim(x->>'material'), '') is null;
    if v_inv.invoice_type <> 'purchase' then raise exception 'Only received invoices bring material into the warehouse'; end if;
    if not exists (select 1 from erp.materials m where m.company_id = v_inv.company_id and m.code = upper(btrim(x->>'material'))) then
      raise exception 'Unknown material: %', x->>'material';
    end if;
    if coalesce((x->>'quantity')::numeric, 0) < 0 or (not v_credit and coalesce((x->>'quantity')::numeric, 0) = 0) then raise exception 'Line %: the material needs its quantity', i; end if;
  end loop;
  for l in select il.*, g.account_no, m.code, m.purchase_account from erp.invoice_lines il
           join erp.gl_accounts g on g.id = il.gl_account_id join erp.materials m on m.id = il.material_id
           where il.invoice_id = p_invoice order by il.line_no loop
    if v_credit and erp.stock_purchase_account(l.account_no) is distinct from l.purchase_account then
      raise exception 'Line %: a credit memo of material % goes to account %, 606%, 608% or 609% (not %)', l.line_no, l.code, l.purchase_account,
        right(l.purchase_account, 1), right(l.purchase_account, 1), right(l.purchase_account, 1), l.account_no;
    end if;
    if not v_credit and l.account_no not like l.purchase_account || '%' then
      raise exception 'Line %: material % is bought to account % (not %)', l.line_no, l.code, l.purchase_account, l.account_no;
    end if;
    if v_credit then
      -- la compra que se abona: la de la factura corregida; si trae el material en varias líneas, hay que elegir
      v_buy := null; v_buys := 0;
      if v_inv.corrected_invoice_id is not null then
        select count(*) into v_buys from erp.stock_moves b where b.invoice_id = v_inv.corrected_invoice_id and b.material_id = l.material_id and b.kind = 'purchase'
          and (l.corrected_line_no is null or b.invoice_line = l.corrected_line_no);
        if v_buys = 0 then raise exception 'Invoice % did not bring material % into the warehouse: register the credit memo without material', v_doc, l.code; end if;
        if v_buys > 1 then raise exception 'Invoice % brings material % in several lines: choose which one the credit memo corrects', v_doc, l.code; end if;
        select * into v_buy from erp.stock_moves b where b.invoice_id = v_inv.corrected_invoice_id and b.material_id = l.material_id and b.kind = 'purchase'
          and (l.corrected_line_no is null or b.invoice_line = l.corrected_line_no);
      elsif coalesce(l.quantity, 0) > 0 then
        raise exception 'To return material to the vendor, choose the invoice that brought it';
      elsif not exists (select 1 from erp.stock_moves b join erp.invoices o on o.id = b.invoice_id where b.material_id = l.material_id and b.kind = 'purchase'
                        and o.partner_id = v_inv.partner_id and b.move_date > (v_inv.posting_date - interval '1 year')::date and b.move_date <= v_inv.posting_date) then
        raise exception 'There are no purchases of material % to this vendor in the last twelve months', l.code;
      end if;
      perform erp.stock_post_move(jsonb_build_object('company_id', v_inv.company_id, 'material_id', l.material_id,
        'kind', case when coalesce(l.quantity, 0) > 0 then 'vendor_return' else 'price' end, 'date', v_inv.posting_date, 'qty', coalesce(l.quantity, 0),
        'amount', l.amount - erp.stock_line_nondeductible(p_invoice, l.line_no), 'credit_of', v_buy.id, 'invoice_id', p_invoice, 'invoice_line', l.line_no,
        'note', left(coalesce(l.description, v_inv.description), 200)));
      n := n + 1; continue;
    end if;
    perform erp.stock_post_move(jsonb_build_object('company_id', v_inv.company_id, 'material_id', l.material_id, 'kind', 'purchase',
      'date', v_inv.posting_date, 'qty', l.quantity, 'amount', l.amount + erp.stock_line_nondeductible(p_invoice, l.line_no), 'invoice_id', p_invoice, 'invoice_line', l.line_no,
      'note', coalesce(l.description, v_inv.description)));
    n := n + 1;
  end loop;
  return n;
end $function$
;
