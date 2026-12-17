-- =====================================================================
-- erp.decide_num · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0123_short_term_decisions   →   la vigente es la de 0123_short_term_decisions
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.decide_num(p jsonb, p_key text)
 RETURNS numeric
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare v numeric;
begin
  begin
    v := (p->>p_key)::numeric;
  exception when others then
    raise exception 'Decision parameter %: it must be a number', p_key;
  end;
  if v is null then raise exception 'Decision parameter %: it must be a number', p_key; end if;
  if v < 0 then raise exception 'Decision parameter %: it cannot be negative', p_key; end if;
  return v;
end $function$
;
