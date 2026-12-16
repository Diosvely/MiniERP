-- =====================================================================
-- erp.cost_allocations · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0111_process_costing 0112_process_costing_wip 0113_standard_costing 0114_contribution_margin 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_allocations(p_month uuid)
 RETURNS TABLE(center_id uuid, product_id uuid, materials numeric, conversion numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with sub as (select s.center_id, s.subactivity from erp.cost_subactivity(p_month) s where s.subactivity <> 0),
  fx as (   -- los costes fijos de cada centro: comunes (product_id nulo) y directos a cada producto
    select i.center_id, i.product_id, sum(i.amount) as fixed
    from erp.cost_month_inputs(p_month) i where i.month_id = p_month and i.concept <> 'material' and i.behavior = 'fixed'
    group by i.center_id, i.product_id),
  fx_share as (
    select f.center_id, f.product_id, f.fixed, s.subactivity,
           round(s.subactivity * f.fixed / nullif(sum(f.fixed) over (partition by f.center_id), 0), 2) as s0,
           row_number() over (partition by f.center_id order by (f.product_id is null) desc, f.fixed desc, f.product_id) as rn
    from fx f join sub s on s.center_id = f.center_id),
  sub_split as (   -- lo que se resta en cada sitio; el redondeo, al primero (los comunes, si los hay)
    select x.center_id, x.product_id,
           case when x.rn = 1 then x.subactivity - sum(x.s0) over (partition by x.center_id) + x.s0 else x.s0 end as sub
    from fx_share x),
  pool as (   -- lo que hay que repartir en cada centro: materiales y conversión sin producto (menos su parte de subactividad)
    select i.center_id, sum(i.amount) filter (where i.concept = 'material') as mat,
           sum(i.amount) filter (where i.concept <> 'material')
             - coalesce((select ss.sub from sub_split ss where ss.center_id = i.center_id and ss.product_id is null), 0) as conv
    from erp.cost_month_inputs(p_month) i where i.month_id = p_month and i.product_id is null group by i.center_id),
  base as (
    select a.center_id, a.product_id, p.code, a.eu_mat as qm, a.eu_conv as qc
    from erp.cost_activity(p_month) a join erp.cost_products p on p.id = a.product_id),
  shares as (
    select b.center_id, b.product_id, b.code, b.qm, b.qc,
           sum(b.qm) over (partition by b.center_id) as tqm, sum(b.qc) over (partition by b.center_id) as tqc,
           row_number() over (partition by b.center_id order by b.code desc) as rn, pl.mat, pl.conv
    from base b join pool pl on pl.center_id = b.center_id),
  rounded as (
    select s.*, case when s.tqm > 0 then round(coalesce(s.mat, 0) * s.qm / s.tqm, 2) else 0 end as m0,
           case when s.tqc > 0 then round(coalesce(s.conv, 0) * s.qc / s.tqc, 2) else 0 end as c0 from shares s),
  alloc as (
    select r.center_id, r.product_id,
           case when r.rn = 1 then coalesce(r.mat, 0) - coalesce(sum(r.m0) over (partition by r.center_id), 0) + r.m0 else r.m0 end as m,
           case when r.rn = 1 then coalesce(r.conv, 0) - coalesce(sum(r.c0) over (partition by r.center_id), 0) + r.c0 else r.c0 end as c
    from rounded r),
  direct as (   -- lo cargado directamente a un producto (menos su parte de subactividad)
    select i.center_id, i.product_id, sum(i.amount) filter (where i.concept = 'material') as m,
           sum(i.amount) filter (where i.concept <> 'material')
             - coalesce((select ss.sub from sub_split ss where ss.center_id = i.center_id and ss.product_id = i.product_id), 0) as c
    from erp.cost_month_inputs(p_month) i where i.month_id = p_month and i.product_id is not null group by i.center_id, i.product_id)
  select x.center_id, x.product_id, sum(coalesce(x.m, 0)), sum(coalesce(x.c, 0))
  from (select * from alloc union all select * from direct) x
  group by x.center_id, x.product_id;
$function$
;
