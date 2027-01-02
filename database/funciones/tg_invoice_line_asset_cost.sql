-- =====================================================================
-- erp.tg_invoice_line_asset_cost · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0046_asset_impairment 0162_pro_rata_cost 0165_assets_by_invoice_line   →   la vigente es la de 0165_assets_by_invoice_line
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.tg_invoice_line_asset_cost()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_inv erp.invoices; v_orig erp.invoices; a erp.fixed_assets; v_delta numeric; v_acc text; v_lines int; v_line int; v_ids uuid[];
begin
  if coalesce(current_setting('erp.deleting_company', true), '') = 'on' then return new; end if;
  select * into v_inv from erp.invoices where id = new.invoice_id;
  if v_inv.document_kind <> 'credit_memo' or v_inv.corrected_invoice_id is null or new.advance_invoice_id is not null then return new; end if;
  select g.account_no into v_acc from erp.gl_accounts g where g.id = new.gl_account_id;
  if v_acc !~ '^2[012]' then return new; end if;
  select * into v_orig from erp.invoices where id = v_inv.corrected_invoice_id;
  select count(*), min(l.line_no) into v_lines, v_line from erp.invoice_lines l
  where l.invoice_id = v_orig.id and l.gl_account_id = new.gl_account_id and l.advance_invoice_id is null;
  if new.corrected_line_no is not null then
    if not exists (select 1 from erp.invoice_lines l where l.invoice_id = v_orig.id and l.line_no = new.corrected_line_no and l.gl_account_id = new.gl_account_id) then
      raise exception 'Invoice % has no line % on account %', coalesce(v_orig.external_document_no, v_orig.invoice_no), new.corrected_line_no, v_acc;
    end if;
    v_line := new.corrected_line_no;
  elsif v_lines <> 1 then v_line := null;
  end if;

  if v_inv.invoice_type = 'sale' then
    -- 0165: una venta que ya dio de baja un bien no se abona por detrás: el coste volvería al balance sin su bien
    select array_agg(x.id order by x.code) into v_ids from erp.fixed_assets x
    where x.disposal_invoice_id = v_orig.id and x.asset_account_id = new.gl_account_id and (v_line is null or coalesce(x.disposal_line_no, v_line) = v_line);
    if v_ids is not null then
      select * into a from erp.fixed_assets where id = v_ids[1];
      raise exception 'Asset % was disposed with invoice %: undo the disposal before crediting the sale', a.code, v_orig.invoice_no;
    end if;
    if v_line is null and v_lines > 1 then
      raise exception 'Invoice % has several lines on account %: choose which one the credit memo corrects', v_orig.invoice_no, v_acc;
    end if;
    return new;
  end if;

  if new.credited_asset is not null then
    select array_agg(x.id) into v_ids from erp.fixed_assets x where x.id = new.credited_asset and x.invoice_id = v_orig.id and x.asset_account_id = new.gl_account_id;
    if v_ids is null then raise exception 'The asset chosen does not come from invoice %', coalesce(v_orig.external_document_no, v_orig.invoice_no); end if;
  else
    select array_agg(x.id) into v_ids from erp.fixed_assets x
    where x.invoice_id = v_orig.id and x.asset_account_id = new.gl_account_id and (v_line is null or x.invoice_line_no = v_line or (x.invoice_line_no is null and v_lines = 1));
  end if;
  if v_ids is null then return new; end if;   -- sin ficha todavía: el coste se propone ya con el abono
  if cardinality(v_ids) > 1 or (v_line is null and new.credited_asset is null) then
    raise exception 'Invoice % has several lines on account %: choose which one the credit memo corrects', coalesce(v_orig.external_document_no, v_orig.invoice_no), v_acc;
  end if;
  select * into a from erp.fixed_assets where id = v_ids[1];
  v_delta := round(new.amount * new.sign, 2)   -- 0162: con su impuesto no deducible, que también baja de la cuenta
             + coalesce((select c.nondeductible from erp.v_invoice_line_costs c where c.invoice_id = new.invoice_id and c.line_no = new.line_no), 0);
  if a.status <> 'active' then raise exception 'Asset % is disposed: its purchase can no longer be credited', a.code; end if;
  if exists (select 1 from erp.asset_depreciations d where d.asset_id = a.id and d.period_end > v_inv.posting_date) then
    raise exception 'Asset % is already depreciated after %: cancel that depreciation first', a.code, v_inv.posting_date;
  end if;
  if exists (select 1 from erp.asset_events x where x.asset_id = a.id and x.event_date > v_inv.posting_date) then
    raise exception 'Asset % has a later impairment or adjustment', a.code;
  end if;
  if a.cost + v_delta <= a.residual_value then
    raise exception 'The credit memo leaves asset % without depreciable cost: retire it in Fixed assets instead', a.code;
  end if;
  insert into erp.asset_events (asset_id, company_id, kind, event_date, amount, invoice_id)
  values (a.id, a.company_id, 'cost_adjustment', v_inv.posting_date, v_delta, v_inv.id);
  update erp.fixed_assets set cost = cost + v_delta where id = a.id;
  return new;
end $function$
;
