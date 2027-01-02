-- =====================================================================
-- erp.dispose_asset · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0041_fixed_assets 0046_asset_impairment 0065_grants_integration 0165_assets_by_invoice_line   →   la vigente es la de 0165_assets_by_invoice_line
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.dispose_asset(p jsonb)
 RETURNS TABLE(entry_no integer, net_book_value numeric, result numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  a        erp.fixed_assets;
  v_date   date := (p->>'disposal_date')::date;
  v_inv    erp.invoices;
  v_price  numeric := 0;
  v_fy     uuid;
  v_entry  uuid;
  v_catch  numeric;
  v_acc    numeric;
  v_nbv    numeric;
  v_res    numeric;
  v_digits int;
  v_no     int;
  v_line   int := 0;
  v_imp    numeric;
  v_sline  int := nullif(p->>'invoice_line_no', '')::int;   -- 0165
  v_slines int;
begin
  select * into a from erp.fixed_assets where id = (p->>'asset_id')::uuid;
  if not found then raise exception 'Asset not found'; end if;
  if not erp.can_write(a.company_id) then raise exception 'No permission to register fixed assets in this company'; end if;
  if a.status <> 'active' then raise exception 'Asset % is already disposed', a.code; end if;
  if v_date is null then raise exception 'The disposal date is required'; end if;
  if v_date < a.start_date then raise exception 'The disposal date cannot be earlier than the start date'; end if;
  if exists (select 1 from erp.asset_events x where x.asset_id = a.id and x.event_date > v_date) then
    raise exception 'Asset % has a later impairment or adjustment', a.code;
  end if;
  if exists (select 1 from erp.asset_depreciations d where d.asset_id = a.id and d.period_end > v_date) then
    raise exception 'Asset % is already depreciated after %: cancel that depreciation first', a.code, v_date;
  end if;
  select id into v_fy from erp.fiscal_years where company_id = a.company_id and v_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', v_date; end if;

  -- Factura de venta: emitida, de esta empresa, y con su línea en la cuenta del activo (eso es el precio)
  if p->>'invoice_id' is not null then
    select * into v_inv from erp.invoices i where i.id = (p->>'invoice_id')::uuid and i.company_id = a.company_id;
    if not found or v_inv.invoice_type <> 'sale' then raise exception 'The sale must be an issued invoice of this company'; end if;
    -- 0165: el precio es el de la línea de este bien, menos lo que se haya abonado
    select count(*), coalesce(v_sline, min(l.line_no)) into v_slines, v_sline from erp.invoice_lines l
    where l.invoice_id = v_inv.id and l.gl_account_id = a.asset_account_id and l.advance_invoice_id is null and (v_sline is null or l.line_no = v_sline);
    if v_slines = 0 then raise exception 'Invoice % has no line on the asset account', v_inv.invoice_no; end if;
    if v_slines > 1 then raise exception 'Invoice % sells several assets on that account: choose the line of this one', v_inv.invoice_no; end if;
    if exists (select 1 from erp.fixed_assets x where x.disposal_invoice_id = v_inv.id and coalesce(x.disposal_line_no, v_sline) = v_sline and x.asset_account_id = a.asset_account_id) then
      raise exception 'Invoice % is already used for another disposal', v_inv.invoice_no;
    end if;
    if exists (select 1 from erp.invoice_lines k join erp.invoices c on c.id = k.invoice_id where c.corrected_invoice_id = v_inv.id and k.gl_account_id = a.asset_account_id and k.corrected_line_no is null)
       and (select count(*) from erp.invoice_lines l where l.invoice_id = v_inv.id and l.gl_account_id = a.asset_account_id) > 1 then
      raise exception 'Invoice % has a credit memo that does not say which asset it corrects', v_inv.invoice_no;
    end if;
    v_price := erp.sale_line_left(v_inv.id, v_sline);
    if v_price <= 0 then raise exception 'The sale of this asset in invoice % is fully credited', v_inv.invoice_no; end if;
    if v_inv.fiscal_year_id <> v_fy then
      raise exception 'Invoice % is posted in another fiscal year (%): the sale and the disposal go together', v_inv.invoice_no, to_char(v_inv.posting_date, 'DD/MM/YYYY');
    end if;
  end if;

  v_catch := erp.asset_depr_at(a.id, v_date) - erp.asset_posted(a.id);
  v_acc := erp.asset_posted(a.id) + greatest(v_catch, 0);
  v_imp := erp.asset_impairment_at(a.id, v_date);                -- v0.37.0: deterioro acumulado
  v_nbv := a.cost - v_acc - v_imp;
  v_res := v_price - v_nbv;
  v_digits := (select posting_account_digits from erp.companies where id = a.company_id);

  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (a.company_id, v_fy, v_date, left(case when v_inv.id is null then 'Baja de ' else 'Venta de ' end || a.code || ' · ' || a.name, 250),
          v_inv.invoice_no)
  returning id into v_entry;
  if v_catch > 0 then
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
      (v_entry, a.company_id, 1, a.expense_account_id, v_catch, 0, 'Amortización hasta la baja'),
      (v_entry, a.company_id, 2, a.depreciation_account_id, 0, v_catch, 'Amortización hasta la baja');
    v_line := 2;
    insert into erp.asset_depreciations (asset_id, company_id, period_end, amount, entry_id)
    values (a.id, a.company_id, v_date, v_catch, v_entry);
  end if;
  if v_acc > 0 then
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, a.company_id, v_line + 1, a.depreciation_account_id, v_acc, 0, 'Cancelación de la amortización acumulada');
    v_line := v_line + 1;
  end if;
  if v_imp > 0 then   -- v0.37.0: se cancela el deterioro acumulado (29x)
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, a.company_id, v_line + 1,
            erp.asset_impairment_account(a.company_id, (select account_no from erp.gl_accounts where id = a.asset_account_id), 'allowance'),
            v_imp, 0, 'Cancelación del deterioro');
    v_line := v_line + 1;
  end if;
  if a.cost - v_price <> 0 then
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, a.company_id, v_line + 1, a.asset_account_id,
            greatest(v_price - a.cost, 0), greatest(a.cost - v_price, 0), 'Baja del activo');
    v_line := v_line + 1;
  end if;
  if v_res <> 0 then
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, a.company_id, v_line + 1,
            erp.asset_result_account(a.company_id, (select account_no from erp.gl_accounts where id = a.asset_account_id), v_res),
            greatest(-v_res, 0), greatest(v_res, 0), case when v_res < 0 then 'Pérdida' else 'Beneficio' end || ' en la baja');
  end if;
  perform set_config('erp.asset_engine', 'on', true);
  v_no := erp.post_entry(v_entry);
  perform set_config('erp.asset_engine', 'off', true);

  update erp.fixed_assets set status = 'disposed', disposal_date = v_date, disposal_price = v_price,
                              disposal_invoice_id = v_inv.id, disposal_line_no = v_sline, disposal_entry_id = v_entry
  where id = a.id;
  entry_no := v_no; net_book_value := v_nbv; result := v_res;
  -- v0.44.0: lo que queda de sus subvenciones de capital, a resultados (NRV 18.ª)
  perform erp.grant_impute_rest(jsonb_build_object('grant_id', g.id, 'date', v_date))
  from erp.grants g
  where g.asset_id = a.id and g.kind = 'capital' and g.status = 'active' and (erp.grant_position(g.id)->>'unconditional')::boolean;
  return next;
end $function$
;
