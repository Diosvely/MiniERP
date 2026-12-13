-- =====================================================================
-- erp.budget_vs_actual · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0115_budget   →   la vigente es la de 0115_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_vs_actual(p_month uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare m erp.cost_months; b erp.budgets; v_month jsonb; v_list jsonb; v_ytd jsonb;
begin
  select * into m from erp.cost_months where id = p_month;
  if not found or not erp.can_report(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  select * into b from erp.budgets where company_id = m.company_id and year = m.year;
  if not found then
    return jsonb_build_object('has_budget', false, 'month', jsonb_build_object('year', m.year, 'month', m.month, 'status', m.status));
  end if;
  v_month := erp.budget_month_variance(b.id, p_month);

  select jsonb_agg(erp.budget_month_variance(b.id, x.id) order by x.month) into v_list
  from erp.cost_months x where x.company_id = m.company_id and x.year = m.year and x.month <= m.month and x.status = 'closed';
  v_list := coalesce(v_list, '[]');
  with mm as (select t.x from jsonb_array_elements(v_list) t(x)),
  sums as (
    select coalesce(jsonb_agg((x->>'month')::int order by (x->>'month')::int), '[]') as months,
           coalesce(sum((x#>>'{budget,boxes}')::numeric), 0) as bb, coalesce(sum((x#>>'{budget,sales}')::numeric), 0) as bs,
           coalesce(sum((x#>>'{budget,margin}')::numeric), 0) as bm, coalesce(sum((x#>>'{budget,fixed}')::numeric), 0) as bf,
           coalesce(sum((x#>>'{budget,result}')::numeric), 0) as br,
           coalesce(sum((x#>>'{actual,boxes}')::numeric), 0) as ab, coalesce(sum((x#>>'{actual,sales}')::numeric), 0) as asl,
           coalesce(sum((x#>>'{actual,margin}')::numeric), 0) as am, coalesce(sum((x#>>'{actual,variances}')::numeric), 0) as av,
           coalesce(sum((x#>>'{actual,fixed}')::numeric), 0) as af, coalesce(sum((x#>>'{actual,result}')::numeric), 0) as ar,
           coalesce(sum((x#>>'{partition,price}')::numeric), 0) as pp, coalesce(sum((x#>>'{partition,volume}')::numeric), 0) as pv,
           coalesce(sum((x#>>'{partition,mix}')::numeric), 0) as pm, coalesce(sum((x#>>'{partition,costs}')::numeric), 0) as pc,
           coalesce(sum((x#>>'{partition,fixed}')::numeric), 0) as pf, coalesce(sum((x#>>'{partition,total}')::numeric), 0) as pt
    from mm)
  select jsonb_build_object('months', s.months,
    'budget', jsonb_build_object('boxes', s.bb, 'sales', s.bs, 'margin', s.bm, 'variances', 0, 'fixed', s.bf, 'result', s.br),
    'actual', jsonb_build_object('boxes', s.ab, 'sales', s.asl, 'margin', s.am, 'variances', s.av, 'fixed', s.af, 'result', s.ar),
    'partition', jsonb_build_object('price', s.pp, 'volume', s.pv, 'mix', s.pm, 'costs', s.pc, 'fixed', s.pf, 'total', s.pt,
                 'difference', s.ar - s.br, 'check', s.pt - (s.ar - s.br)),
    'products', (select coalesce(jsonb_agg(jsonb_build_object('product', z.product, 'mix', z.mix, 'price_effect', z.pe) order by z.o), '[]')
                 from (select p->>'product' as product, min(o) as o, sum((p->>'mix')::numeric) as mix, sum((p->>'price_effect')::numeric) as pe
                       from mm, jsonb_array_elements(mm.x->'products') with ordinality q(p, o) group by p->>'product') z))
  into v_ytd from sums s;

  return v_month || jsonb_build_object('has_budget', true,
    'budget_info', jsonb_build_object('id', b.id, 'year', b.year, 'status', b.status),
    'previous_closed', (select bool_and(x.status = 'closed') from erp.cost_months x
                        where x.company_id = m.company_id and x.year = m.year and x.month < m.month),
    'ytd', v_ytd);
end $function$
;
