-- =====================================================================
-- erp.contract_invoice_payload · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case   →   la vigente es la de 0134_construction_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.contract_invoice_payload(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_type text := p->>'invoice_type'; v_contract uuid := nullif(btrim(p->>'contract_id'), '')::uuid;
  v_pct numeric := nullif(btrim(p->>'retention_pct'), '')::numeric; v_due date := nullif(btrim(p->>'retention_due_date'), '')::date;
  v_posting date := coalesce(nullif(p->>'posting_date', ''), p->>'invoice_date')::date;
  c erp.invoices; k erp.contracts; v_sum numeric; v_cert numeric;
begin
  if p->>'document_kind' = 'credit_memo' and nullif(p->>'corrected_invoice_id', '') is not null then
    select * into c from erp.invoices where id = (p->>'corrected_invoice_id')::uuid and company_id = v_company;
    if c.contract_id is not null and v_contract is not null and v_contract <> c.contract_id then
      raise exception 'The credit memo must belong to the contract of the invoice it corrects';
    end if;
    v_contract := coalesce(v_contract, c.contract_id); v_pct := coalesce(v_pct, c.retention_pct); v_due := coalesce(v_due, c.retention_due_date);
  end if;
  if v_contract is null and coalesce(v_pct, 0) = 0 then return p; end if;
  if v_contract is not null then
    select * into k from erp.contracts where id = v_contract and company_id = v_company;
    if k.id is null then raise exception 'Contract not found (or no permission)'; end if;
    if v_type = 'sale' then
      if k.partner_id <> nullif(p->>'partner_id', '')::uuid then raise exception 'Contract % belongs to another customer', k.code; end if;
      if k.status = 'closed' then raise exception 'Contract % is closed', k.code; end if;
      if p->>'document_kind' is distinct from 'credit_memo' then
        select coalesce(sum((x->>'amount')::numeric), 0) into v_sum from jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) x
        where nullif(x->>'advance_invoice_id', '') is null and btrim(x->>'account_no') = (select account_no from erp.gl_accounts where id = k.asset_account_id);
        select coalesce(sum(il.amount * il.sign), 0) into v_cert from erp.invoices i join erp.invoice_lines il on il.invoice_id = i.id and il.gl_account_id = k.asset_account_id
        where i.contract_id = k.id and i.invoice_type = 'sale';
        if v_cert + v_sum > k.price then raise exception 'Contract % has a price of % and % is already certified: only % is left', k.code, k.price, v_cert, k.price - v_cert; end if;
      end if;
    end if;
    v_due := coalesce(v_due, (k.end_date + make_interval(months => k.warranty_months))::date);
  end if;
  if coalesce(v_pct, 0) <> 0 then
    if v_pct < 0 or v_pct >= 100 then raise exception 'The guarantee retention is a percentage from 0 to 99.99'; end if;
    if upper(coalesce(nullif(btrim(p->>'currency_code'), ''), 'EUR')) <> 'EUR' then raise exception 'A guarantee retention needs an invoice in euros in this lab'; end if;
    if v_due is null then raise exception 'Write when the guarantee ends: that day the retention is due'; end if;
    if v_due < v_posting then raise exception 'The guarantee cannot end before the invoice'; end if;
  end if;
  return p || jsonb_build_object('contract_id', v_contract, 'retention_pct', nullif(v_pct, 0), 'retention_due_date', case when coalesce(v_pct, 0) <> 0 then v_due end,
    'retention_long', v_due > (v_posting + interval '1 year')::date);
end $function$
;
