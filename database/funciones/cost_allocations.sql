-- =====================================================================
-- erp.cost_allocations · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0111_process_costing   →   la vigente es la de 0111_process_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_allocations(p_month uuid)
 RETURNS TABLE(center_id uuid, product_id uuid, materials numeric, conversion numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with pool as (   -- lo que hay que repartir en cada centro: materiales y conversión sin producto
    select i.center_id, sum(i.amount) filter (where i.concept = 'material') as mat,
           sum(i.amount) filter (where i.concept <> 'material') as conv
    from erp.cost_inputs i where i.month_id = p_month and i.product_id is null group by i.center_id),
  base as (
    select f.center_id, f.product_id, p.code, case c.base when 'in' then f.qty_in else f.qty_out end as q
    from erp.cost_flows f join erp.cost_centers c on c.id = f.center_id join erp.cost_products p on p.id = f.product_id
    where f.month_id = p_month),
  shares as (
    select b.center_id, b.product_id, b.code, b.q, sum(b.q) over (partition by b.center_id) as tq,
           row_number() over (partition by b.center_id order by b.code desc) as rn, pl.mat, pl.conv
    from base b join pool pl on pl.center_id = b.center_id),
  rounded as (
    select s.*, case when s.tq > 0 then round(coalesce(s.mat, 0) * s.q / s.tq, 2) else 0 end as m0,
           case when s.tq > 0 then round(coalesce(s.conv, 0) * s.q / s.tq, 2) else 0 end as c0 from shares s),
  alloc as (
    select r.center_id, r.product_id,
           case when r.rn = 1 then coalesce(r.mat, 0) - coalesce(sum(r.m0) over (partition by r.center_id), 0) + r.m0 else r.m0 end as m,
           case when r.rn = 1 then coalesce(r.conv, 0) - coalesce(sum(r.c0) over (partition by r.center_id), 0) + r.c0 else r.c0 end as c
    from rounded r),
  direct as (
    select i.center_id, i.product_id, sum(i.amount) filter (where i.concept = 'material') as m,
           sum(i.amount) filter (where i.concept <> 'material') as c
    from erp.cost_inputs i where i.month_id = p_month and i.product_id is not null group by i.center_id, i.product_id)
  select x.center_id, x.product_id, sum(coalesce(x.m, 0)), sum(coalesce(x.c, 0))
  from (select * from alloc union all select * from direct) x
  group by x.center_id, x.product_id;
$function$
;
