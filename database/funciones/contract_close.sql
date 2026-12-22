-- =====================================================================
-- erp.contract_close · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case   →   la vigente es la de 0134_construction_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.contract_close(p_contract uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare k erp.contracts; m erp.contract_months; v_cert numeric;
begin
  select * into k from erp.contracts where id = p_contract for update;
  if k.id is null or not erp.can_write(k.company_id) then raise exception 'Contract not found (or no permission)'; end if;
  if k.status = 'closed' then raise exception 'Contract % is closed', k.code; end if;
  if p_date is null then raise exception 'Write the closing date'; end if;
  select * into m from erp.contract_months where contract_id = k.id order by year desc, month desc limit 1;
  select coalesce(sum(il.amount * il.sign), 0) into v_cert from erp.invoices i join erp.invoice_lines il on il.invoice_id = i.id and il.gl_account_id = k.asset_account_id
  where i.contract_id = k.id and i.invoice_type = 'sale';
  if m.id is null or m.income <> k.price or v_cert <> k.price or m.balance <> 0 or m.provision <> 0 then
    raise exception 'Contract % is not finished: the income and the certified amount must reach its price (%)', k.code, k.price;
  end if;
  if p_date < make_date(m.year, m.month, 1) then raise exception 'The closing date cannot be earlier than the last calculated month'; end if;
  update erp.contracts set status = 'closed', closed_on = p_date where id = k.id;
  return jsonb_build_object('contract', k.code, 'closed_on', p_date);
end $function$
;
