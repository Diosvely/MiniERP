-- =====================================================================
-- erp.budget_model_kpis · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_model_kpis(p_model uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.budget_models; h jsonb; v_rooms numeric; v jsonb;
begin
  select * into b from erp.budget_models where id = p_model; h := b.assumptions;
  if b.engine = 'hotel' then
    select coalesce((h->>'rooms')::numeric, (select f.rooms from erp.business_facts f where f.company_id = b.company_id and f.rooms > 0 order by f.year desc, f.month desc limit 1)) into v_rooms;
    select jsonb_agg(jsonb_build_object('month', q.m, 'available', q.av, 'nights', q.ni, 'gop', q.gop, 'gop_pct', case when q.inc > 0 then round(100 * q.gop / q.inc, 2) end,
             'revpar', case when q.av > 0 then round(q.rooms / q.av, 2) end) order by q.m) into v
    from (select g.m, v_rooms * d.days as av, round(v_rooms * d.days * erp.budget_at(h->'occupancy', g.m) / 100, 0) as ni,
                 sum(case when l.section = 'income' then l.amount else -l.amount end) filter (where not l.below) as gop,
                 sum(l.amount) filter (where l.section = 'income') as inc, sum(l.amount) filter (where l.concept = 'rooms') as rooms
          from generate_series(1, 12) g(m) cross join lateral (select extract(day from make_date(b.year, g.m, 1) + interval '1 month' - interval '1 day') as days) d
          join erp.budget_model_lines l on l.model_id = b.id and l.month = g.m and l.section in ('income', 'variable', 'fixed') group by g.m, d.days) q;
  end if;
  return coalesce(v, '[]');
end $function$
;
