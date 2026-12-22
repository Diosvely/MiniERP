-- =====================================================================
-- erp.related_register · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.related_register(p_invoice uuid, p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare i erp.invoices; s int; v_price numeric; v_fair numeric; v_d numeric;
begin
  select * into i from erp.invoices where id = p_invoice;
  if i.id is null or not erp.can_write(i.company_id) or coalesce(current_setting('erp.invoice_engine', true), '') <> 'on' then
    raise exception 'Invoice not found (or no permission)';
  end if;
  s := case when i.document_kind = 'credit_memo' then -1 else 1 end;
  v_price := s * (p->>'related_price')::numeric; v_fair := s * (p->>'fair_value')::numeric; v_d := v_price - v_fair;
  insert into erp.related_party_operations (invoice_id, company_id, partner_id, price, fair_value, difference, effect)
  values (i.id, i.company_id, i.partner_id, v_price, v_fair, v_d,
          case when v_d = 0 then 'none' when (s * v_d > 0) = (i.invoice_type = 'purchase') then 'distribution' else 'contribution' end);
  insert into erp.related_parties (company_id, partner_id, relation)
  values (i.company_id, i.partner_id, coalesce(nullif(p->>'relation', ''), 'shareholder_company'))
  on conflict (company_id, partner_id) do nothing;
end $function$
;
