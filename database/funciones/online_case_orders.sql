-- =====================================================================
-- erp.online_case_orders · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.online_case_orders(p_date date, OUT web_canary integer, OUT web_out integer, OUT mkt_canary integer, OUT mkt_out integer)
 RETURNS record
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare
  k jsonb := erp.online_case_data(); d int := extract(day from p_date)::int;
  n int := extract(day from (date_trunc('month', p_date) + interval '1 month' - interval '1 day'))::int;
  v_peak boolean := extract(month from p_date) = (k->>'peak_month')::int;
  wc int; wx int; mc int; mx int; hd int; hn int; g int;
begin
  wc := (k->>'web_canary')::int; wx := (k->>'web')::int - wc; mc := (k->>'mkt_canary')::int; mx := (k->>'mkt')::int - mc;
  if v_peak then
    wc := wc * (k->>'web_peak')::int; wx := wx * (k->>'web_peak')::int; mc := mc * (k->>'mkt_peak')::int; mx := mx * (k->>'mkt_peak')::int;
    web_canary := 25 * ((wc / 25) * d / n - (wc / 25) * (d - 1) / n);   -- sin envío cobrado, de 25 en 25
    web_out := wx * d / n - wx * (d - 1) / n;
  else
    g := (wc / 5) * d / n - (wc / 5) * (d - 1) / n;
    web_canary := 5 * g;
    web_out := g + 5 * (((wx - wc / 5) / 5) * d / n - ((wx - wc / 5) / 5) * (d - 1) / n);
  end if;
  hd := case when d <= 15 then d else d - 15 end; hn := case when d <= 15 then 15 else n - 15 end;
  mkt_canary := (mc / 2) * hd / hn - (mc / 2) * (hd - 1) / hn;
  mkt_out := (mx / 2) * hd / hn - (mx / 2) * (hd - 1) / hn;
end $function$
;
