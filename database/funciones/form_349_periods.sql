-- =====================================================================
-- erp.form_349_periods · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0163_intra_eu_periods   →   la vigente es la de 0163_intra_eu_periods
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.form_349_periods(p_company uuid, p_year integer)
 RETURNS TABLE(period text, kind text, quarter integer, date_from date, date_to date, reason text, accumulated numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  with ops as materialized (select o.* from erp.form_349_ops(p_company) o where o.op_key in ('E', 'S')),
  q as (select g.d::date as q0, extract(quarter from g.d)::int as n, extract(year from g.d)::int as y
        from generate_series(make_date(p_year - 1, 1, 1), make_date(p_year, 10, 1), interval '3 months') g(d)),
  m as (select q.q0, k.n as mes, (select coalesce(sum(o.amount), 0) from ops o
                                  where o.op_date >= q.q0 and o.op_date < q.q0 + make_interval(months => k.n) and (o.original_date is null or o.original_date >= q.q0)) as cum
        from q cross join generate_series(1, 3) k(n)),
  x as (select m.q0, min(m.mes) filter (where m.cum > 50000) as over_at, max(m.cum) as top from m group by m.q0),
  s as (select q.q0, q.n, x.over_at, x.top, exists (select 1 from x b where b.q0 < q.q0 and b.q0 >= q.q0 - interval '12 months' and b.over_at is not null) as before
        from q join x using (q0) where q.y = p_year)
  select case p.kind when 'quarter' then s.n || 'T' when 'truncated' then to_char(s.q0, 'MM') || '-' || to_char(s.q0 + interval '1 month', 'MM')
                     else to_char(s.q0 + make_interval(months => p.m1 - 1), 'MM') end,
         p.kind, s.n, (s.q0 + make_interval(months => p.m1 - 1))::date, (s.q0 + make_interval(months => p.m2) - interval '1 day')::date,
         case when s.before then 'before' when s.over_at is null then 'under' else 'over' || s.over_at end, s.top
  from s cross join lateral (
    select 'month' as kind, g as m1, g as m2 from generate_series(1, 3) g where s.before or s.over_at = 1
    union all select 'truncated', 1, 2 where not s.before and s.over_at = 2
    union all select 'month', 3, 3 where not s.before and s.over_at = 2
    union all select 'quarter', 1, 3 where not s.before and coalesce(s.over_at, 3) = 3) p
  order by 4;
$function$
;
