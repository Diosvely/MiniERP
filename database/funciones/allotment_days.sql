-- =====================================================================
-- erp.allotment_days · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.allotment_days(p_company uuid, p_date date, p_month date)
 RETURNS TABLE(contract_id uuid, day date, rooms integer, sold integer, extra integer, released integer, held integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with m as (select date_trunc('month', p_month)::date as f, (date_trunc('month', p_month) + interval '1 month')::date - 1 as t),
  c as (select a.* from erp.allotment_contracts a, m where a.company_id = p_company and a.start_date <= m.t and a.end_date >= m.f),
  s as (select y.* from erp.stays y, m where y.company_id = p_company and y.status <> 'no_show' and y.check_in <= m.t and y.check_out > m.f
          and y.partner_id in (select c.partner_id from c) and coalesce(y.booked_on, y.check_in) < p_date and (y.cancelled_on is null or y.cancelled_on >= p_date)),
  d as (select c.id, c.rooms, c.release_days, g::date as day,
               (select coalesce(sum(s.rooms), 0)::int from s where s.partner_id = c.partner_id and s.check_in <= g::date and s.check_out > g::date) as taken
        from c, m, generate_series(greatest(c.start_date, m.f), least(c.end_date, m.t), interval '1 day') g)
  select d.id, d.day, d.rooms, least(d.taken, d.rooms), greatest(d.taken - d.rooms, 0),
         case when p_date >= d.day - d.release_days then greatest(d.rooms - d.taken, 0) else 0 end,
         case when p_date >= d.day - d.release_days then 0 else greatest(d.rooms - d.taken, 0) end
  from d;
$function$
;
