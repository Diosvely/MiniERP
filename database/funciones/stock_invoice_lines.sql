-- =====================================================================
-- erp.stock_invoice_lines · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_invoice_lines(p_invoice uuid, p jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_inv erp.invoices; l record; n int := 0; x jsonb; i int := 0;
begin
  select * into v_inv from erp.invoices where id = p_invoice;
  if not found or not erp.can_write(v_inv.company_id) or coalesce(current_setting('erp.invoice_engine', true), '') <> 'on' then
    raise exception 'Invoice not found (or no permission)';
  end if;
  for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    i := i + 1;
    continue when nullif(btrim(x->>'material'), '') is null;
    if v_inv.invoice_type <> 'purchase' then raise exception 'Only received invoices bring material into the warehouse'; end if;
    if v_inv.document_kind <> 'invoice' then raise exception 'A credit memo with material does not enter the warehouse yet: register it without material'; end if;
    if not exists (select 1 from erp.materials m where m.company_id = v_inv.company_id and m.code = upper(btrim(x->>'material'))) then
      raise exception 'Unknown material: %', x->>'material';
    end if;
    if coalesce((x->>'quantity')::numeric, 0) <= 0 then raise exception 'Line %: the material needs its quantity', i; end if;
  end loop;
  for l in select il.*, g.account_no, m.code, m.purchase_account from erp.invoice_lines il
           join erp.gl_accounts g on g.id = il.gl_account_id join erp.materials m on m.id = il.material_id
           where il.invoice_id = p_invoice order by il.line_no loop
    if l.account_no not like l.purchase_account || '%' then
      raise exception 'Line %: material % is bought to account % (not %)', l.line_no, l.code, l.purchase_account, l.account_no;
    end if;
    perform erp.stock_post_move(jsonb_build_object('company_id', v_inv.company_id, 'material_id', l.material_id, 'kind', 'purchase',
      'date', v_inv.posting_date, 'qty', l.quantity, 'amount', l.amount + erp.stock_line_nondeductible(p_invoice, l.line_no), 'invoice_id', p_invoice, 'invoice_line', l.line_no,
      'note', coalesce(l.description, v_inv.description)));
    n := n + 1;
  end loop;
  return n;
end $function$
;
