-- =====================================================================
-- erp.post_outlay · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.post_outlay(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_date date := nullif(btrim(p->>'date'), '')::date; v_amount numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2);
  v_desc text := nullif(btrim(p->>'description'), ''); b erp.business_partners; v_fy erp.fiscal_years; v_acc uuid; v_bank erp.gl_accounts; v_entry uuid; v_no int; v uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into b from erp.business_partners where id = nullif(btrim(p->>'partner_id'), '')::uuid and company_id = v_company;
  if b.id is null or b.partner_type not in ('customer', 'debtor') then raise exception 'Choose the customer of the outlay'; end if;
  if v_date is null then raise exception 'Write the date of the payment'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The amount must be greater than zero'; end if;
  if v_desc is null then raise exception 'Write what was paid for the customer'; end if;
  if not coalesce((p->>'client_named')::boolean, false) then
    raise exception 'It is not an outlay if the invoice is not in the customer''s name: record it as your own expense and invoice it with its tax';
  end if;
  v_fy := erp.open_month_of(v_company, v_date);
  select * into v_bank from erp.gl_accounts where company_id = v_company and account_type = 'posting' and account_no = erp.bank_account_of(v_company, p->>'bank_account_no');
  if v_bank.id is null or v_bank.account_no not like '57%' then raise exception 'Choose a cash or bank account (57)'; end if;
  perform pg_advisory_xact_lock(hashtext('outlays/' || v_company));
  -- una sola subcuenta de la 440 para todos: el detalle por cliente lo lleva erp.outlays
  select account_id into v_acc from erp.outlays where company_id = v_company limit 1;
  v_acc := coalesce(v_acc, erp.retail_account(v_company, null, '440', 'Suplidos pagados por cuenta de clientes'));
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy.id, v_date, left('Suplido por cuenta de ' || b.name || ' · ' || v_desc, 250), nullif(btrim(p->>'document_no'), '')) returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description) values
    (v_entry, v_company, 1, v_acc, v_amount, 0, b.id, 'Pagado en nombre del cliente'), (v_entry, v_company, 2, v_bank.id, 0, v_amount, null, null);
  v_no := erp.post_entry(v_entry);
  insert into erp.outlays (company_id, partner_id, outlay_date, amount, description, document_no, account_id, entry_id)
  values (v_company, b.id, v_date, v_amount, v_desc, nullif(btrim(p->>'document_no'), ''), v_acc, v_entry) returning id into v;
  return jsonb_build_object('id', v, 'entry_no', v_no, 'amount', v_amount, 'pending', erp.outlay_pending(v_company, b.id, null));
end $function$
;
