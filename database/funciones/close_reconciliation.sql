-- =====================================================================
-- erp.close_reconciliation · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0105_bank_reconciliation   →   la vigente es la de 0105_bank_reconciliation
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.close_reconciliation(p_statement uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare s erp.bank_statements; r jsonb;
begin
  s := erp.open_statement(p_statement);
  r := erp.reconciliation_report(s.id);
  if (r->>'bank_unmatched')::int > 0 then
    raise exception 'There are % statement lines without a match: register or match them first', r->>'bank_unmatched';
  end if;
  if not (r->>'balanced')::boolean then
    raise exception 'The reconciliation does not balance: difference of %', r->>'difference';
  end if;
  update erp.bank_statements set status = 'closed', closed_at = now(), closed_by = auth.uid() where id = s.id;
end $function$
;
