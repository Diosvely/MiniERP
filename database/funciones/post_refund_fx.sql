-- =====================================================================
-- erp.post_refund_fx · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.post_refund_fx(p jsonb)
 RETURNS TABLE(payment_id uuid, entry_no integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_date date := (p->>'payment_date')::date; v_cur text := upper(btrim(p->>'currency_code'));
  v_rate numeric := nullif(btrim(p->>'fx_rate'), '')::numeric; v_partner erp.business_partners; v_vendor boolean; v_cash erp.gl_accounts; v_inv erp.invoices;
  a record; o record; v_bk numeric; v_e numeric; v_d numeric; v_book numeric := 0; v_eur numeric := 0; v_fc numeric := 0; v_gain numeric := 0; v_loss numeric := 0;
  v_apps jsonb := '[]'; v_fy uuid; v_docs text; v_desc text; v_entry uuid; v_no int; v_pay uuid; v_n int := 2;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payments in this company'; end if;
  if v_cur !~ '^[A-Z]{3}$' then raise exception 'The currency must be a 3-letter code (EUR, USD, GBP…)'; end if;
  if v_rate is null or v_rate <= 0 then raise exception 'Write the exchange rate of the day: 1 € = x %', v_cur; end if;
  if nullif(p->>'entry_id', '') is not null then raise exception 'A refund in % is registered, not linked to an entry: the exchange difference has to be posted', v_cur; end if;
  if v_date is null then raise exception 'The payment date is required'; end if;
  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;
  if not found or v_partner.gl_account_id is null then raise exception 'Choose the partner of the payment'; end if;
  v_vendor := v_partner.partner_type in ('vendor', 'creditor');
  select * into v_cash from erp.gl_accounts g where g.company_id = v_company and g.account_no = p->>'cash_account_no' and g.account_type = 'posting';
  if not found or left(v_cash.account_no, 2) <> '57' then raise exception 'Choose a cash or bank account (57)'; end if;
  if v_cash.blocked then raise exception 'Account % is blocked', v_cash.account_no; end if;
  if exists (select 1 from erp.cash_accounts ca where ca.gl_account_id = v_cash.id and not ca.active) then raise exception 'Cash account % is closed', v_cash.account_no; end if;
  select id into v_fy from erp.fiscal_years where company_id = v_company and v_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', v_date; end if;
  if jsonb_typeof(p->'applications') is distinct from 'array' or jsonb_array_length(p->'applications') = 0 then raise exception 'Choose at least one invoice to apply the payment to'; end if;
  if (select count(*) <> count(distinct x->>'invoice_id') from jsonb_array_elements(p->'applications') x) then raise exception 'The same invoice appears twice in the payment'; end if;
  for a in select (x->>'invoice_id')::uuid as invoice_id, round(coalesce(nullif(x->>'amount_fc', ''), x->>'amount')::numeric, 2) as fc from jsonb_array_elements(p->'applications') x loop
    select * into v_inv from erp.invoices where id = a.invoice_id and company_id = v_company;
    if not found then raise exception 'Invoice not found in this company'; end if;
    if v_inv.partner_id <> v_partner.id then raise exception 'Invoice % belongs to another partner', v_inv.invoice_no; end if;
    if v_inv.document_kind <> 'invoice' then raise exception 'Payments are applied to invoices, not to credit memos (%)', v_inv.invoice_no; end if;
    if v_inv.currency_code <> v_cur then raise exception 'Invoice % is in %: a payment in % cannot be applied to it', v_inv.invoice_no, v_inv.currency_code, v_cur; end if;
    if v_inv.posting_date > v_date then raise exception 'Invoice % is dated after the payment', v_inv.invoice_no; end if;
    if exists (select 1 from erp.invoice_fx_revaluations r where r.invoice_id = v_inv.id and r.revaluation_date > v_date) then
      raise exception 'Invoice % was revalued at year end after %: the payment cannot be earlier', v_inv.invoice_no, v_date;
    end if;
    if a.fc is null or a.fc <= 0 then raise exception 'The amount applied to invoice % must be greater than zero', v_inv.invoice_no; end if;
    select * into o from erp.fx_open_items(v_company, '9999-12-31') f where f.invoice_id = v_inv.id;
    if a.fc > -o.pending_fc then raise exception 'Invoice % only has % to return (you wrote %)', v_inv.invoice_no, erp.fx_text(greatest(-o.pending_fc, 0), v_cur), erp.fx_text(a.fc, v_cur); end if;
    v_bk := erp.fx_book_part(-o.pending_eur, -o.pending_fc, a.fc); v_e := erp.fx_to_eur(a.fc, v_rate);
    v_d := case when v_vendor then v_e - v_bk else v_bk - v_e end;   -- entra más de lo que había, o sale menos: ganancia
    v_book := v_book + v_bk; v_eur := v_eur + v_e; v_fc := v_fc + a.fc; v_gain := v_gain + greatest(v_d, 0); v_loss := v_loss + greatest(-v_d, 0);
    v_apps := v_apps || jsonb_build_object('invoice_id', v_inv.id, 'amount', -v_bk, 'amount_fc', -a.fc, 'd', v_d);
  end loop;
  select string_agg(coalesce(i.external_document_no, i.invoice_no), ', ' order by i.invoice_date, i.invoice_no) into v_docs
  from erp.invoices i where i.id in (select (x->>'invoice_id')::uuid from jsonb_array_elements(v_apps) x);
  v_desc := coalesce(nullif(btrim(p->>'description'), ''), case when v_vendor then 'Dinero devuelto por ' else 'Dinero devuelto a ' end || v_partner.name || ' · factura ' || v_docs);
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no) values (v_company, v_fy, v_date, left(v_desc, 250), left(v_docs, 60)) returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id) values
    (v_entry, v_company, 1, case when v_vendor then v_cash.id else v_partner.gl_account_id end, case when v_vendor then v_eur else v_book end, 0, case when not v_vendor then v_partner.id end),
    (v_entry, v_company, 2, case when v_vendor then v_partner.gl_account_id else v_cash.id end, 0, case when v_vendor then v_book else v_eur end, case when v_vendor then v_partner.id end);
  if v_loss > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '668', 'Diferencias negativas de cambio'), v_loss, 0, 'Diferencia negativa de cambio');
  end if;
  if v_gain > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '768', 'Diferencias positivas de cambio'), 0, v_gain, 'Diferencia positiva de cambio');
  end if;
  v_no := erp.post_entry(v_entry);
  insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id, currency_code, fx_rate, amount_fc)
  values (v_company, case when v_vendor then 'payment' else 'collection' end, v_partner.id, v_date, v_cash.id, -v_eur, v_desc, v_entry, v_cur, v_rate, -v_fc) returning id into v_pay;
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount, amount_fc, fx_difference)
  select v_pay, (x->>'invoice_id')::uuid, v_company, (x->>'amount')::numeric, (x->>'amount_fc')::numeric, (x->>'d')::numeric from jsonb_array_elements(v_apps) x;
  payment_id := v_pay; entry_no := v_no; return next;
end $function$
;
