-- =====================================================================
-- erp.contract_certify · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case   →   la vigente es la de 0134_construction_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.contract_certify(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare k erp.contracts; r record; v_date date := nullif(btrim(p->>'date'), '')::date; v_amount numeric := nullif(btrim(p->>'amount'), '')::numeric; v_n int; i erp.invoices;
begin
  select * into k from erp.contracts where id = nullif(btrim(p->>'contract_id'), '')::uuid;
  if k.id is null or not erp.can_write(k.company_id) then raise exception 'Contract not found (or no permission)'; end if;
  if v_date is null then raise exception 'Write the date of the certification'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The certification amount must be greater than zero'; end if;
  select count(*) + 1 into v_n from erp.invoices x where x.contract_id = k.id and x.invoice_type = 'sale' and x.document_kind = 'invoice';
  select * into r from erp.post_invoice(jsonb_build_object('company_id', k.company_id, 'invoice_type', 'sale', 'document_kind', 'invoice',
    'partner_id', k.partner_id, 'invoice_date', v_date, 'contract_id', k.id, 'retention_pct', case when k.retention_pct > 0 then k.retention_pct end,
    'description', coalesce(nullif(btrim(p->>'description'), ''), 'Certificación ' || v_n || ' · ' || k.name),
    'lines', jsonb_build_array(jsonb_build_object('account_no', (select account_no from erp.gl_accounts where id = k.asset_account_id),
      'amount', v_amount, 'tax_code', k.tax_code, 'description', 'Obra certificada'))));
  if nullif(btrim(p->>'due_date'), '') is not null then
    update erp.invoices set due_date = (p->>'due_date')::date where id = r.invoice_id;
  end if;
  select * into i from erp.invoices where id = r.invoice_id;
  return jsonb_build_object('invoice_id', i.id, 'invoice_no', i.invoice_no, 'entry_no', r.entry_no, 'base', i.total_base, 'tax', i.total_tax,
    'total', i.total_amount, 'retention', i.retention_amount, 'to_collect', i.total_amount - i.retention_amount);
end $function$
;
