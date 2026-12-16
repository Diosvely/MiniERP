-- =====================================================================
-- erp.labour_variance · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.labour_variance(p_month uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare m erp.cost_months; v_pay boolean; v_rows jsonb; v_tot jsonb;
begin
  select * into m from erp.cost_months where id = p_month;
  if not found or not erp.can_report(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  v_pay := erp.cost_has_payroll(p_month);

  with act as (select a.center_id, sum(a.eu_conv) as act from erp.cost_activity(p_month) a group by a.center_id),
  inp as (
    select i.center_id,
           coalesce(sum(i.amount) filter (where i.concept = 'labour'), 0) as mo,
           coalesce(sum(i.quantity) filter (where i.source = 'payroll'), 0) as hrs,
           coalesce(sum(i.amount) filter (where i.concept <> 'labour'), 0) as other
    from erp.cost_month_inputs(p_month) i where i.concept <> 'material' group by i.center_id),
  sub as (select * from erp.cost_subactivity(p_month)),
  al as (select a.center_id, sum(a.conversion) as conv from erp.cost_allocations(p_month) a group by a.center_id),
  std as (
    select a.center_id, sum(round(a.eu_conv * sl.price, 2)) as std
    from erp.cost_activity(p_month) a
    join erp.cost_standard_lines(m.company_id, m.year) sl on sl.center_id = a.center_id and sl.product_id = a.product_id and sl.kind = 'conversion'
    group by a.center_id),
  b as (
    select c.code, c.name, c.name_en, c.sort, c.kind, c.out_unit, c.normal_capacity as cap, act.act,
           r.labour_hours as hu, r.labour_rate as sr,
           coalesce(inp.mo, 0) as mo, coalesce(inp.hrs, 0) as hrs, coalesce(inp.other, 0) as other,
           coalesce(sub.subactivity, 0) as sub, coalesce(al.conv, 0) as conv, std.std,
           case when c.normal_capacity > 0 and act.act < c.normal_capacity then 1 - act.act / c.normal_capacity else 0 end as idle
    from erp.cost_centers c join act on act.center_id = c.id
    left join erp.cost_standard_rates r on r.company_id = c.company_id and r.year = m.year and r.center_id = c.id
    left join inp on inp.center_id = c.id left join sub on sub.center_id = c.id
    left join al on al.center_id = c.id left join std on std.center_id = c.id
    where c.company_id = m.company_id and c.kind in ('production', 'finished')),
  k as (
    select b.*, (b.hu is not null and b.sr is not null and v_pay and b.hrs > 0) as ok,
           round(b.hu * b.act, 3) as sh, round(b.mo * b.idle, 2) as sub_mo,
           case when b.std is not null then b.conv - b.std end as conv_var
    from b),
  v as (
    select k.*,
           case when k.ok then round(k.mo - k.sr * k.hrs, 2) end as rate_var,
           case when k.ok then round((k.hrs - k.sh) * k.sr, 2) end as eff_var,
           case when k.ok then round(k.sh * k.sr, 2) end as std_mo
    from k),
  w as (
    select v.*, case when v.ok then v.rate_var + v.eff_var - v.sub_mo end as effect,
           -- los demás costes del centro, medidos por su cuenta: real − su subactividad − su parte de la tasa estándar
           case when v.std is null then null
                when v.ok then round(v.other - (v.sub - v.sub_mo) - (v.std - v.std_mo), 2)
                else v.conv_var end as other_var
    from v)
  select jsonb_agg(jsonb_build_object('center', w.code, 'name', w.name, 'name_en', w.name_en, 'kind', w.kind, 'unit', w.out_unit,
           'capacity', w.cap, 'activity', w.act, 'analysed', w.ok,
           'actual_hours', case when v_pay then w.hrs end, 'std_hours_per_unit', w.hu, 'std_hours', w.sh,
           'labour', w.mo, 'actual_rate', case when w.hrs > 0 then round(w.mo / w.hrs, 6) end, 'std_rate', w.sr,
           'std_labour', w.std_mo, 'rate_variance', w.rate_var, 'efficiency_variance', w.eff_var,
           'labour_subactivity', case when w.ok then w.sub_mo end, 'effect', w.effect,
           'conversion_variance', w.conv_var, 'other_variance', w.other_var,
           'check', case when w.conv_var is not null then w.conv_var - coalesce(w.effect, 0) - coalesce(w.other_var, 0) end)
           order by w.sort, w.code),
         jsonb_build_object(
           'actual_hours', sum(w.hrs) filter (where w.ok), 'std_hours', sum(w.sh) filter (where w.ok),
           'labour', sum(w.mo) filter (where w.ok), 'std_labour', sum(w.std_mo) filter (where w.ok),
           'rate_variance', coalesce(sum(w.rate_var), 0), 'efficiency_variance', coalesce(sum(w.eff_var), 0),
           'labour_subactivity', coalesce(sum(w.sub_mo) filter (where w.ok), 0), 'effect', coalesce(sum(w.effect), 0),
           'conversion_variance', coalesce(sum(w.conv_var), 0), 'other_variance', coalesce(sum(w.other_var), 0))
  into v_rows, v_tot
  from w;

  return jsonb_build_object('month', jsonb_build_object('id', m.id, 'year', m.year, 'month', m.month, 'status', m.status),
    'source', case when v_pay then 'payroll' else 'parte' end,
    'centers', coalesce(v_rows, '[]'), 'totals', coalesce(v_tot, '{}'),
    'payroll', erp.cost_payroll_summary(p_month),
    -- AF-100: las horas de la nómina son las pagadas (con vacaciones y ausencias); si el estándar está en horas
    -- trabajadas, esa diferencia sale como ineficiencia
    'paid_hours', true);
end $function$
;
