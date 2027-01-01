-- =====================================================================
-- erp.stay_cancel · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close 0159_advances_numbering   →   la vigente es la de 0159_advances_numbering
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stay_cancel(p_stay uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare s erp.stays; x jsonb; v_fy erp.fiscal_years; v_entry uuid; v_inv uuid; v_inv_no text; v_no int; v_n int := 1; v_seq int; v_dep numeric; v_tax numeric; v_refund numeric; v_desc text; v_dep_acc uuid; v_tax_acc uuid;
begin
  select * into s from erp.stays where id = p_stay;
  if s.id is null or not erp.can_write(s.company_id) then raise exception 'No permission to register stays in this company'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || s.company_id));
  select * into s from erp.stays where id = p_stay;
  x := erp.stay_cancel_preview(p_stay, p_date);
  v_dep := (x->>'deposit')::numeric; v_tax := (x->>'tax')::numeric; v_refund := (x->>'refund')::numeric;
  if v_dep > 0 then
    v_fy := erp.open_year_of(s.company_id, p_date);
    v_dep_acc := erp.adjust_account(s.company_id, '438', 'Anticipos de clientes');
    v_desc := 'Anulación de la reserva ' || s.code || case x->>'cancellation' when 'refunded' then ': se devuelve el depósito' else ': se retiene el depósito' end;
    if v_tax > 0 then
      perform pg_advisory_xact_lock(hashtext('invoice/' || s.company_id || '/R/' || v_fy.year));
      select coalesce(max(split_part(iv.invoice_no, '-', 3)::int), 0) + 1 into v_seq from erp.invoices iv
      where iv.company_id = s.company_id and iv.invoice_type = 'sale' and iv.invoice_no like 'R-' || v_fy.year || '-%';
      v_inv_no := 'R-' || v_fy.year || '-' || erp.seq_no(v_seq, 4);
      select ts.output_account_id into v_tax_acc from erp.tax_setup ts where ts.company_id = s.company_id and ts.tax_code = s.tax_code;
      if v_tax_acc is null then raise exception 'Set up the output account of % first', s.tax_code; end if;
    end if;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (s.company_id, v_fy.id, p_date, v_desc, coalesce(v_inv_no, s.code)) returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
    values (v_entry, s.company_id, 1, v_dep_acc, v_dep, 0, s.partner_id, 'Se usa el depósito de la reserva');
    if v_tax > 0 then
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, tax_code, tax_base, description)
      values (v_entry, s.company_id, v_n, v_tax_acc, v_tax, 0, s.partner_id, s.tax_code, -v_dep, 'Impuesto del anticipo que se rectifica');
    end if;
    if (x->>'retained')::numeric > 0 then
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
      values (v_entry, s.company_id, v_n, erp.adjust_account(s.company_id, '759', 'Ingresos por servicios diversos (no-show)'), 0, v_dep, s.partner_id, 'Indemnización por anular tarde (sin impuesto)');
    end if;
    if v_refund > 0 then
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
      values (v_entry, s.company_id, v_n, erp.retail_account(s.company_id, erp.bank_account_of(s.company_id, null), '572', 'Banco'), 0, v_refund,
              case x->>'cancellation' when 'refunded' then 'Se devuelve el depósito con su impuesto' else 'Se devuelve el impuesto del anticipo' end);
    end if;
    v_no := erp.post_entry(v_entry);
    if v_tax > 0 then
      -- la rectificativa del anticipo, en el libro de facturas expedidas (mismo patrón que erp.post_return)
      perform set_config('erp.invoice_engine', 'on', true);
      insert into erp.invoices (company_id, fiscal_year_id, invoice_type, document_kind, invoice_no, partner_id, invoice_date, posting_date, description, corrected_reference,
                                total_base, total_tax, total_amount, entry_id, due_date)
      values (s.company_id, v_fy.id, 'sale', 'credit_memo', v_inv_no, s.partner_id, p_date, p_date, v_desc,
              coalesce((select i.invoice_no from erp.invoices i where i.id = s.deposit_invoice_id), 'Anticipo de la reserva ' || s.code), -v_dep, -v_tax, -(v_dep + v_tax), v_entry, p_date) returning id into v_inv;
      insert into erp.invoice_lines (invoice_id, company_id, line_no, gl_account_id, description, amount, tax_code, sign)
      values (v_inv, s.company_id, 1, v_dep_acc, 'Depósito de la reserva ' || s.code, v_dep, s.tax_code, -1);
      insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, deductible, deductible_amount)
      values (v_inv, s.company_id, s.tax_code, -v_dep, -v_tax, true, 0);
      perform set_config('erp.invoice_engine', 'off', true);
    end if;
  end if;
  update erp.stays set status = 'cancelled', cancelled_on = p_date, cancellation = x->>'cancellation', cancel_entry_id = v_entry, cancel_invoice_id = v_inv where id = s.id;
  return x || jsonb_build_object('entry_no', v_no, 'invoice_no', v_inv_no);
end $function$
;
