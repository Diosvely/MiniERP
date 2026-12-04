-- =====================================================================
-- erp.undo_remittance · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio 0107_bills_discount_factoring   →   la vigente es la de 0107_bills_discount_factoring
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.undo_remittance(p_remittance uuid, p_date date DEFAULT NULL::date, p_reason text DEFAULT NULL::text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v erp.bill_remittances; v_no int; v_state text;
begin
  select * into v from erp.bill_remittances where id = p_remittance for update;
  if not found or not erp.can_write(v.company_id) then raise exception 'Remittance not found (or no permission)'; end if;
  if v.kind = 'factoring' then raise exception 'A factoring operation is undone from the bill portfolio'; end if;
  if v.cancelled_on is not null then raise exception 'This remittance is already undone'; end if;
  v_state := case v.kind when 'discount' then 'discounted' else 'collection' end;
  if exists (select 1 from erp.bills b where b.remittance_id = v.id and b.status <> v_state) then
    raise exception 'Some bills of the remittance were already collected or unpaid: undo those steps first';
  end if;
  perform set_config('erp.bill_engine', 'on', true);
  v_no := erp.reverse_entry(v.entry_id, coalesce(p_date, v.remit_date), coalesce(nullif(btrim(p_reason), ''), 'Remesa deshecha'));
  perform set_config('erp.bill_engine', 'off', true);
  update erp.bill_remittances set cancelled_on = coalesce(p_date, v.remit_date),
         cancel_entry_id = (select reversed_by from erp.journal_entries where id = v.entry_id)
  where id = v.id;
  update erp.bill_events e set undone_on = coalesce(p_date, v.remit_date), undo_entry_id = (select reversed_by from erp.journal_entries where id = v.entry_id)
  where e.entry_id = v.entry_id and e.undone_on is null;
  update erp.bills set status = 'portfolio', remittance_id = null where remittance_id = v.id;
  return v_no;
end $function$
;
