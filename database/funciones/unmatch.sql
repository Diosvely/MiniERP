-- =====================================================================
-- erp.unmatch · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0105_bank_reconciliation   →   la vigente es la de 0105_bank_reconciliation
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.unmatch(p_match uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare m erp.bank_matches;
begin
  select * into m from erp.bank_matches where id = p_match;
  if not found then raise exception 'Match not found (or no permission)'; end if;
  perform erp.open_statement(m.statement_id);
  if m.entry_id is not null then
    raise exception 'This line was posted from the reconciliation: reverse its entry in the journal instead';
  end if;
  update erp.bank_statement_lines set match_id = null where match_id = m.id;
  delete from erp.bank_matches where id = m.id;
end $function$
;
