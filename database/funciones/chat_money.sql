-- =====================================================================
-- erp.chat_money · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0154_chat_taxes   →   la vigente es la de 0154_chat_taxes
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.chat_money(p numeric, p_en boolean)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case when p_en then '€' || to_char(p, 'FM999,999,999,990.00') else translate(to_char(p, 'FM999,999,999,990.00'), ',.', '.,') || ' €' end;
$function$
;
