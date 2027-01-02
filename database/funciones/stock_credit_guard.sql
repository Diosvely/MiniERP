-- =====================================================================
-- erp.stock_credit_guard · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_credit_guard(p_invoice uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_inv erp.invoices; v_mats text; v_acc text;
begin
  select * into v_inv from erp.invoices where id = p_invoice;
  if v_inv.id is null or not erp.can_write(v_inv.company_id) or v_inv.corrected_invoice_id is null then return; end if;
  select string_agg(distinct m.code, ', ') into v_mats from erp.stock_moves b join erp.materials m on m.id = b.material_id
  where b.invoice_id = v_inv.corrected_invoice_id and b.kind = 'purchase';
  if v_mats is null then return; end if;
  select min(g.account_no) into v_acc from erp.invoice_lines l join erp.gl_accounts g on g.id = l.gl_account_id
  where l.invoice_id = p_invoice and l.material_id is null and l.advance_invoice_id is null
    and (erp.stock_purchase_account(g.account_no) is not null
         -- la 6080, la 6090 y la 6060 son de mercaderías: solo si la factura también las traía
         or (g.account_no ~ '^60[689]' and not exists (select 1 from erp.invoice_lines o join erp.gl_accounts og on og.id = o.gl_account_id
                                                       where o.invoice_id = v_inv.corrected_invoice_id and og.account_no like '600%')));
  if v_acc is not null then
    raise exception 'The corrected invoice brought material (%) into the warehouse: choose the material in the line of account %, with its quantity if it goes back to the vendor', v_mats, v_acc;
  end if;
end $function$
;
