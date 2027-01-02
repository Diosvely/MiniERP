-- =====================================================================
-- erp.post_payment_fx · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0130_foreign_currency 0131_retail_case 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.post_payment_fx(p jsonb)
 RETURNS TABLE(payment_id uuid, entry_no integer, warnings jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_type    text := p->>'payment_type';
  v_date    date := (p->>'payment_date')::date;
  v_cur     text := upper(btrim(p->>'currency_code'));
  v_rate    numeric := nullif(btrim(p->>'fx_rate'), '')::numeric;
  v_partner erp.business_partners;
  v_cash    erp.gl_accounts;
  v_inv     erp.invoices;
  x         record;
  a         record;
  v_fy      uuid;
  v_entry   uuid;
  v_no      int;
  v_pay     uuid;
  v_docs    text;
  v_desc    text;
  v_apps    jsonb := '[]'::jsonb;
  v_bk      numeric;
  v_e       numeric;
  v_d       numeric;
  v_book    numeric := 0;
  v_cash_eur numeric := 0;
  v_fc      numeric := 0;
  v_gain    numeric := 0;
  v_loss    numeric := 0;
  v_n       int := 0;
  v_warn    jsonb := '[]'::jsonb;   -- 0131 · AF-131
  v_adj     numeric;   -- 0167: la parte de la diferencia que ajusta el anticipo
  v_advs    jsonb := '{}'::jsonb;
  g         record;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payments in this company'; end if;
  if v_type is null or v_type not in ('payment', 'collection') then raise exception 'Invalid payment type: %', v_type; end if;
  if v_date is null then raise exception 'The payment date is required'; end if;
  if v_cur is null or v_cur !~ '^[A-Z]{3}$' then raise exception 'The currency must be a 3-letter code (EUR, USD, GBP…)'; end if;
  if v_rate is null or v_rate <= 0 then raise exception 'Write the exchange rate of the day: 1 € = x %', v_cur; end if;

  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;
  if not found then raise exception 'Choose the partner of the payment'; end if;
  if v_partner.gl_account_id is null then raise exception 'Partner % has no posting account', v_partner.name; end if;
  if v_partner.partner_type <> all ((case v_type when 'payment' then array['vendor', 'creditor'] else array['customer', 'debtor'] end)) then
    raise exception 'A % needs a %', case v_type when 'payment' then 'payment' else 'collection' end,
      case v_type when 'payment' then 'vendor or creditor' else 'customer or debtor' end;
  end if;
  select * into v_cash from erp.gl_accounts
  where company_id = v_company and account_no = p->>'cash_account_no' and account_type = 'posting';
  if not found or left(v_cash.account_no, 2) <> '57' then raise exception 'Choose a cash or bank account (57)'; end if;
  if v_cash.blocked then raise exception 'Account % is blocked', v_cash.account_no; end if;
  if exists (select 1 from erp.cash_accounts ca where ca.gl_account_id = v_cash.id and not ca.active) then
    raise exception 'Cash account % is closed', v_cash.account_no;
  end if;

  if jsonb_typeof(p->'applications') <> 'array' or jsonb_array_length(p->'applications') = 0 then
    raise exception 'Choose at least one invoice to apply the payment to';
  end if;
  if (select count(*) from jsonb_array_elements(p->'applications') y) <> (select count(distinct y->>'invoice_id') from jsonb_array_elements(p->'applications') y) then
    raise exception 'The same invoice appears twice in the payment';
  end if;

  for a in select (y->>'invoice_id')::uuid as invoice_id,
                  round(coalesce(nullif(y->>'amount_fc', ''), y->>'amount')::numeric, 2) as amount_fc
           from jsonb_array_elements(p->'applications') y loop
    select * into v_inv from erp.invoices where id = a.invoice_id and company_id = v_company;
    if not found then raise exception 'Invoice not found in this company'; end if;
    if v_inv.partner_id <> v_partner.id then raise exception 'Invoice % belongs to another partner', v_inv.invoice_no; end if;
    if v_inv.document_kind <> 'invoice' then
      raise exception 'Payments are applied to invoices, not to credit memos (%)', v_inv.invoice_no;
    end if;
    if v_inv.invoice_type <> (case v_type when 'payment' then 'purchase' else 'sale' end) then
      raise exception 'Invoice % is not a % invoice', v_inv.invoice_no, case v_type when 'payment' then 'received' else 'issued' end;
    end if;
    if v_inv.currency_code <> v_cur then
      raise exception 'Invoice % is in %: a payment in % cannot be applied to it', v_inv.invoice_no, v_inv.currency_code, v_cur;
    end if;
    if v_inv.posting_date > v_date then
      raise exception 'Invoice % is dated after the payment', v_inv.invoice_no;
    end if;
    if exists (select 1 from erp.invoice_fx_revaluations r where r.invoice_id = v_inv.id and r.credit_memo_id is null and r.revaluation_date > v_date) then
      raise exception 'Invoice % was revalued at year end after %: the payment cannot be earlier', v_inv.invoice_no, v_date;
    end if;
    if a.amount_fc is null or a.amount_fc <= 0 then
      raise exception 'The amount applied to invoice % must be greater than zero', v_inv.invoice_no;
    end if;
    select * into x from erp.fx_open_items(v_company, '9999-12-31') o where o.invoice_id = v_inv.id;
    if a.amount_fc > x.pending_fc then
      raise exception 'Invoice % only has % % pending (you applied %)', v_inv.invoice_no, x.pending_fc, v_cur, a.amount_fc;
    end if;
    v_bk := erp.fx_book_part(x.pending_eur, x.pending_fc, a.amount_fc);   -- sale de libros, al tipo en libros
    v_e  := erp.fx_to_eur(a.amount_fc, v_rate);                           -- entra o sale del banco, al tipo de hoy
    v_d  := erp.fx_difference(v_type, v_bk, v_e);
    -- 0167 · un anticipo vale lo que se entregó (ICAC, consulta 2 del BOICAC 108): la diferencia ajusta el anticipo en lo que
    -- sigue sin descontar. Lo ya descontado, y el impuesto, son una deuda normal: 668 o 768
    v_adj := 0;
    if v_inv.is_advance and v_d <> 0 then
      select f.share, f.account_no into g from erp.fx_advance_shares(v_company) f where f.invoice_id = v_inv.id;
      v_adj := round((v_e - v_bk) * g.share, 2);
      if v_adj <> 0 then
        v_advs := v_advs || jsonb_build_object(g.account_no, coalesce((v_advs->>g.account_no)::numeric, 0) + v_adj);
        v_d := v_d + case v_type when 'payment' then v_adj else -v_adj end;
        v_warn := v_warn || jsonb_build_object('code', 'advance_at_bank_rate', 'invoice_no', v_inv.invoice_no, 'rate_given', v_rate, 'invoice_rate', v_inv.fx_rate, 'adjustment', v_adj);
      end if;
    end if;
    v_book := v_book + v_bk; v_cash_eur := v_cash_eur + v_e; v_fc := v_fc + a.amount_fc;
    if v_d > 0 then v_gain := v_gain + v_d; else v_loss := v_loss - v_d; end if;
    v_apps := v_apps || jsonb_build_object('invoice_id', v_inv.id, 'amount', v_bk, 'amount_fc', a.amount_fc, 'fx_difference', v_d, 'adj', v_adj);
  end loop;

  select id into v_fy from erp.fiscal_years where company_id = v_company and v_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', v_date; end if;

  select string_agg(coalesce(i.external_document_no, i.invoice_no), ', ' order by i.invoice_date, i.invoice_no) into v_docs
  from erp.invoices i where i.id in (select (y->>'invoice_id')::uuid from jsonb_array_elements(p->'applications') y);
  v_desc := coalesce(nullif(btrim(p->>'description'), ''),
                     case v_type when 'payment' then 'Pago ' else 'Cobro ' end || 'factura ' || v_docs || ' · ' || v_partner.name
                     || ' · ' || replace(trim(to_char(v_fc, 'FM999999999990.00')), '.', ',') || ' ' || v_cur || ' a ' || replace(trim(to_char(v_rate, 'FM9999990.0999')), '.', ','));

  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy, v_date, left(v_desc, 250), left(v_docs, 60))
  returning id into v_entry;
  -- Cobro: banco (lo que entra) al Debe y el cliente (lo que sale de libros) al Haber
  -- Pago: el proveedor (lo que sale de libros) al Debe y el banco (lo que sale) al Haber
  -- La diferencia: 768 al Haber (positiva) y 668 al Debe (negativa)
  v_n := 1;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
  values (v_entry, v_company, v_n, case v_type when 'payment' then v_partner.gl_account_id else v_cash.id end,
          case v_type when 'payment' then v_book else v_cash_eur end, 0, case v_type when 'payment' then v_partner.id end, null);
  for g in select (select ga.id from erp.gl_accounts ga where ga.company_id = v_company and ga.account_no = k.key) as acc, k.value::numeric as adj from jsonb_each_text(v_advs) k where k.value::numeric <> 0 order by 1 loop   -- 0167
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, g.acc, case when (v_type = 'payment') = (g.adj > 0) then abs(g.adj) else 0 end,
            case when (v_type = 'payment') = (g.adj > 0) then 0 else abs(g.adj) end, 'Ajuste del anticipo al tipo del banco');
  end loop;
  if v_loss > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '668', 'Diferencias negativas de cambio'), v_loss, 0,
            'Diferencia negativa de cambio');
  end if;
  v_n := v_n + 1;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
  values (v_entry, v_company, v_n, case v_type when 'payment' then v_cash.id else v_partner.gl_account_id end,
          0, case v_type when 'payment' then v_cash_eur else v_book end, case v_type when 'collection' then v_partner.id end, null);
  if v_gain > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '768', 'Diferencias positivas de cambio'), 0, v_gain,
            'Diferencia positiva de cambio');
  end if;
  v_no := erp.post_entry(v_entry);

  insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id,
                            currency_code, fx_rate, amount_fc)
  values (v_company, v_type, v_partner.id, v_date, v_cash.id, v_cash_eur, v_desc, v_entry, v_cur, v_rate, v_fc)
  returning id into v_pay;
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount, amount_fc, fx_difference, advance_adjustment)
  select v_pay, (y->>'invoice_id')::uuid, v_company, (y->>'amount')::numeric, (y->>'amount_fc')::numeric, (y->>'fx_difference')::numeric, (y->>'adj')::numeric
  from jsonb_array_elements(v_apps) y;

  payment_id := v_pay; entry_no := v_no; warnings := v_warn;
  return next;
end $function$
;
