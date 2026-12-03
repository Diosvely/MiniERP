-- =====================================================================
-- erp.cancel_cash_transfer · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0103_treasury_accounts_transfers_advances   →   la vigente es la de 0103_treasury_accounts_transfers_advances
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cancel_cash_transfer(p_transfer uuid, p_date date DEFAULT NULL::date, p_reason text DEFAULT NULL::text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v erp.cash_transfers; v_no int;
begin
  select * into v from erp.cash_transfers where id = p_transfer;
  if not found or not erp.can_write(v.company_id) then raise exception 'Transfer not found (or no permission)'; end if;
  if v.cancel_entry_id is not null then raise exception 'This transfer is already cancelled'; end if;
  v_no := erp.reverse_entry(v.entry_id, coalesce(p_date, v.transfer_date), coalesce(nullif(btrim(p_reason), ''), 'Traspaso anulado'));
  update erp.cash_transfers set cancel_entry_id = (select reversed_by from erp.journal_entries where id = v.entry_id) where id = v.id;
  return v_no;
end $function$
;
