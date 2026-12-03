-- =====================================================================
-- erp.cash_forecast · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0104_treasury_forecast   →   la vigente es la de 0104_treasury_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cash_forecast(p_company uuid, p_date date DEFAULT NULL::date, p_mode text DEFAULT 'delay'::text)
 RETURNS TABLE(week_no integer, week_start date, line text, flow_date date, amount numeric, estimated boolean, doc_id uuid, doc text, partner text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with w as (select date_trunc('week', coalesce(p_date, current_date))::date as ws)
  select case when f.line in ('opening', 'credit', 'overdue_collections') then 0
              else greatest(1, (f.flow_date - w.ws) / 7 + 1) end,
         case when f.line in ('opening', 'credit', 'overdue_collections') then null
              else w.ws + (greatest(1, (f.flow_date - w.ws) / 7 + 1) - 1) * 7 end,
         f.line, f.flow_date, round(f.amount, 2), f.estimated, f.doc_id, f.doc, f.partner
  from erp.cash_forecast_rows(p_company, coalesce(p_date, current_date), coalesce(p_mode, 'delay')) f, w
  where f.line in ('opening', 'credit', 'overdue_collections') or f.flow_date <= w.ws + 13 * 7 - 1
  order by 1, f.line, f.flow_date;
$function$
;
