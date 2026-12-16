-- =====================================================================
-- 0119 · v0.80.0 · COSTES VI: abril con la nómina real y la desviación de mano de obra (tarifa y eficiencia) (ADR 0091)
-- ---------------------------------------------------------------------
-- Diseño v0.80.0 (16-12-2026), primera versión del plan de gestión (0.80 a 0.88). Criterios de Control: AF-98 (tarifa
-- y eficiencia), AF-99 (qué entra en el €/h) y AF-100 (datos del caso).
--   · La ficha anual, ampliada (AF-98): por centro de fábrica, las horas estándar por unidad de su base y el €/h
--     estándar (cost_standard_rates.labour_hours y labour_rate). Es la parte de mano de obra de los fijos que ya forman
--     la tasa: las tasas y el estándar por caja no cambian.
--   · Una sola fuente de mano de obra: la nómina. En un mes con nómina contabilizada (la del mes o una liquidación), la
--     mano de obra del parte de costes no se suma: la pone erp.payroll_center_cost, repartida por las horas de cada
--     centro (erp.cost_month_inputs, que leen todos los cálculos de costes).
--   · Qué entra en el €/h (AF-99): el bruto con la prorrata de pagas y la Seguridad Social de la empresa. La
--     indemnización (641) y las vacaciones de un finiquito con su Seguridad Social (la liquidación complementaria) no
--     entran: van, aparte, a lo no incorporable. El zoom de gastos de personal lo sigue enseñando todo.
--   · erp.labour_variance(mes): por centro, €/h real, horas estándar del trabajo del mes, tarifa, eficiencia,
--     subactividad de la mano de obra y su efecto en el coste del producto; y el puente con la desviación de conversión
--     (tarifa + eficiencia − subactividad de la MO + desviación de los demás costes del centro).
--   · Solo análisis, sin asiento: la valoración sigue a coste real menos la subactividad (ADR 0085, punto 7).
--   · Caso «Salsas Laurisilva»: abril en costes (compras, suministros, seguro, amortización y parte), en borrador.
--   · Control sobre la v0.79 (AF-94, AF-95 y AF-96): exención del despido objetivo hasta la del improcedente; tope de
--     720 días antes del 12-02-2012; lo pactado solo en improcedente u objetivo.
-- Pruebas: fase 103 (nueva) y fase 102 (AF-94 a AF-96). Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) La ficha anual: horas estándar y €/h estándar por centro (AF-98)
-- ---------------------------------------------------------------------
alter table erp.cost_standard_rates add column if not exists labour_hours numeric(14, 6) check (labour_hours >= 0);
alter table erp.cost_standard_rates add column if not exists labour_rate numeric(14, 4) check (labour_rate >= 0);
comment on column erp.cost_standard_rates.labour_hours is 'Standard labour hours per unit of the centre base (AF-98). Null: the centre has no efficiency analysis (general factory costs)';
comment on column erp.cost_standard_rates.labour_rate is 'Standard cost of one labour hour (AF-98): gross pay with prorated extra payments plus employer social security';

-- La ficha de costo de un año (la de la 0113, con las horas y el €/h estándar de cada centro). La mano de obra estándar a
-- capacidad normal (horas × €/h × capacidad) es parte de los fijos del centro: no puede pasar de ellos.
create or replace function erp.cost_put_standards(v_company uuid, v_year int, p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare c jsonb; v_center erp.cost_centers; v_prod uuid; n_r int := 0; n_l int := 0; v_h numeric; v_r numeric; v_fixed numeric;
begin
  if v_year is null then raise exception 'Choose the year of the standard cost card'; end if;
  if p ? 'rates' then
    delete from erp.cost_standard_rates where company_id = v_company and year = v_year;
    for c in select * from jsonb_array_elements(p->'rates') loop
      select * into v_center from erp.cost_centers where company_id = v_company and code = upper(c->>'center');
      if not found or v_center.kind not in ('production', 'finished') then raise exception 'Unknown production centre: %', c->>'center'; end if;
      v_h := nullif(c->>'labour_hours', '')::numeric;
      v_r := nullif(c->>'labour_rate', '')::numeric;
      v_fixed := coalesce((c->>'fixed_cost')::numeric, 0);
      if (v_h is null) <> (v_r is null) then
        raise exception 'Centre %: give both the standard hours and the standard cost of one hour (or neither)', v_center.code;
      end if;
      if v_h is not null and v_center.normal_capacity is not null and round(v_h * v_r * v_center.normal_capacity, 2) > v_fixed then
        raise exception 'Centre %: the standard labour at normal capacity (%) is more than the fixed costs of the rate (%)',
          v_center.code, round(v_h * v_r * v_center.normal_capacity, 2), v_fixed;
      end if;
      insert into erp.cost_standard_rates (company_id, year, center_id, fixed_cost, variable_rate, labour_hours, labour_rate)
      values (v_company, v_year, v_center.id, v_fixed, coalesce((c->>'variable_rate')::numeric, 0), v_h, v_r);
      n_r := n_r + 1;
    end loop;
  end if;
  if p ? 'lines' then
    delete from erp.cost_standards where company_id = v_company and year = v_year;
    for c in select * from jsonb_array_elements(p->'lines') loop
      select * into v_center from erp.cost_centers where company_id = v_company and code = upper(c->>'center');
      if not found or v_center.kind not in ('production', 'finished') then raise exception 'Unknown production centre: %', c->>'center'; end if;
      select id into v_prod from erp.cost_products where company_id = v_company and code = upper(c->>'product');
      if v_prod is null then raise exception 'Unknown product: %', c->>'product'; end if;
      if c->>'kind' = 'material' and (c->>'std_price') is null then raise exception 'A material of the cost card needs its standard price'; end if;
      n_l := n_l + 1;
      insert into erp.cost_standards (company_id, year, product_id, center_id, kind, concept, unit, norm, std_price, sort)
      values (v_company, v_year, v_prod, v_center.id, c->>'kind',
              case when c->>'kind' = 'conversion' then 'conversion' else btrim(c->>'concept') end,
              nullif(c->>'unit', ''), (c->>'norm')::numeric,
              case when c->>'kind' = 'conversion' then null else (c->>'std_price')::numeric end, n_l);
    end loop;
  end if;
  return jsonb_build_object('rates', n_r, 'lines', n_l);
end $$;
revoke all on function erp.cost_put_standards(uuid, int, jsonb) from public, anon, authenticated;

-- La pantalla «Ficha de costo» (la de la 0113, con las horas y el €/h estándar de cada centro y su mano de obra estándar
-- a capacidad normal)
create or replace function erp.cost_standard_sheet(p_company uuid, p_year int)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_rates jsonb; v_lines jsonb; v_products jsonb;
begin
  if p_company is null or not erp.can_report(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select jsonb_agg(jsonb_build_object('center', c.code, 'name', c.name, 'name_en', c.name_en, 'unit', c.out_unit, 'base', c.base,
           'capacity', c.normal_capacity, 'fixed_cost', r.fixed_cost, 'variable_rate', r.variable_rate,
           'fixed_rate', round(r.fixed_cost / nullif(c.normal_capacity, 0), 6),
           'rate', round(r.fixed_cost / nullif(c.normal_capacity, 0) + r.variable_rate, 6),
           'labour_hours', r.labour_hours, 'labour_rate', r.labour_rate,
           'labour_per_unit', round(r.labour_hours * r.labour_rate, 6),
           'labour_std', round(r.labour_hours * r.labour_rate * c.normal_capacity, 2),
           'hours_at_capacity', round(r.labour_hours * c.normal_capacity, 3)) order by c.sort, c.code)
  into v_rates
  from erp.cost_standard_rates r join erp.cost_centers c on c.id = r.center_id
  where r.company_id = p_company and r.year = p_year;

  select jsonb_agg(jsonb_build_object('product', p.code, 'center', c.code, 'kind', l.kind, 'concept', l.concept, 'unit', l.unit,
           'norm', l.norm, 'price', l.price, 'amount', l.amount) order by p.sort, p.code, c.sort, c.code, l.kind desc, l.sort)
  into v_lines
  from erp.cost_standard_lines(p_company, p_year) l join erp.cost_products p on p.id = l.product_id join erp.cost_centers c on c.id = l.center_id;

  select jsonb_agg(jsonb_build_object('product', p.code, 'name', p.name, 'name_en', p.name_en, 'jars_per_box', p.jars_per_box,
           'per_box', (select round(sum(l.amount), 6) from erp.cost_standard_lines(p_company, p_year) l where l.product_id = p.id),
           'centers', (select jsonb_agg(jsonb_build_object('center', x.code, 'materials', x.m, 'conversion', x.cv, 'total', x.m + x.cv) order by x.sort, x.code)
                       from (select c.code, c.sort, round(coalesce(sum(l.amount) filter (where l.kind = 'material'), 0), 6) as m,
                                    round(coalesce(sum(l.amount) filter (where l.kind = 'conversion'), 0), 6) as cv
                             from erp.cost_standard_lines(p_company, p_year) l join erp.cost_centers c on c.id = l.center_id
                             where l.product_id = p.id group by c.code, c.sort) x)) order by p.sort, p.code)
  into v_products
  from erp.cost_products p
  where p.company_id = p_company and exists (select 1 from erp.cost_standards s where s.product_id = p.id and s.year = p_year);

  return jsonb_build_object('company_id', p_company, 'year', p_year,
    'years', coalesce((select jsonb_agg(distinct s.year) from erp.cost_standards s where s.company_id = p_company), '[]'),
    'rates', coalesce(v_rates, '[]'), 'lines', coalesce(v_lines, '[]'), 'products', coalesce(v_products, '[]'));
end $$;

-- ---------------------------------------------------------------------
-- 2) Una sola fuente de mano de obra: la nómina (§2.2 y §2.3, AF-99)
-- ---------------------------------------------------------------------
-- El coste de cada trabajador por centro PARA EL COSTE DEL PRODUCTO (interna). Como erp.payroll_center_split (que sigue
-- igual para la nómina y el zoom), repartido por las horas de cada centro, pero sin la indemnización ni, en una
-- liquidación, las vacaciones no disfrutadas y su Seguridad Social (la liquidación complementaria): esas dos van aparte
-- (indemnity y holidays). Sin horas, el coste queda sin centro (center_id nulo).
create or replace function erp.payroll_center_cost(p_run uuid)
returns table (employee_id uuid, center_id uuid, hours numeric, amount numeric, indemnity numeric, holidays numeric)
language sql stable security definer set search_path = erp, public as $$
  with r as (select * from erp.payroll_runs where id = p_run),
  s as (
    select ps.employee_id, ps.salary + ps.extra_accrual + ps.ss_employer - x.hol - x.comp as cost,
           ps.indemnity, x.hol + x.comp as holidays
    from erp.payslips ps join r on r.id = ps.run_id
    cross join lateral (
      select coalesce(sum(l.amount) filter (where r.kind = 'termination' and l.section = 'earning' and l.concept = 'holidays'), 0) as hol,
             coalesce(sum(l.amount) filter (where r.kind = 'termination' and l.section = 'employer' and l.concept like 'comp\_%'), 0) as comp
      from erp.payslip_lines l where l.run_id = ps.run_id and l.employee_id = ps.employee_id) x),
  h as (
    select s.*, ph.center_id, ph.normal_hours + ph.extra_hours as hrs,
           sum(ph.normal_hours + ph.extra_hours) over (partition by s.employee_id) as tot,
           row_number() over (partition by s.employee_id order by cc.sort, cc.code) as k,
           count(*) over (partition by s.employee_id) as n
    from s join r on true
    join erp.payroll_hours ph on ph.employee_id = s.employee_id and ph.period = r.period
    join erp.cost_centers cc on cc.id = ph.center_id
    where ph.normal_hours + ph.extra_hours > 0),
  shares as (select h.*, round(h.cost * h.hrs / h.tot, 2) as share from h)
  select x.employee_id, x.center_id, x.hrs,
         case when x.k = x.n then x.cost - coalesce(sum(x.share) over (partition by x.employee_id order by x.k rows between unbounded preceding and 1 preceding), 0)
              else x.share end,
         case when x.k = 1 then x.indemnity else 0 end, case when x.k = 1 then x.holidays else 0 end
  from shares x
  union all
  select s.employee_id, null, 0, s.cost, s.indemnity, s.holidays from s where not exists (select 1 from h where h.employee_id = s.employee_id);
$$;
revoke all on function erp.payroll_center_cost(uuid) from public, anon, authenticated;

-- ¿Tiene el mes de costes una nómina contabilizada (la del mes o una liquidación dentro del mes)? (interna)
create or replace function erp.cost_has_payroll(p_month uuid)
returns boolean language sql stable security definer set search_path = erp, public as $$
  select exists (select 1 from erp.cost_months m join erp.payroll_runs r on r.company_id = m.company_id and r.status = 'posted'
                 and r.period between make_date(m.year, m.month, 1) and (make_date(m.year, m.month, 1) + interval '1 month - 1 day')::date
                 where m.id = p_month);
$$;
revoke all on function erp.cost_has_payroll(uuid) from public, anon, authenticated;

-- La mano de obra de las nóminas del mes, por centro (interna): horas pagadas, coste para el producto y lo que va aparte
create or replace function erp.cost_payroll_labour(p_month uuid)
returns table (center_id uuid, hours numeric, amount numeric, indemnity numeric, holidays numeric)
language sql stable security definer set search_path = erp, public as $$
  select x.center_id, sum(x.hours), sum(x.amount), sum(x.indemnity), sum(x.holidays)
  from erp.cost_months m
  join erp.payroll_runs r on r.company_id = m.company_id and r.status = 'posted'
   and r.period between make_date(m.year, m.month, 1) and (make_date(m.year, m.month, 1) + interval '1 month - 1 day')::date
  cross join lateral erp.payroll_center_cost(r.id) x
  where m.id = p_month
  group by x.center_id;
$$;
revoke all on function erp.cost_payroll_labour(uuid) from public, anon, authenticated;

-- Los costes del mes que leen los cálculos (interna): los del parte y, si el mes tiene nómina, la mano de obra de la
-- nómina EN LUGAR de la del parte (§2.2). Columnas de erp.cost_inputs + source:
--   parte · payroll (mano de obra por centro; quantity = horas pagadas) · payroll_unassigned (sin horas: no incorporable)
--   payroll_indemnity (641) y payroll_holidays (vacaciones del finiquito y su SS): no incorporables (AF-99)
create or replace function erp.cost_month_inputs(p_month uuid)
returns table (id uuid, month_id uuid, company_id uuid, center_id uuid, product_id uuid, account text, concept text,
               description text, quantity numeric, unit text, amount numeric, sort int, behavior text, source text)
language sql stable security definer set search_path = erp, public as $$
  with m as (select cm.id, cm.company_id, erp.cost_has_payroll(cm.id) as pay from erp.cost_months cm where cm.id = p_month),
  pl as (select * from erp.cost_payroll_labour(p_month)),
  outc as (select c.id from erp.cost_centers c join m on c.company_id = m.company_id where c.kind = 'outside' order by c.sort, c.code limit 1)
  select i.id, i.month_id, i.company_id, i.center_id, i.product_id, i.account, i.concept, i.description, i.quantity::numeric, i.unit,
         i.amount::numeric, i.sort, i.behavior, 'parte'
  from erp.cost_inputs i join m on m.id = i.month_id
  where not (m.pay and i.concept = 'labour')
  union all
  select null, m.id, m.company_id, pl.center_id, null, '64', 'labour', 'Mano de obra de la nómina', pl.hours, null, pl.amount,
         (900 + row_number() over (order by c.sort, c.code))::int, 'fixed', 'payroll'
  from m join pl on pl.center_id is not null join erp.cost_centers c on c.id = pl.center_id
  where m.pay and pl.amount <> 0
  union all
  select null, m.id, m.company_id, outc.id, null, '64', 'labour', 'Nómina sin horas por centro', 0, null, pl.amount, 990, 'fixed', 'payroll_unassigned'
  from m join pl on pl.center_id is null join outc on true
  where m.pay and pl.amount <> 0
  union all
  select null, m.id, m.company_id, outc.id, null, '641', 'labour', 'Indemnizaciones (fuera del coste del producto)', null, null,
         sum(pl.indemnity), 991, 'fixed', 'payroll_indemnity'
  from m join pl on true join outc on true where m.pay group by m.id, m.company_id, outc.id having sum(pl.indemnity) <> 0
  union all
  select null, m.id, m.company_id, outc.id, null, '64', 'labour', 'Vacaciones del finiquito y su Seguridad Social (fuera del coste)', null, null,
         sum(pl.holidays), 992, 'fixed', 'payroll_holidays'
  from m join pl on true join outc on true where m.pay group by m.id, m.company_id, outc.id having sum(pl.holidays) <> 0;
$$;
revoke all on function erp.cost_month_inputs(uuid) from public, anon, authenticated;

-- De dónde sale la mano de obra del mes, para las pantallas (interna)
create or replace function erp.cost_payroll_summary(p_month uuid)
returns jsonb language sql stable security definer set search_path = erp, public as $$
  select jsonb_build_object('source', case when erp.cost_has_payroll(p_month) then 'payroll' else 'parte' end,
    'centers', coalesce((select jsonb_agg(jsonb_build_object('center', c.code, 'hours', pl.hours, 'amount', pl.amount) order by c.sort, c.code)
                         from erp.cost_payroll_labour(p_month) pl join erp.cost_centers c on c.id = pl.center_id), '[]'),
    'unassigned', coalesce((select sum(pl.amount) from erp.cost_payroll_labour(p_month) pl where pl.center_id is null), 0),
    'indemnity', coalesce((select sum(pl.indemnity) from erp.cost_payroll_labour(p_month) pl), 0),
    'holidays', coalesce((select sum(pl.holidays) from erp.cost_payroll_labour(p_month) pl), 0),
    'ignored', coalesce((select sum(i.amount) from erp.cost_inputs i where i.month_id = p_month and i.concept = 'labour'
                         and erp.cost_has_payroll(p_month)), 0));
$$;
revoke all on function erp.cost_payroll_summary(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 3) Los cálculos de costes leen erp.cost_month_inputs (el resto, igual que en la 0113, la 0114 y la 0115)
-- ---------------------------------------------------------------------

CREATE OR REPLACE FUNCTION erp.cost_subactivity(p_month uuid)
 RETURNS TABLE(center_id uuid, capacity numeric, activity numeric, fixed_cost numeric, variable_cost numeric, subactivity numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with act as (select a.center_id, sum(a.eu_conv) as a from erp.cost_activity(p_month) a group by a.center_id),
  fx as (
    select i.center_id, coalesce(sum(i.amount) filter (where i.behavior = 'fixed'), 0) as fixed,
           coalesce(sum(i.amount) filter (where i.behavior is distinct from 'fixed'), 0) as variable
    from erp.cost_month_inputs(p_month) i where i.month_id = p_month and i.concept <> 'material' group by i.center_id)
  select c.id, c.normal_capacity, coalesce(act.a, 0), coalesce(fx.fixed, 0), coalesce(fx.variable, 0),
         case when c.normal_capacity > 0 and coalesce(act.a, 0) < c.normal_capacity
              then round(coalesce(fx.fixed, 0) * (1 - coalesce(act.a, 0) / c.normal_capacity), 2) else 0 end
  from erp.cost_months m join erp.cost_centers c on c.company_id = m.company_id
  left join act on act.center_id = c.id left join fx on fx.center_id = c.id
  where m.id = p_month and c.kind in ('production', 'finished');
$function$

;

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

CREATE OR REPLACE FUNCTION erp.cost_month_calc(p_month uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  m erp.cost_months; v_from date; v_to date; v_prev uuid; v_ready boolean;
  v_steps jsonb; v_products jsonb; v_scrap jsonb; v_wip jsonb; v_wh jsonb; v_balance jsonb; v_outside numeric; v_out jsonb;
  v_mat numeric; v_conv numeric; v_over numeric; v_prod numeric; v_fin numeric;
  v_finished numeric; v_wip_close numeric; v_wip_open numeric; v_abn numeric;
  v_sub numeric; v_subs jsonb; v_lines jsonb; v_by_center jsonb; v_by_product jsonb; v_standard jsonb;
begin
  select * into m from erp.cost_months where id = p_month;
  if not found or not erp.can_report(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  v_from := make_date(m.year, m.month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  v_prev := erp.cost_prev_month(p_month);
  -- ¿Están cerradas todas las anteriores? (si no, la existencia inicial aún puede cambiar)
  v_ready := not exists (select 1 from erp.cost_months x where x.company_id = m.company_id and x.status = 'draft'
                         and (x.year, x.month) < (m.year, m.month));

  -- Fase a fase, por producto: lo recibido del centro anterior + lo añadido en el centro − lo que se queda en curso −
  -- la merma anormal = lo que pasa al siguiente
  with recursive
  fl as (
    select f.product_id, f.center_id, c.code as center, c.sort, c.kind, c.out_unit, c.base, c.normal_scrap_pct,
           f.qty_in, f.qty_out, f.qty_scrap, f.wip_qty, f.wip_pct,
           case when c.normal_scrap_pct is null then f.qty_scrap
                else least(f.qty_scrap, round(f.qty_in * c.normal_scrap_pct / 100, 3)) end as normal_scrap,
           case when c.normal_scrap_pct is null then 0
                else greatest(f.qty_scrap - round(f.qty_in * c.normal_scrap_pct / 100, 3), 0) end as abnormal_scrap,
           coalesce(a.materials, 0) as materials, coalesce(a.conversion, 0) as conversion,
           coalesce(w.qty, 0) as open_qty, coalesce(w.value_material, 0) as open_m, coalesce(w.value_conversion, 0) as open_c,
           row_number() over (partition by f.product_id order by c.sort, c.code) as step
    from erp.cost_flows f join erp.cost_centers c on c.id = f.center_id
    left join erp.cost_allocations(p_month) a on a.center_id = f.center_id and a.product_id = f.product_id
    left join erp.cost_wip w on w.month_id = v_prev and w.center_id = f.center_id and w.product_id = f.product_id
    where f.month_id = p_month),
  chain as (
    select fl.*, 0::numeric as received, s.*
    from fl cross join lateral erp.cost_step(0, fl.open_m, fl.open_c, fl.materials, fl.conversion, fl.qty_out, fl.wip_qty,
                                             fl.wip_pct, fl.abnormal_scrap) s
    where fl.step = 1
    union all
    select fl.*, ch.transferred, s.*
    from fl join chain ch on ch.product_id = fl.product_id and fl.step = ch.step + 1
    cross join lateral erp.cost_step(ch.transferred, fl.open_m, fl.open_c, fl.materials, fl.conversion, fl.qty_out, fl.wip_qty,
                                     fl.wip_pct, fl.abnormal_scrap) s)
  select jsonb_agg(jsonb_build_object('product', p.code, 'center', ch.center, 'step', ch.step, 'kind', ch.kind,
           'unit', ch.out_unit, 'base', ch.base, 'qty_in', ch.qty_in, 'qty_out', ch.qty_out, 'qty_scrap', ch.qty_scrap,
           'normal_scrap_pct', ch.normal_scrap_pct, 'normal_scrap', ch.normal_scrap, 'abnormal_scrap', ch.abnormal_scrap,
           'wip_qty', ch.wip_qty, 'wip_pct', ch.wip_pct, 'open_wip_qty', ch.open_qty, 'open_wip', ch.open_m + ch.open_c,
           'eq_mat', ch.eq_mat, 'eq_conv', ch.eq_conv, 'mat_unit', ch.mat_unit, 'conv_unit', ch.conv_unit,
           'received', ch.received, 'materials', ch.materials, 'conversion', ch.conversion,
           'added', ch.materials + ch.conversion, 'gross', ch.gross,
           'wip_material', ch.wip_mat, 'wip_conversion', ch.wip_conv, 'wip_value', ch.wip_mat + ch.wip_conv,
           'abnormal_cost', ch.abnormal_cost, 'accumulated', ch.transferred,
           'unit_cost', case when ch.qty_out > 0 then round(ch.transferred / ch.qty_out, 6) end)
           order by p.sort, p.code, ch.step) into v_steps
  from chain ch join erp.cost_products p on p.id = ch.product_id;

  -- Por producto: el coste de producción (lo que sale del último centro), las cajas y el coste por caja y por frasco
  select jsonb_agg(y.x order by y.sort, y.code) into v_products from (
    select p.sort, p.code, jsonb_build_object('product', p.code, 'name', p.name, 'name_en', p.name_en, 'jars_per_box', p.jars_per_box,
             'kg_per_jar', p.kg_per_jar, 'sale_price', p.sale_price,
             'cost', (s->>'accumulated')::numeric, 'boxes', (s->>'qty_out')::numeric,
             'per_box', case when (s->>'qty_out')::numeric > 0 then round((s->>'accumulated')::numeric / (s->>'qty_out')::numeric, 6) end,
             'per_jar', case when (s->>'qty_out')::numeric > 0 then round((s->>'accumulated')::numeric / (s->>'qty_out')::numeric / p.jars_per_box, 6) end,
             'sold', (select cs.boxes from erp.cost_sales cs where cs.month_id = p_month and cs.product_id = p.id)) as x
    from erp.cost_products p
    join lateral (select s from jsonb_array_elements(coalesce(v_steps, '[]')) s where s->>'product' = p.code
                  order by (s->>'step')::int desc limit 1) last on true
    where p.company_id = m.company_id) y;

  -- La merma: la normal (informativa: al coste por unidad que entra, la absorben las unidades buenas) y la anormal
  -- (a la PyG: al coste por unidad buena esperada del centro)
  select jsonb_agg(jsonb_build_object('product', s->>'product', 'center', s->>'center', 'qty', (s->>'qty_scrap')::numeric,
           'normal_pct', (s->>'normal_scrap_pct')::numeric, 'normal_qty', (s->>'normal_scrap')::numeric,
           'unit_cost', round(((s->>'materials')::numeric + (s->>'conversion')::numeric) / (s->>'qty_in')::numeric, 6),
           'cost', round((s->>'normal_scrap')::numeric * ((s->>'materials')::numeric + (s->>'conversion')::numeric) / (s->>'qty_in')::numeric, 2),
           'abnormal_qty', (s->>'abnormal_scrap')::numeric,
           'abnormal_unit_cost', case when (s->>'abnormal_scrap')::numeric > 0
                                      then round((s->>'abnormal_cost')::numeric / (s->>'abnormal_scrap')::numeric, 6) end,
           'abnormal_cost', (s->>'abnormal_cost')::numeric)
           order by t.o) into v_scrap
  from jsonb_array_elements(coalesce(v_steps, '[]')) with ordinality as t(s, o)
  where (s->>'qty_scrap')::numeric > 0 and (s->>'qty_in')::numeric > 0;

  -- La producción en curso: la final (del mes) y la inicial (del mes anterior cerrado)
  select jsonb_agg(jsonb_build_object('product', s->>'product', 'center', s->>'center', 'unit', s->>'unit',
           'qty', (s->>'wip_qty')::numeric, 'pct', (s->>'wip_pct')::numeric,
           'eq_conv', (s->>'wip_qty')::numeric * (s->>'wip_pct')::numeric / 100,
           'mat_unit', (s->>'mat_unit')::numeric, 'conv_unit', (s->>'conv_unit')::numeric,
           'value_material', (s->>'wip_material')::numeric, 'value_conversion', (s->>'wip_conversion')::numeric,
           'value', (s->>'wip_value')::numeric, 'open_qty', (s->>'open_wip_qty')::numeric, 'open_value', (s->>'open_wip')::numeric)
           order by t.o) into v_wip
  from jsonb_array_elements(coalesce(v_steps, '[]')) with ordinality as t(s, o)
  where (s->>'wip_qty')::numeric > 0 or (s->>'open_wip')::numeric <> 0;

  -- Totales de la analítica
  select coalesce(sum(i.amount) filter (where c.kind = 'production' and i.concept = 'material'), 0),
         coalesce(sum(i.amount) filter (where c.kind = 'production' and i.concept <> 'material'), 0),
         coalesce(sum(i.amount) filter (where c.kind = 'finished'), 0),
         coalesce(sum(i.amount) filter (where c.kind = 'outside'), 0)
  into v_mat, v_conv, v_over, v_outside
  from erp.cost_month_inputs(p_month) i join erp.cost_centers c on c.id = i.center_id where i.month_id = p_month;
  v_prod := v_mat + v_conv + v_over;
  select coalesce(sum((x->>'cost')::numeric), 0) into v_finished from jsonb_array_elements(coalesce(v_products, '[]')) x;
  select coalesce(sum((x->>'wip_value')::numeric), 0), coalesce(sum((x->>'open_wip')::numeric), 0),
         coalesce(sum((x->>'abnormal_cost')::numeric), 0)
  into v_wip_close, v_wip_open, v_abn from jsonb_array_elements(coalesce(v_steps, '[]')) x;

  -- v0.74.0 · La subactividad de cada centro (norma 4.ª.2.b): fuera del coste, a la PyG
  select jsonb_agg(jsonb_build_object('center', c.code, 'name', c.name, 'name_en', c.name_en, 'unit', c.out_unit, 'base', c.base,
           'capacity', s.capacity, 'activity', s.activity,
           'pct', case when s.capacity > 0 then round(s.activity / s.capacity * 100, 2) end,
           'fixed', s.fixed_cost, 'variable', s.variable_cost, 'actual', s.fixed_cost + s.variable_cost,
           'subactivity', s.subactivity, 'absorbed', s.fixed_cost + s.variable_cost - s.subactivity,
           'rate', case when s.activity > 0 then round((s.fixed_cost + s.variable_cost - s.subactivity) / s.activity, 6) end)
           order by c.sort, c.code), coalesce(sum(s.subactivity), 0)
  into v_subs, v_sub
  from erp.cost_subactivity(p_month) s join erp.cost_centers c on c.id = s.center_id
  where exists (select 1 from erp.cost_flows f where f.month_id = p_month and f.center_id = s.center_id);

  -- v0.74.0 · Las desviaciones frente a la ficha de costo del año, sobre el trabajo hecho en el mes:
  --   precio:      (precio real − estándar) × cantidad real
  --   cantidad:    (cantidad real − norma × trabajo del mes) × precio estándar
  --   conversión:  conversión que entra en el coste (real − subactividad) − tasa estándar × actividad real
  --   rendimiento: la merma anormal (capa 2), que ya va a la PyG
  -- El trabajo del mes en cajas sale de la norma de la base del centro (la línea de conversión de la ficha): así cada
  -- centro se mide en su unidad y la producción en curso inicial no se compara con el estándar del mes.
  with act as (select * from erp.cost_activity(p_month)),
  al as (select * from erp.cost_allocations(p_month)),
  sl as (select * from erp.cost_standard_lines(m.company_id, m.year)),
  conv_std as (select sl.product_id, sl.center_id, sl.norm, sl.price from sl where sl.kind = 'conversion'),
  real_m as (
    select i.center_id, i.product_id, i.description, sum(coalesce(i.quantity, 0)) as q, sum(i.amount) as a
    from erp.cost_month_inputs(p_month) i where i.month_id = p_month and i.concept = 'material' and i.product_id is not null
    group by i.center_id, i.product_id, i.description),
  std_m as (
    select sl.* from sl where sl.kind = 'material'
      and exists (select 1 from act where act.center_id = sl.center_id and act.product_id = sl.product_id)),
  mat as (
    select coalesce(s.center_id, r.center_id) as center_id, coalesce(s.product_id, r.product_id) as product_id,
           coalesce(s.concept, r.description) as concept, s.unit, coalesce(r.q, 0) as q, coalesce(r.a, 0) as a, s.price as sp,
           case when s.product_id is not null then round(a.eu_mat * s.norm / nullif(cs.norm, 0), 3) end as sq, coalesce(s.sort, 999) as sort
    from std_m s full join real_m r on r.center_id = s.center_id and r.product_id = s.product_id and r.description = s.concept
    left join conv_std cs on cs.center_id = coalesce(s.center_id, r.center_id) and cs.product_id = coalesce(s.product_id, r.product_id)
    left join act a on a.center_id = coalesce(s.center_id, r.center_id) and a.product_id = coalesce(s.product_id, r.product_id)),
  lines as (
    -- materiales: precio y cantidad
    select x.center_id, x.product_id, 'price' as type, x.concept, x.unit, x.q as actual_qty, x.sq as std_qty,
           case when x.q > 0 then round(x.a / x.q, 6) end as actual_price, x.sp as std_price,
           x.a as actual, round(coalesce(x.sq, 0) * coalesce(x.sp, 0), 2) as standard,
           case when x.sp is null then 0 else round(x.a - x.q * x.sp, 2) end as amount, x.sort
    from mat x
    union all
    select x.center_id, x.product_id, 'quantity', x.concept, x.unit, x.q, x.sq,
           case when x.q > 0 then round(x.a / x.q, 6) end, x.sp, x.a, round(coalesce(x.sq, 0) * coalesce(x.sp, 0), 2),
           case when x.sp is null then x.a else round((x.q - coalesce(x.sq, 0)) * x.sp, 2) end, x.sort
    from mat x
    union all
    -- conversión: presupuesto (ya sin la subactividad)
    select a.center_id, a.product_id, 'conversion', 'conversion', c.out_unit, a.eu_conv, a.eu_conv, null, cs.price,
           coalesce(al.conversion, 0), round(a.eu_conv * cs.price, 2), coalesce(al.conversion, 0) - round(a.eu_conv * cs.price, 2), 1000
    from act a join conv_std cs on cs.center_id = a.center_id and cs.product_id = a.product_id
    join erp.cost_centers c on c.id = a.center_id
    left join al on al.center_id = a.center_id and al.product_id = a.product_id
    union all
    -- rendimiento: la merma anormal (ya va a la PyG)
    select c.id, p.id, 'yield', 'abnormal_scrap', s->>'unit', (s->>'abnormal_scrap')::numeric, 0, null, null,
           (s->>'abnormal_cost')::numeric, 0, (s->>'abnormal_cost')::numeric, 1001
    from jsonb_array_elements(coalesce(v_steps, '[]')) s
    join erp.cost_centers c on c.company_id = m.company_id and c.code = s->>'center'
    join erp.cost_products p on p.company_id = m.company_id and p.code = s->>'product'
    where (s->>'abnormal_cost')::numeric <> 0)
  select jsonb_agg(jsonb_build_object('center', c.code, 'product', p.code, 'type', l.type, 'concept', l.concept, 'unit', l.unit,
           'actual_qty', l.actual_qty, 'std_qty', l.std_qty, 'actual_price', l.actual_price, 'std_price', l.std_price,
           'actual', l.actual, 'standard', l.standard, 'amount', l.amount)
           order by c.sort, c.code, p.sort, p.code, l.sort, l.type desc)
  into v_lines
  from lines l join erp.cost_centers c on c.id = l.center_id join erp.cost_products p on p.id = l.product_id
;

  -- Resumen por centro y por producto: precio + cantidad + conversión = desviación; el rendimiento, aparte (a la PyG)
  select jsonb_agg(jsonb_build_object('center', z.k, 'price', z.pr, 'quantity', z.qt, 'conversion', z.cv, 'yield', z.yl,
           'total', z.pr + z.qt + z.cv) order by z.o, z.k) into v_by_center
  from (select x->>'center' as k, min(c.sort) as o,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'price'), 0) as pr,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'quantity'), 0) as qt,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'conversion'), 0) as cv,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'yield'), 0) as yl
        from jsonb_array_elements(coalesce(v_lines, '[]')) x join erp.cost_centers c on c.company_id = m.company_id and c.code = x->>'center'
        group by x->>'center') z;
  select jsonb_agg(jsonb_build_object('product', z.k, 'price', z.pr, 'quantity', z.qt, 'conversion', z.cv, 'yield', z.yl,
           'total', z.pr + z.qt + z.cv) order by z.o, z.k) into v_by_product
  from (select x->>'product' as k, min(p.sort) as o,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'price'), 0) as pr,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'quantity'), 0) as qt,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'conversion'), 0) as cv,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'yield'), 0) as yl
        from jsonb_array_elements(coalesce(v_lines, '[]')) x join erp.cost_products p on p.company_id = m.company_id and p.code = x->>'product'
        group by x->>'product') z;

  -- Real frente a estándar, por producto: real + en curso final + merma anormal = en curso inicial + estándar del
  -- trabajo del mes + desviaciones (check = 0). Sin producción en curso, real − cajas × estándar por caja = desviación.
  select jsonb_agg(jsonb_build_object('product', y.code, 'boxes', y.boxes, 'std_per_box', y.spb,
           'std_cost', round(y.boxes * y.spb, 2), 'std_work', y.sw, 'opening_wip', y.ow, 'closing_wip', y.cw, 'abnormal', y.ab,
           'real', y.real, 'real_per_box', case when y.boxes > 0 then round(y.real / y.boxes, 6) end,
           'per_box_difference', case when y.boxes > 0 and y.spb is not null then round(y.real / y.boxes - y.spb, 6) end,
           'variance', y.var, 'check', y.real + y.cw + y.ab - y.ow - y.sw - y.var) order by y.sort, y.code)
  into v_standard
  from (
    select p.code, p.sort, (x->>'boxes')::numeric as boxes, (x->>'cost')::numeric as real,
           (select round(sum(sl.amount), 6) from erp.cost_standard_lines(m.company_id, m.year) sl where sl.product_id = p.id) as spb,
           coalesce((select sum((l->>'standard')::numeric) from jsonb_array_elements(coalesce(v_lines, '[]')) l
                     where l->>'product' = p.code and l->>'type' in ('price', 'conversion')), 0) as sw,
           coalesce((select sum((s->>'open_wip')::numeric) from jsonb_array_elements(coalesce(v_steps, '[]')) s where s->>'product' = p.code), 0) as ow,
           coalesce((select sum((s->>'wip_value')::numeric) from jsonb_array_elements(coalesce(v_steps, '[]')) s where s->>'product' = p.code), 0) as cw,
           coalesce((select sum((s->>'abnormal_cost')::numeric) from jsonb_array_elements(coalesce(v_steps, '[]')) s where s->>'product' = p.code), 0) as ab,
           coalesce((select (b->>'total')::numeric from jsonb_array_elements(coalesce(v_by_product, '[]')) b where b->>'product' = p.code), 0) as var
    from erp.cost_products p join jsonb_array_elements(coalesce(v_products, '[]')) x on x->>'product' = p.code
    where p.company_id = m.company_id
      and exists (select 1 from erp.cost_standards s where s.product_id = p.id and s.year = m.year)) y;

  -- El almacén de productos terminados a precio medio ponderado, con la existencia inicial del mes anterior cerrado:
  -- coste medio = (valor inicial + coste del mes) / (cajas iniciales + producidas); valor final = cajas finales × valor
  -- total / cajas totales, redondeado a céntimos
  select jsonb_agg(jsonb_build_object('product', z.code, 'opening_boxes', z.ob, 'opening_value', z.ov, 'produced', z.boxes,
           'production_cost', z.cost, 'sold', z.sold, 'closing_boxes', z.ob + z.boxes - z.sold,
           'unit_cost', round((z.ov + z.cost) / nullif(z.ob + z.boxes, 0), 6),
           'closing_value', coalesce(round((z.ob + z.boxes - z.sold) * (z.ov + z.cost) / nullif(z.ob + z.boxes, 0), 2), 0))
           order by z.sort, z.code) into v_wh
  from (
    select p.code, p.sort, (x->>'boxes')::numeric as boxes, (x->>'cost')::numeric as cost, coalesce((x->>'sold')::numeric, 0) as sold,
           coalesce(v.closing_boxes, 0) as ob, coalesce(v.closing_value, 0) as ov
    from erp.cost_products p
    join jsonb_array_elements(coalesce(v_products, '[]')) x on x->>'product' = p.code
    left join erp.cost_valuations v on v.month_id = v_prev and v.product_id = p.id
    where p.company_id = m.company_id) z;

  -- Lo no incorporable, por centro y cuenta
  select jsonb_agg(jsonb_build_object('center', c.code, 'account', i.account, 'description', i.description, 'amount', i.amount)
                   order by c.code, i.sort) into v_out
  from erp.cost_month_inputs(p_month) i join erp.cost_centers c on c.id = i.center_id where i.month_id = p_month and c.kind = 'outside';

  -- El cuadre: por cuenta del grupo 6, la analítica frente a la financiera del mes. Cada subcuenta de la financiera va
  -- a la cuenta de la analítica que más se le parece (el prefijo más largo); lo que no encaja sale en «6» (otras).
  with codes as (select distinct i.account as code from erp.cost_month_inputs(p_month) i where i.month_id = p_month),
  ana as (select i.account as code, sum(i.amount) as amount from erp.cost_month_inputs(p_month) i where i.month_id = p_month group by i.account),
  fin_lines as (
    select g.account_no, sum(l.debit - l.credit) as amount
    from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
    where e.company_id = m.company_id and e.status = 'posted' and e.entry_type = 'normal'
      and e.posting_date between v_from and v_to and g.account_no like '6%'
    group by g.account_no),
  fin as (
    select coalesce((select c.code from codes c where fl.account_no like c.code || '%' order by length(c.code) desc limit 1), '6') as code,
           sum(fl.amount) as amount
    from fin_lines fl group by 1),
  rows as (
    select coalesce(a.code, f.code) as code, coalesce(a.amount, 0) as analytic, coalesce(f.amount, 0) as financial
    from ana a full join fin f on f.code = a.code)
  select jsonb_agg(jsonb_build_object('account', r.code, 'analytic', r.analytic, 'financial', r.financial,
                   'difference', r.analytic - r.financial,
                   'name', (select g.name from erp.gl_accounts g where g.company_id = m.company_id and g.account_no = r.code limit 1),
                   'name_en', (select g.name_en from erp.gl_accounts g where g.company_id = m.company_id and g.account_no = r.code limit 1))
                   order by r.code), coalesce(sum(r.financial), 0)
  into v_balance, v_fin from rows r;

  return jsonb_build_object(
    'month', jsonb_build_object('id', m.id, 'company_id', m.company_id, 'year', m.year, 'month', m.month, 'status', m.status,
               'from', v_from, 'to', v_to, 'previous_closed', v_ready,
               'close_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                               from erp.journal_entries e where e.id = m.close_entry_id),
               'reverse_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                                 from erp.journal_entries e where e.id = m.reverse_entry_id),
               'wip_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                             from erp.journal_entries e where e.id = m.wip_entry_id),
               'wip_reverse_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                                     from erp.journal_entries e where e.id = m.wip_reverse_entry_id)),
    'steps', coalesce(v_steps, '[]'), 'products', coalesce(v_products, '[]'), 'scrap', coalesce(v_scrap, '[]'),
    'wip', coalesce(v_wip, '[]'), 'warehouse', coalesce(v_wh, '[]'),
    'outside', coalesce(v_out, '[]'),
    'totals', jsonb_build_object('materials', v_mat, 'conversion', v_conv, 'overhead', v_over, 'production', v_prod,
               'outside', v_outside, 'analytic', v_prod + v_outside, 'financial', v_fin, 'difference', v_prod + v_outside - v_fin,
               'finished', v_finished, 'wip_closing', v_wip_close, 'wip_opening', v_wip_open, 'abnormal', v_abn,
               'wip_variation', v_wip_close - v_wip_open, 'subactivity', v_sub),
    -- Dónde ha ido el coste incurrido en fábrica: terminado + en curso (variación) + merma anormal + subactividad = incurrido
    'destination', jsonb_build_object('incurred', v_prod, 'finished', v_finished, 'wip', v_wip_close, 'wip_opening', v_wip_open,
               'abnormal', v_abn, 'subactivity', v_sub, 'outside', v_outside,
               'difference', v_prod + v_wip_open - v_finished - v_wip_close - v_abn - v_sub),
    -- v0.74.0 · la subactividad por centro y las desviaciones frente a la ficha de costo del año
    'subactivity', coalesce(v_subs, '[]'),
    'variances', jsonb_build_object('lines', coalesce(v_lines, '[]'), 'by_center', coalesce(v_by_center, '[]'),
               'by_product', coalesce(v_by_product, '[]'), 'standard', coalesce(v_standard, '[]'),
               'total', coalesce((select sum((b->>'total')::numeric) from jsonb_array_elements(coalesce(v_by_product, '[]')) b), 0)),
    -- v0.80.0 · de dónde sale la mano de obra del mes: de la nómina (si la hay) o del parte
    'payroll', erp.cost_payroll_summary(p_month),
    'balance', coalesce(v_balance, '[]'),
    'balanced', coalesce(v_balance, '[]') <> '[]'::jsonb
                and not exists (select 1 from jsonb_array_elements(v_balance) b where (b->>'difference')::numeric <> 0),
    'valuations', coalesce((select jsonb_agg(jsonb_build_object('product', p.code, 'opening_boxes', v.opening_boxes,
                      'opening_value', v.opening_value, 'produced', v.produced, 'production_cost', v.production_cost,
                      'sold', v.sold, 'closing_boxes', v.closing_boxes, 'unit_cost', v.unit_cost, 'closing_value', v.closing_value)
                      order by p.sort, p.code)
                    from erp.cost_valuations v join erp.cost_products p on p.id = v.product_id where v.month_id = m.id), '[]'));
end $function$

;

CREATE OR REPLACE FUNCTION erp.cost_margin(p_month uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  m erp.cost_months; c jsonb; v_from date; v_to date;
  v_products jsonb; v_fixed_centers jsonb; v_lines jsonb;
  v_sales numeric; v_cv_sold numeric; v_boxes numeric; v_sell_var numeric; v_margin numeric;
  v_fixed_factory numeric; v_fixed_admin numeric; v_fixed numeric;
  v_mat_real numeric; v_mat_std numeric; v_conv_var_real numeric; v_conv_var_std numeric; v_var_mat numeric; v_var_conv numeric;
  v_result numeric; v_be numeric; v_be_euros numeric; v_be_products jsonb; v_safety numeric; v_avg numeric; v_ratio numeric;
  v_inv numeric; v_wh_var numeric; v_wip_var numeric; v_cv_produced numeric; v_prior numeric; v_acc numeric;
  v_ledger numeric; v_ledger_full numeric; v_has_std boolean;
begin
  select * into m from erp.cost_months where id = p_month;
  if not found or not erp.can_report(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  v_from := make_date(m.year, m.month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  c := erp.cost_month_calc(p_month);
  v_has_std := exists (select 1 from erp.cost_standards s where s.company_id = m.company_id and s.year = m.year);

  -- Por producto: precio, coste variable estándar (con su desglose), margen por caja y ratio, cajas vendidas y margen total
  select jsonb_agg(jsonb_build_object('product', z.code, 'name', z.name, 'name_en', z.name_en, 'price', z.price,
           'variable_cost', z.vc, 'margin', z.price - z.vc,
           'ratio', case when z.price > 0 then round((z.price - z.vc) / z.price * 100, 2) end,
           'sold', z.sold, 'produced', z.produced, 'sales', round(z.price * z.sold, 2),
           'variable_sold', round(z.vc * z.sold, 2), 'margin_total', round(z.price * z.sold, 2) - round(z.vc * z.sold, 2),
           'opening_boxes', z.ob, 'closing_boxes', z.cb,
           'lines', (select jsonb_agg(jsonb_build_object('center', cc.code, 'kind', l.kind, 'concept', l.concept, 'unit', l.unit,
                              'norm', l.norm, 'price', l.price, 'amount', l.amount) order by cc.sort, cc.code, l.kind, l.sort)
                     from erp.cost_variable_lines(m.company_id, m.year) l join erp.cost_centers cc on cc.id = l.center_id
                     where l.product_id = z.id and l.amount <> 0))
           order by z.sort, z.code)
  into v_products
  from (
    select p.id, p.code, p.name, p.name_en, p.sort, coalesce(p.sale_price, 0) as price,
           coalesce((select round(sum(l.amount), 4) from erp.cost_variable_lines(m.company_id, m.year) l where l.product_id = p.id), 0) as vc,
           coalesce((select s.boxes from erp.cost_sales s where s.month_id = m.id and s.product_id = p.id), 0) as sold,
           coalesce((select (x->>'boxes')::numeric from jsonb_array_elements(c->'products') x where x->>'product' = p.code), 0) as produced,
           coalesce((select (w->>'opening_boxes')::numeric from jsonb_array_elements(c->'warehouse') w where w->>'product' = p.code), 0) as ob,
           coalesce((select (w->>'closing_boxes')::numeric from jsonb_array_elements(c->'warehouse') w where w->>'product' = p.code), 0) as cb
    from erp.cost_products p
    where p.company_id = m.company_id
      and (exists (select 1 from erp.cost_standards s where s.product_id = p.id and s.year = m.year)
           or exists (select 1 from erp.cost_sales s where s.month_id = m.id and s.product_id = p.id))) z;

  select coalesce(sum((x->>'sales')::numeric), 0), coalesce(sum((x->>'variable_sold')::numeric), 0), coalesce(sum((x->>'sold')::numeric), 0)
  into v_sales, v_cv_sold, v_boxes from jsonb_array_elements(coalesce(v_products, '[]')) x;

  -- Los costes del mes según su comportamiento: fijos de fábrica (por centro), de administración y venta (fijos y
  -- variables) y los variables reales de fábrica (para las desviaciones)
  select jsonb_agg(jsonb_build_object('center', z.code, 'name', z.name, 'name_en', z.name_en, 'kind', z.kind,
           'fixed', z.fx, 'variable', z.vr) order by z.sort, z.code)
  into v_fixed_centers
  from (select cc.code, cc.name, cc.name_en, cc.kind, cc.sort,
               coalesce(sum(i.amount) filter (where i.concept <> 'material' and coalesce(i.behavior, 'fixed') = 'fixed'), 0) as fx,
               coalesce(sum(i.amount) filter (where i.concept <> 'material' and i.behavior = 'variable'), 0) as vr
        from erp.cost_centers cc join erp.cost_month_inputs(m.id) i on i.center_id = cc.id and i.month_id = m.id
        where cc.kind in ('production', 'finished', 'outside')
        group by cc.code, cc.name, cc.name_en, cc.kind, cc.sort) z;
  select coalesce(sum((x->>'fixed')::numeric) filter (where x->>'kind' <> 'outside'), 0),
         coalesce(sum((x->>'fixed')::numeric) filter (where x->>'kind' = 'outside'), 0),
         coalesce(sum((x->>'variable')::numeric) filter (where x->>'kind' = 'outside'), 0),
         coalesce(sum((x->>'variable')::numeric) filter (where x->>'kind' <> 'outside'), 0)
  into v_fixed_factory, v_fixed_admin, v_sell_var, v_conv_var_real from jsonb_array_elements(coalesce(v_fixed_centers, '[]')) x;
  v_fixed := v_fixed_factory + v_fixed_admin;

  -- Las desviaciones de los costes variables (el estándar, sobre el trabajo hecho en el mes, como en la capa 3):
  --   materiales: real − norma × trabajo del mes × precio estándar (precio + cantidad de la capa 3);
  --   conversión variable: real − coste variable por unidad × actividad real.
  -- Los fijos no tienen desviación aquí: van enteros, con su subactividad dentro.
  select coalesce(sum(i.amount), 0) into v_mat_real from erp.cost_month_inputs(m.id) i where i.month_id = m.id and i.concept = 'material';
  select coalesce(sum((l->>'standard')::numeric), 0) into v_mat_std
  from jsonb_array_elements(coalesce(c#>'{variances,lines}', '[]')) l where l->>'type' = 'price';
  select coalesce(sum(a.eu_conv * coalesce(r.variable_rate, 0)), 0) into v_conv_var_std
  from erp.cost_activity(p_month) a left join erp.cost_standard_rates r on r.company_id = m.company_id and r.year = m.year and r.center_id = a.center_id;
  v_conv_var_std := round(v_conv_var_std, 2);
  v_var_mat := v_mat_real - v_mat_std;
  v_var_conv := v_conv_var_real - v_conv_var_std;

  -- La cuenta de resultados de gestión
  v_margin := v_sales - v_cv_sold - v_sell_var;
  v_result := v_margin - v_var_mat - v_var_conv - v_fixed;

  -- El punto muerto con la mezcla del mes (en cajas, hacia arriba; en euros; por producto) y el margen de seguridad
  if v_margin > 0 and v_boxes > 0 then
    v_avg := v_margin / v_boxes;
    v_ratio := v_margin / nullif(v_sales, 0);
    v_be := v_fixed * v_boxes / v_margin;
    v_be_euros := round(v_fixed * v_sales / v_margin, 2);
    v_safety := round((v_boxes - v_be) / v_boxes * 100, 2);
    select jsonb_agg(jsonb_build_object('product', x->>'product', 'mix', round((x->>'sold')::numeric / v_boxes * 100, 2),
             'boxes', round(v_be * (x->>'sold')::numeric / v_boxes, 2)) order by t.o)
    into v_be_products from jsonb_array_elements(v_products) with ordinality t(x, o) where (x->>'sold')::numeric > 0;
  end if;

  -- La conciliación con la PyG contable. El almacén (cajas y producción en curso) cambia a coste completo; la parte
  -- de coste variable estándar ya está en la cuenta de gestión (por las cajas que salen o entran y por lo que traía
  -- o deja la producción en curso); el resto son fijos y diferencias de otros meses.
  v_inv := coalesce((select sum((w->>'opening_value')::numeric - (w->>'closing_value')::numeric) from jsonb_array_elements(c->'warehouse') w), 0)
         + coalesce((c#>>'{totals,wip_opening}')::numeric, 0) - coalesce((c#>>'{totals,wip_closing}')::numeric, 0);
  select coalesce(sum(round((x->>'variable_cost')::numeric * ((x->>'opening_boxes')::numeric - (x->>'closing_boxes')::numeric), 2)), 0),
         coalesce(sum(round((x->>'variable_cost')::numeric * (x->>'produced')::numeric, 2)), 0)
  into v_wh_var, v_cv_produced from jsonb_array_elements(coalesce(v_products, '[]')) x;
  v_wip_var := v_cv_produced - (v_mat_std + v_conv_var_std);   -- lo producido a estándar − el trabajo del mes a estándar
  v_prior := v_inv - v_wh_var - v_wip_var;
  v_acc := v_result - v_prior;
  -- La PyG del libro: grupos 6 y 7 del mes sin la variación de existencias (71), que se cuenta con el almacén
  select coalesce(sum(l.credit - l.debit) filter (where g.account_no not like '71%'), 0), coalesce(sum(l.credit - l.debit), 0)
  into v_ledger, v_ledger_full
  from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where e.company_id = m.company_id and e.status = 'posted' and e.entry_type = 'normal'
    and e.posting_date between v_from and v_to and (g.account_no like '6%' or g.account_no like '7%');

  return jsonb_build_object(
    'month', c->'month', 'has_standard', v_has_std,
    'products', coalesce(v_products, '[]'),
    'centers', coalesce(v_fixed_centers, '[]'),
    'totals', jsonb_build_object('sales', v_sales, 'variable_sold', v_cv_sold, 'selling_variable', v_sell_var,
               'margin', v_margin, 'boxes', v_boxes, 'ratio', round(v_ratio * 100, 2), 'average_margin', round(v_avg, 4),
               'fixed_factory', v_fixed_factory, 'fixed_admin', v_fixed_admin, 'fixed', v_fixed,
               'subactivity', coalesce((c#>>'{totals,subactivity}')::numeric, 0)),
    'break_even', case when v_be is null then null else jsonb_build_object(
               'exact', round(v_be, 2), 'boxes', ceil(v_be), 'euros', v_be_euros, 'products', coalesce(v_be_products, '[]'),
               'safety_pct', v_safety, 'safety_boxes', round(v_boxes - v_be, 2)) end,
    'management', jsonb_build_object('sales', v_sales, 'variable_sold', v_cv_sold, 'selling_variable', v_sell_var,
               'margin', v_margin, 'variances', v_var_mat + v_var_conv, 'variance_materials', v_var_mat,
               'variance_conversion', v_var_conv, 'fixed', v_fixed, 'result', v_result),
    'reconciliation', jsonb_build_object('management', v_result, 'inventory_change', v_inv,
               'warehouse_variable', v_wh_var, 'wip_variable', v_wip_var, 'fixed_prior', v_prior,
               'difference', -v_prior, 'accounting', v_acc,
               'ledger_before_inventory', v_ledger, 'ledger', v_ledger - v_inv, 'posted', v_ledger_full,
               'closed', m.status = 'closed', 'check', v_acc - (v_ledger - v_inv),
               'standard_work', v_mat_std + v_conv_var_std, 'standard_produced', v_cv_produced),
    'previous_closed', c#>'{month,previous_closed}');
end $function$

;

CREATE OR REPLACE FUNCTION erp.budget_month_variance(p_budget uuid, p_month uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  m erp.cost_months; b erp.budgets; g jsonb; bp jsonb; v_products jsonb; v_fixed_lines jsonb;
  v_rb numeric; v_bb numeric; v_mb numeric; v_avg numeric;
  v_rr numeric; v_margin_real numeric; v_price numeric; v_volume numeric; v_mix_target numeric; v_mix0 numeric; v_adj numeric;
  v_costs numeric; v_fixed numeric; v_total numeric; v_last text;
begin
  select * into m from erp.cost_months where id = p_month;
  select * into b from erp.budgets where id = p_budget;
  g := erp.cost_margin(p_month);
  bp := erp.budget_pyg(p_budget, m.month);

  -- Por producto: lo presupuestado (cajas, precio, margen por caja) y lo real (cajas, precio); si un producto se vende
  -- sin estar en el presupuesto, su precio presupuestado es el real (sin desviación de precio) y 0 cajas previstas.
  with bud as (select l.code, l.boxes, l.price, l.variable_cost as vc from erp.budget_sales_lines(p_budget) l where l.month = m.month),
  act as (select x->>'product' as code, (x->>'sold')::numeric as sold, (x->>'price')::numeric as price,
                 (x->>'variable_cost')::numeric as vc, x->>'name' as name, x->>'name_en' as name_en
          from jsonb_array_elements(g->'products') x),
  prods as (select p.code, p.name, p.name_en, p.sort,
                   coalesce(bud.boxes, 0) as b_boxes, coalesce(bud.price, act.price, 0) as b_price,
                   coalesce(bud.vc, act.vc, 0) as vc, coalesce(act.sold, 0) as r_boxes, coalesce(act.price, bud.price, 0) as r_price
            from erp.cost_products p left join bud on bud.code = p.code left join act on act.code = p.code
            where p.company_id = m.company_id and (bud.code is not null or coalesce(act.sold, 0) <> 0)),
  tot as (select sum(b_boxes) as tb, sum(r_boxes) as tr from prods)
  select jsonb_agg(jsonb_build_object('product', x.code, 'name', x.name, 'name_en', x.name_en,
           'budget_boxes', x.b_boxes, 'budget_price', x.b_price, 'variable_cost', x.vc, 'budget_margin_box', x.b_price - x.vc,
           'actual_boxes', x.r_boxes, 'actual_price', x.r_price,
           'weight', case when x.tb > 0 then round(x.b_boxes / x.tb * 100, 4) end,
           'expected_boxes', case when x.tb > 0 then round(x.tr * x.b_boxes / x.tb, 2) end,
           'price_effect', round((x.r_price - x.b_price) * x.r_boxes, 2),
           'mix', case when x.tb > 0 then round((x.r_boxes - x.tr * x.b_boxes / x.tb) * (x.b_price - x.vc), 2) else 0 end)
           order by x.sort, x.code)
  into v_products from (select prods.*, tot.tb, tot.tr from prods, tot) x;
  v_products := coalesce(v_products, '[]');

  v_bb := (bp->>'boxes')::numeric;
  v_mb := (bp->>'margin')::numeric;
  v_rb := (bp->>'result')::numeric;
  v_rr := (g#>>'{management,result}')::numeric;
  -- el margen real a coste variable estándar, antes de los costes variables de venta (que van con los costes)
  v_margin_real := (g#>>'{management,margin}')::numeric + (g#>>'{management,selling_variable}')::numeric;

  select coalesce(sum((x->>'price_effect')::numeric), 0), coalesce(sum((x->>'mix')::numeric), 0)
  into v_price, v_mix0 from jsonb_array_elements(v_products) x;
  -- volumen: con el margen medio presupuestado por caja; sin cajas presupuestadas, todo el margen es volumen
  if v_bb > 0 then
    v_avg := v_mb / v_bb;
    v_volume := round(((g#>>'{totals,boxes}')::numeric - v_bb) * v_avg, 2);
  else
    v_volume := v_margin_real - v_price - v_mb;
  end if;
  -- la mezcla cuadra la parte del margen: el último producto absorbe el céntimo del redondeo, si hace falta
  v_mix_target := v_margin_real - v_price - v_mb - v_volume;
  v_adj := v_mix_target - v_mix0;
  if v_adj <> 0 and jsonb_array_length(v_products) > 0 then
    v_last := v_products->-1->>'product';
    v_products := (select jsonb_agg(case when t.x->>'product' = v_last
                                         then t.x || jsonb_build_object('mix', (t.x->>'mix')::numeric + v_adj, 'mix_rounding', v_adj)
                                         else t.x end order by t.o)
                   from jsonb_array_elements(v_products) with ordinality t(x, o));
  end if;
  v_costs := -((g#>>'{management,variances}')::numeric + (g#>>'{management,selling_variable}')::numeric);
  v_fixed := (bp->>'fixed')::numeric - (g#>>'{management,fixed}')::numeric;
  v_total := v_price + v_volume + v_mix_target + v_costs + v_fixed;

  -- los fijos, cuenta a cuenta: presupuesto frente a real
  select jsonb_agg(jsonb_build_object('scope', z.scope, 'account', z.account,
           'label', erp.expense_label(m.company_id, z.scope, z.account), 'label_en', erp.expense_label(m.company_id, z.scope, z.account, true),
           'budget', z.bud, 'actual', z.act, 'effect', z.bud - z.act) order by z.scope desc, z.account)
  into v_fixed_lines
  from (select k.scope, k.account, coalesce(sum(k.bud), 0) as bud, coalesce(sum(k.act), 0) as act
        from (select f.scope, f.account, f.amount as bud, null::numeric as act from erp.budget_fixed f where f.budget_id = p_budget and f.month = m.month
              union all
              select erp.expense_scope(c.kind), btrim(i.account), null, i.amount
              from erp.cost_month_inputs(p_month) i join erp.cost_centers c on c.id = i.center_id
              where i.month_id = p_month and i.concept <> 'material' and coalesce(i.behavior, 'fixed') = 'fixed'
                and c.kind in ('production', 'finished', 'outside')) k
        group by k.scope, k.account) z;

  return jsonb_build_object(
    'month', m.month, 'year', m.year, 'status', m.status,
    'budget', jsonb_build_object('boxes', v_bb, 'sales', (bp->>'sales')::numeric, 'variable', (bp->>'variable')::numeric,
              'margin', v_mb, 'variances', 0, 'fixed', (bp->>'fixed')::numeric, 'result', v_rb,
              'average_margin', round(v_avg, 4)),
    'actual', jsonb_build_object('boxes', (g#>>'{totals,boxes}')::numeric, 'sales', (g#>>'{management,sales}')::numeric,
              'variable', (g#>>'{management,variable_sold}')::numeric, 'margin', v_margin_real,
              'variances', (g#>>'{management,variances}')::numeric + (g#>>'{management,selling_variable}')::numeric,
              'variance_materials', (g#>>'{management,variance_materials}')::numeric,
              'variance_conversion', (g#>>'{management,variance_conversion}')::numeric,
              'selling_variable', (g#>>'{management,selling_variable}')::numeric,
              'fixed', (g#>>'{management,fixed}')::numeric, 'result', v_rr),
    'partition', jsonb_build_object('price', v_price, 'volume', v_volume, 'mix', v_mix_target, 'costs', v_costs,
              'fixed', v_fixed, 'total', v_total, 'difference', v_rr - v_rb, 'check', v_total - (v_rr - v_rb),
              'mix_rounding', v_adj),
    'products', v_products,
    'fixed_lines', coalesce(v_fixed_lines, '[]'));
end $function$

;


-- Un presupuesto nuevo (el de la 0115) copia los fijos del último mes: con su mano de obra de la nómina, si la tiene
create or replace function erp.create_budget(p jsonb)
returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_year int := (p->>'year')::int; v_id uuid; v_last uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null then raise exception 'Choose the year'; end if;
  if exists (select 1 from erp.budgets where company_id = v_company and year = v_year) then
    raise exception 'The % budget already exists', v_year;
  end if;
  insert into erp.budgets (company_id, year) values (v_company, v_year) returning id into v_id;
  insert into erp.budget_sales (budget_id, company_id, month, product_id, boxes, price)
  select v_id, v_company, g.m, p.id, 0, coalesce(p.sale_price, 0)
  from erp.cost_products p, generate_series(1, 12) g(m)
  where p.company_id = v_company;
  select m.id into v_last from erp.cost_months m where m.company_id = v_company order by m.year desc, m.month desc limit 1;
  insert into erp.budget_fixed (budget_id, company_id, month, scope, account, amount)
  select v_id, v_company, g.m, x.scope, x.account, x.amount
  from (select erp.expense_scope(c.kind) as scope, btrim(i.account) as account, sum(i.amount) as amount
        from erp.cost_month_inputs(v_last) i join erp.cost_centers c on c.id = i.center_id
        where i.month_id = v_last and i.concept <> 'material' and coalesce(i.behavior, 'fixed') = 'fixed'
          and c.kind in ('production', 'finished', 'outside')
        group by 1, 2) x, generate_series(1, 12) g(m);
  return v_id;
end $$;

-- ---------------------------------------------------------------------
-- 4) La desviación de mano de obra: tarifa y eficiencia, por centro (§2.4) y el puente con la conversión (§2.7)
-- ---------------------------------------------------------------------
--   €/h real                    = mano de obra real del centro / horas reales (las pagadas de la nómina, AF-100)
--   horas estándar del trabajo  = horas estándar por unidad × actividad real
--   tarifa                      = mano de obra real − €/h estándar × horas reales
--   eficiencia                  = (horas reales − horas estándar del trabajo) × €/h estándar
--   subactividad de la MO       = mano de obra real × (1 − actividad / capacidad normal): ya va a la PyG, se resta una vez
--   efecto en el coste          = tarifa + eficiencia − subactividad de la MO
--   puente (por centro)         desviación de conversión = efecto de la MO + desviación de los demás costes del centro
--                               (demás costes = los no de mano de obra − su subactividad − su parte de la tasa estándar)
-- Solo análisis: no hay asiento. Sin nómina en el mes (sin horas reales), no hay tarifa ni eficiencia.
create or replace function erp.labour_variance(p_month uuid)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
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
end $$;
revoke all on function erp.labour_variance(uuid) from public, anon;
grant execute on function erp.labour_variance(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 5) El caso «Salsas Laurisilva, S. L. (ficticia)»: la ficha con horas y abril en costes (§3 del diseño)
-- ---------------------------------------------------------------------
-- La ficha 2026 del caso (la de la 0113) con las horas y el €/h estándar de los centros 01 a 04 (§2.1). Comprobación a
-- capacidad normal: 01 1.000 × 0,16 × 12,50 = 2.000 · 02 2.500 × 0,08 × 14,50 = 2.900 · 03 10.000 × 0,016 × 15 = 2.400 ·
-- 04 850 × 0,10 × 20 = 1.700: la mano de obra de la tasa. El 05 (jefe de planta y seguro) no tiene horas estándar.
create or replace function erp.cost_case_salsas_labour_standards(e uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  update erp.cost_standard_rates r set labour_hours = v.h, labour_rate = v.r
  from erp.cost_centers c, (values ('01', 0.16, 12.50), ('02', 0.08, 14.50), ('03', 0.016, 15.00), ('04', 0.10, 20.00)) v(code, h, r)
  where c.id = r.center_id and c.company_id = e and c.code = v.code and r.company_id = e and r.year = 2026 and r.labour_hours is null;
end $$;
revoke all on function erp.cost_case_salsas_labour_standards(uuid) from public, anon;
grant execute on function erp.cost_case_salsas_labour_standards(uuid) to authenticated;

-- Las empresas del caso que ya existen también reciben las horas estándar (no cambian ni tasas ni estándar por caja)
do $$ declare e uuid; begin
  for e in select co.id from erp.companies co where co.case_key = 'salsas_laurisilva'
           and exists (select 1 from erp.cost_standard_rates r where r.company_id = co.id and r.year = 2026) loop
    perform erp.cost_case_salsas_labour_standards(e);
  end loop;
end $$;

-- Abril de 2026 en costes (§3): todo terminado, sin producción en curso; precios y cantidades de la norma (desviación de
-- materiales 0). La mano de obra no va en el parte: sale de la nómina de abril (§3.2). Queda en borrador: sin ventas ni
-- cierre. En la financiera, las compras, los suministros, la gestoría, el seguro y la amortización de abril.
create or replace function erp.cost_case_salsas_april(e uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
declare agri uuid; dist uuid; envs uuid; sumi uuid; gest uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.cost_months where company_id = e and year = 2026 and month = 4) then return; end if;
  perform erp.cost_case_salsas_labour_standards(e);
  select id into agri from erp.business_partners where company_id = e and name = 'Agrícola Ficticia del Valle SL';
  select id into dist from erp.business_partners where company_id = e and name = 'Distribuciones Ficticias Atlánticas SL';
  select id into envs from erp.business_partners where company_id = e and name = 'Envases Ficticios Canarios SL';
  select id into sumi from erp.business_partners where company_id = e and name = 'Suministros Ficticios del Norte SL';
  select id into gest from erp.business_partners where company_id = e and name = 'Gestoría Ficticia Rivero';

  -- 26. Compras de abril: para 800 cajas, a los precios de la ficha (aceite 5,00 y verdura del verde 4,00)
  perform erp.case_invoice(e, 'purchase', agri, '2026-04-06', 'AG-4', 'Verdura de abril',
    '[{"account_no": "60100001", "amount": 1500, "tax_code": "IGIC0", "description": "Pimiento rojo · 500 kg"},
      {"account_no": "60100001", "amount": 1600, "tax_code": "IGIC0", "description": "Pimiento verde y cilantro · 400 kg"},
      {"account_no": "60100001", "amount": 600, "tax_code": "IGIC0", "description": "Pimienta picona · 100 kg"}]');
  perform erp.case_invoice(e, 'purchase', dist, '2026-04-06', 'DA-4', 'Aceite, vinagre y especias de abril',
    '[{"account_no": "60100001", "amount": 5475, "tax_code": "IGIC0", "description": "Aceite · 1.095 kg a 5,00"},
      {"account_no": "60100001", "amount": 285, "tax_code": "IGIC7", "description": "Vinagre · 285 kg"},
      {"account_no": "60100001", "amount": 960, "tax_code": "IGIC7", "description": "Sal y especias · 120 kg"}]');
  perform erp.case_invoice(e, 'purchase', envs, '2026-04-08', 'EN-4', 'Envases de abril',
    '[{"account_no": "60200001", "amount": 2880, "tax_code": "IGIC7", "description": "Frasco y tapa · 9.600 u"},
      {"account_no": "60200001", "amount": 480, "tax_code": "IGIC7", "description": "Etiqueta · 9.600 u"},
      {"account_no": "60200001", "amount": 480, "tax_code": "IGIC7", "description": "Caja de cartón · 800 u"}]');
  perform erp.case_mark(e, 26);
  -- 27. Suministros, gestoría y seguro de abril
  perform erp.case_invoice(e, 'purchase', sumi, '2026-04-30', 'SU-4', 'Suministros de abril',
    '[{"account_no": "62800001", "amount": 200, "tax_code": "IGIC7", "description": "Agua y limpieza"},
      {"account_no": "62800001", "amount": 576, "tax_code": "IGIC7", "description": "Energía"},
      {"account_no": "62800001", "amount": 160, "tax_code": "IGIC7", "description": "Otros suministros"}]');
  perform erp.case_invoice(e, 'purchase', gest, '2026-04-30', 'GE-4', 'Gestoría de abril',
    '[{"account_no": "62300001", "amount": 300, "tax_code": "IGIC7"}]', 'IRPF15');
  perform erp.case_entry(e, '2026-04-30', 'Seguro de la fábrica · abril', '[["62500001", 450, 0], ["57200001", 0, 450]]');
  perform erp.case_mark(e, 27);
  -- 28. Amortización de abril
  perform erp.post_depreciation(e, '2026-04-30');
  perform erp.case_mark(e, 28);

  -- 29. El parte de abril (§3.1 y §3.2): sin mano de obra (la pone la nómina) y en borrador
  perform erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 4,
    'inputs', '[
      {"center": "01", "product": "R", "account": "601", "concept": "material", "description": "Pimiento rojo", "quantity": 500, "unit": "kg", "amount": 1500},
      {"center": "01", "product": "V", "account": "601", "concept": "material", "description": "Pimiento verde y cilantro", "quantity": 400, "unit": "kg", "amount": 1600},
      {"center": "01", "product": "P", "account": "601", "concept": "material", "description": "Pimienta picona", "quantity": 100, "unit": "kg", "amount": 600},
      {"center": "01", "account": "628", "concept": "other", "description": "Agua y limpieza", "amount": 200, "behavior": "variable"},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Aceite", "quantity": 540, "unit": "kg", "amount": 2700},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Aceite", "quantity": 405, "unit": "kg", "amount": 2025},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Aceite", "quantity": 150, "unit": "kg", "amount": 750},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 150, "unit": "kg", "amount": 150},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 45, "unit": "kg", "amount": 45},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 60, "unit": "kg", "amount": 480},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 45, "unit": "kg", "amount": 360},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 15, "unit": "kg", "amount": 120},
      {"center": "02", "account": "628", "concept": "other", "description": "Energía", "amount": 480, "behavior": "variable"},
      {"center": "02", "account": "681", "concept": "other", "description": "Amortización del molino", "amount": 400, "behavior": "fixed"},
      {"center": "03", "product": "R", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 4800, "unit": "unit", "amount": 1440},
      {"center": "03", "product": "V", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 3600, "unit": "unit", "amount": 1080},
      {"center": "03", "product": "P", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 1200, "unit": "unit", "amount": 360},
      {"center": "03", "account": "628", "concept": "other", "description": "Energía", "amount": 96, "behavior": "variable"},
      {"center": "03", "account": "681", "concept": "other", "description": "Amortización de la envasadora", "amount": 500, "behavior": "fixed"},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 4800, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 3600, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 1200, "unit": "unit", "amount": 60},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 400, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 300, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 100, "unit": "unit", "amount": 60},
      {"center": "04", "account": "628", "concept": "other", "description": "Otros suministros", "amount": 160, "behavior": "variable"},
      {"center": "05", "account": "625", "concept": "other", "description": "Seguro de la fábrica", "amount": 450, "behavior": "fixed"},
      {"center": "90", "account": "623", "concept": "other", "description": "Gestoría", "amount": 300}]'::jsonb,
    'flows', '[
      {"center": "01", "product": "R", "qty_in": 500, "qty_out": 450, "qty_scrap": 50},
      {"center": "01", "product": "V", "qty_in": 400, "qty_out": 360, "qty_scrap": 40},
      {"center": "01", "product": "P", "qty_in": 100, "qty_out": 90, "qty_scrap": 10},
      {"center": "02", "product": "R", "qty_in": 450, "qty_out": 1200},
      {"center": "02", "product": "V", "qty_in": 360, "qty_out": 900},
      {"center": "02", "product": "P", "qty_in": 90, "qty_out": 300},
      {"center": "03", "product": "R", "qty_in": 1200, "qty_out": 4800},
      {"center": "03", "product": "V", "qty_in": 900, "qty_out": 3600},
      {"center": "03", "product": "P", "qty_in": 300, "qty_out": 1200},
      {"center": "04", "product": "R", "qty_in": 4800, "qty_out": 400},
      {"center": "04", "product": "V", "qty_in": 3600, "qty_out": 300},
      {"center": "04", "product": "P", "qty_in": 1200, "qty_out": 100},
      {"center": "05", "product": "R", "qty_in": 400, "qty_out": 400},
      {"center": "05", "product": "V", "qty_in": 300, "qty_out": 300},
      {"center": "05", "product": "P", "qty_in": 100, "qty_out": 100}]'::jsonb));
  perform erp.case_mark(e, 29);
end $$;
revoke all on function erp.cost_case_salsas_april(uuid) from public, anon;
grant execute on function erp.cost_case_salsas_april(uuid) to authenticated;

-- La nómina del caso (la de la 0118) termina cargando abril en costes
create or replace function erp.cost_case_salsas_payroll(e uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
declare x record; v_emp uuid; o jsonb;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.payroll_runs where company_id = e and period = '2026-04-30' and status = 'posted') then return; end if;
  update erp.companies set payroll_address = 'Polígono Industrial Ficticio, nave 7 · 38000 Santa Cruz de Tenerife (ficticio)',
    payroll_ccc = '38 1234567 89 (ficticio)' where id = e;
  perform erp.save_agreement(jsonb_build_object('company_id', e, 'year', 2026, 'name', 'Convenio de práctica 2026 (ficticio)',
    'seniority_amount', 30, 'seniority_years', 3, 'extra_payments', 2, 'extra_prorated', true, 'extra_with_seniority', true,
    'overtime_price', 15,
    'groups', '[{"code": "JEFE", "name": "Jefe de planta", "name_en": "Plant manager", "ss_group": 3, "base_salary": 1700},
                {"code": "OFADM", "name": "Oficial administrativo", "name_en": "Administrative officer", "ss_group": 5, "base_salary": 1450},
                {"code": "OF1", "name": "Oficial 1.ª de fábrica", "name_en": "First-class factory worker", "ss_group": 8, "base_salary": 1400},
                {"code": "PEON", "name": "Peón", "name_en": "Labourer", "ss_group": 10, "base_salary": 1300, "salary_unit": "day"}]'::jsonb,
    'bonuses', '[{"code": "TRANSP", "name": "Plus de transporte", "name_en": "Transport allowance", "amount": 60, "contributes": true,
                  "salary_kind": "non_salary", "tax": "taxable", "unit": "month", "variable": false}]'::jsonb));
  for x in select * from (values
      ('Pedro', 'JEFE', 'indefinite', '2019-03-01'::date, 1.95, '[{"c": "05", "h": 160, "x": 0}]', 2, 2, 1, true, false),
      ('Lucía', 'OFADM', 'indefinite', '2022-09-01'::date, 1.50, '[{"c": "90", "h": 160, "x": 0}]', 1, 1, 0, true, false),
      ('Marta', 'OF1', 'indefinite', '2024-02-01'::date, 1.95, '[{"c": "02", "h": 160, "x": 6}]', 3, 0, 0, false, false),
      ('Jorge', 'OF1', 'indefinite', '2022-11-02'::date, 1.95, '[{"c": "03", "h": 120, "x": 0}, {"c": "04", "h": 40, "x": 0}]', 3, 1, 0, false, false),
      ('Luis',  'PEON', 'indefinite', '2024-03-01'::date, 1.95, '[{"c": "01", "h": 160, "x": 0}]', 3, 0, 0, false, false),
      ('Sara',  'PEON', 'temporary', '2026-01-01'::date, 1.95, '[{"c": "01", "h": 80, "x": 0}, {"c": "02", "h": 80, "x": 0}]', 3, 0, 0, false, true))
      v(name, grp, contract, senior, atep, hours, sit, kids, under3, kids_full, short) loop
    v_emp := erp.save_employee(jsonb_build_object('company_id', e, 'name', x.name, 'contract_type', x.contract, 'hire_date', '2026-01-01',
      'seniority_date', x.senior, 'agreement_group', x.grp, 'extra_payments', 2, 'extra_prorated', true, 'irpf_pct', 0, 'at_ep_pct', x.atep,
      'irpf_auto', true, 'family_situation', x.sit, 'descendants', x.kids, 'descendants_under3', x.under3, 'descendants_full', x.kids_full,
      'short_contract', x.short));
    insert into erp.payroll_hours (company_id, employee_id, period, center_id, normal_hours, extra_hours)
    select e, v_emp, '2026-04-30', c.id, (h->>'h')::numeric, (h->>'x')::numeric
    from jsonb_array_elements(x.hours::jsonb) h join erp.cost_centers c on c.company_id = e and c.code = h->>'c';
    -- enero a marzo: tres meses de su nómina normal (sin horas extra), con la retención calculada igual
    o := erp.irpf_opening_calc(v_emp, 2026, 3);
    insert into erp.irpf_openings (employee_id, company_id, year, months, gross, ss, irpf, irpf_pct)
    values (v_emp, e, 2026, 3, (o->>'gross')::numeric, (o->>'ss')::numeric, (o->>'irpf')::numeric, (o->>'irpf_pct')::numeric)
    on conflict (employee_id, year) do nothing;
  end loop;
  perform erp.run_payroll(jsonb_build_object('company_id', e, 'period', '2026-04-30'));
  perform erp.case_mark(e, 24);
  -- v0.79.0 · 25. Luis: despido objetivo por causas económicas el 31-05-2026, sin vacaciones disfrutadas (§3 del diseño)
  perform erp.post_termination(jsonb_build_object('employee_id', (select id from erp.employees where company_id = e and name = 'Luis'),
    'date', '2026-05-31', 'cause', 'objective', 'vacation_days_taken', 0));
  perform erp.case_mark(e, 25);
  -- v0.80.0 · 26 a 29. Abril en costes, con la mano de obra de la nómina (§3 del diseño v0.80.0), en borrador
  perform erp.cost_case_salsas_april(e);
end $$;

insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('salsas_laurisilva', 26, 'year', '6 y 8 de abril', '6 and 8 April', 'Compras de abril', 'April purchases',
 '601 / 602 y 472 a 400 · 14.260',
 'Se compra para 800 cajas a los precios de la ficha de costo (el aceite vuelve a 5,00 €/kg) y con las cantidades de la norma: en abril los materiales no se desvían.',
 'Purchases for 800 boxes at the standard cost card prices (oil goes back to €5.00/kg) and with the standard quantities: in April materials have no variance.', 'invoices', null),
('salsas_laurisilva', 27, 'year', '30 de abril', '30 April', 'Suministros, gestoría y seguro de abril', 'April utilities, accounting services and insurance',
 '628, 623 y 625 · 1.686',
 'Agua, energía y otros suministros (936 €), variables, a los centros; el seguro (450 €), al centro Terminado; la gestoría (300 €), a administración.',
 'Water, energy and other utilities (€936), variable, to the centres; the insurance (€450), to the Finished goods centre; the accounting firm (€300), to administration.', 'invoices', null),
('salsas_laurisilva', 28, 'year', '30 de abril', '30 April', 'Amortización de abril', 'April depreciation',
 '681 a 281 · 900', 'El molino (400 €) y la envasadora (500 €): fijos, como cada mes.', 'The grinder (€400) and the filling machine (€500): fixed, as every month.', 'assets', null),
('salsas_laurisilva', 29, 'year', 'Abril', 'April', 'Parte de costes de abril con la nómina real', 'April costing report with the real payroll',
 'Sin asiento (análisis)',
 'La mano de obra no se escribe en el parte: sale de la nómina de abril, repartida por las horas de cada centro. En total casi cuadra (71,15 € favorable), pero el centro 01 usó 80 horas de más y el 04 la mitad de las previstas: la plantilla está mal repartida, o el estándar del 04 no es realista. Abril queda en borrador.',
 'Labour is not written in the report: it comes from the April payroll, split by the hours of each centre. In total it almost matches (€71.15 favourable), but centre 01 used 80 hours too many and centre 04 half the expected ones: the staff is badly distributed, or the standard of centre 04 is not realistic. April stays as a draft.', 'cost_month', null)
on conflict (case_key, n) do update set phase = excluded.phase, date_label = excluded.date_label, date_label_en = excluded.date_label_en,
  title = excluded.title, title_en = excluded.title_en, entry = excluded.entry, why = excluded.why, why_en = excluded.why_en,
  screen = excluded.screen, checklist_code = excluded.checklist_code;

update erp.cases set
  description = 'Fábrica de mojos de Tenerife (IGIC), enero a abril de 2026: compras, nóminas, suministros, amortización y ventas en la financiera, y en la analítica cinco centros en cadena (recepción, molienda, envasado, etiquetado y terminado) por los que pasan tres mojos. En febrero se pudre un lote de pimiento verde (merma anormal, a la PyG) y quedan 100 kg de mojo verde en reposo (producción en curso). En marzo sube el aceite y se fabrica por debajo de la capacidad normal: la ficha de costo 2026 explica las desviaciones y la subactividad va a la PyG. En abril la mano de obra sale de la nómina real y se parte en tarifa y eficiencia. Al cerrar cada mes, el coste por caja a precio medio ponderado y los asientos de variación de existencias (35 / 712 y 33 / 710). En «hasta el cierre», los meses quedan en borrador para cerrarlos tú; en «completo», enero y febrero cerrados y marzo y abril en borrador.',
  description_en = 'A mojo sauce factory in Tenerife (IGIC), January to April 2026: purchases, payroll, utilities, depreciation and sales in financial accounting, and in cost accounting five chained centres (receiving, grinding, filling, labelling and finished goods) that three sauces go through. In February a batch of green peppers rots (abnormal scrap, to the P&L) and 100 kg of green mojo are left resting (work in progress). In March oil goes up and the factory works below its normal capacity: the 2026 standard cost card explains the variances and the idle capacity cost goes to the P&L. In April labour comes from the real payroll and is split into rate and efficiency. At each month end, the cost per box at weighted average and the change in inventories entries (35 / 712 and 33 / 710). In «until closing», the months are left as drafts for you to close; in «complete», January and February are closed and March and April are drafts.'
where key = 'salsas_laurisilva';

-- Las empresas del caso que ya existen no reciben abril en costes (necesita sus facturas y asientos de abril): para
-- verlo, se crea la empresa del caso otra vez (como en la 0116, la 0117 y la 0118). Sí reciben las horas estándar.

-- ---------------------------------------------------------------------
-- 6) Control sobre la v0.79 (§7 del diseño): AF-94, AF-95 y AF-96
-- ---------------------------------------------------------------------
-- Lo que correspondería por despido improcedente a la misma persona (interna, AF-94): 33 días por año (45 hasta el
-- 12-02-2012), con su tope: 24 mensualidades; o, con antigüedad anterior al 12-02-2012, 720 días de salario salvo que lo
-- anterior dé más (máximo 42 mensualidades) (art. 56 y DT 11.ª ET; AF-95).
create or replace function erp.termination_unfair_amount(p_start date, p_months int, p_daily numeric, p_annual numeric)
returns numeric language plpgsql immutable set search_path = erp, public as $$
declare v_age interval; v_mpre int; v_pre numeric; v_raw numeric; v_cap numeric;
begin
  if p_start < '2012-02-12' then
    v_age := age('2012-02-12'::date, p_start);
    v_mpre := least((extract(year from v_age) * 12 + extract(month from v_age) + case when extract(day from v_age) > 0 then 1 else 0 end)::int, p_months);
    v_pre := round(p_daily * 45 * v_mpre / 12, 2);
    v_raw := v_pre + round(p_daily * 33 * (p_months - v_mpre) / 12, 2);
    v_cap := case when v_pre > round(720 * p_daily, 2) then least(v_pre, round(42 * p_annual / 12, 2)) else round(720 * p_daily, 2) end;
  else
    v_raw := round(p_daily * 33 * p_months / 12, 2);
    v_cap := round(24 * p_annual / 12, 2);
  end if;
  return least(v_raw, v_cap);
end $$;
revoke all on function erp.termination_unfair_amount(date, int, numeric, numeric) from public, anon;
grant execute on function erp.termination_unfair_amount(date, int, numeric, numeric) to authenticated;   -- solo aritmética: la usa termination_compute

-- El cálculo de la liquidación (el de la 0118) con AF-94, AF-95 y AF-96; y su contabilización (la de la 0118), que solo
-- guarda lo pactado en el improcedente y el objetivo (AF-96). Las cifras de Luis no cambian.
create or replace function erp.termination_compute(e erp.employees, p_date date, p_cause text, p_taken numeric,
                                                   p_recognized boolean default false, p_agreed numeric default null)
returns jsonb language plpgsql stable set search_path = erp, public as $$
declare
  v_period date := (date_trunc('month', p_date) + interval '1 month - 1 day')::date;
  v_year   int := extract(year from p_date)::int;
  c jsonb; e2 erp.employees; ag erp.labor_agreements; gr erp.agreement_groups; r record; d jsonb; ic jsonb;
  v_days int; f numeric; v_warn jsonb := '[]';
  -- el mes del cese
  v_month numeric := 0; v_ot numeric; v_taxable numeric; v_cc numeric; v_cp numeric; v_mee numeric := 0; v_mer numeric := 0;
  v_mdet jsonb := '[]'; v_lines jsonb := '[]'; v_b numeric; v_ae numeric; v_ar numeric;
  -- pagas extra
  v_extras int; v_prorated boolean; v_extra_base numeric; v_prev numeric := 0; v_acc numeric := 0; v_pending numeric := 0;
  -- vacaciones
  v_from date; v_dyear int; v_accrued numeric; v_vdays numeric; v_vday numeric; v_vac numeric;
  -- indemnización
  v_start date; v_age interval; v_months int; v_annual numeric; v_daily numeric; v_monthly numeric; v_dpy int := 0; v_cap_m int;
  v_legal_raw numeric := 0; v_legal numeric := 0; v_cap numeric; v_capped boolean := false; v_mpre int := 0; v_mpost int; v_pre_amt numeric;
  v_paid numeric; v_exempt numeric := 0; v_excess numeric; v_tax_ind numeric; v_red_ind numeric := 0; v_ind_irpf numeric;
  v_exempt_cause boolean; v_bonus numeric := 0; v_unfair numeric := 0;
  -- liquidación complementaria
  v_comp_base numeric; v_cee numeric := 0; v_cer numeric := 0; v_cdet jsonb := '[]';
  -- IRPF
  v_irpf_base numeric; v_quota_base numeric; v_pct numeric; v_irpf numeric;
  v_ee numeric; v_er numeric; v_gross numeric; v_net numeric;
begin
  if e.id is null then raise exception 'Employee not found'; end if;
  if p_date is null then raise exception 'The termination date is required'; end if;
  if p_cause is null or p_cause not in ('resignation', 'disciplinary', 'temporary_end', 'objective', 'unfair') then
    raise exception 'Choose a termination cause';
  end if;
  if p_date < e.hire_date then raise exception 'The termination date cannot be before the hire date'; end if;
  if coalesce(p_taken, 0) < 0 then raise exception 'The holiday days taken cannot be negative'; end if;
  if p_cause = 'temporary_end' and e.contract_type <> 'temporary' then
    v_warn := v_warn || jsonb_build_object('code', 'not_temporary');   -- solo como simulación (comparador)
  end if;
  -- v0.80.0 · AF-96: lo pactado solo existe en el improcedente y en el objetivo; con otra causa se ignora
  if p_cause not in ('unfair', 'objective') then p_agreed := null; end if;

  -- ---------- §2.2 · el mes del cese: los días trabajados (mes comercial de 30 días) ----------
  c := erp.payslip_core(e.id, v_period, false);
  v_days := case when p_date = v_period then 30 else least(extract(day from p_date)::int, 30) end;
  f := v_days / 30.0;
  v_ot := (c->>'overtime')::numeric;
  v_extras := (c->>'extras')::int; v_prorated := (c->>'prorated')::boolean; v_extra_base := (c->>'extra_base')::numeric;
  -- devengos del mes (sin la paga extra si no se prorratea: va aparte), a días trabajados
  for d in select x from jsonb_array_elements(c->'lines') x where x->>'section' = 'earning' loop
    v_b := case when d->>'concept' like 'overtime%' then (d->>'amount')::numeric else round((d->>'amount')::numeric * f, 2) end;
    v_month := v_month + v_b;
    v_lines := v_lines || (d || jsonb_build_object('amount', v_b)
               || case when f < 1 and d->>'unit' = 'day' then jsonb_build_object('qty', v_days) else '{}' end
               || case when f < 1 and d->>'unit' = 'month' and d->>'concept' not like 'overtime%' then jsonb_build_object('days', v_days) else '{}' end);
  end loop;
  v_taxable := case when f = 1 then (c->>'taxable')::numeric else round(((c->>'taxable')::numeric - v_ot) * f, 2) + v_ot end;
  v_cc := round((c->>'cc_base')::numeric * f, 2);
  v_cp := v_cc + least(v_ot, greatest((c->>'cp_base')::numeric - (c->>'cc_base')::numeric, 0));
  v_lines := v_lines || jsonb_build_object('section', 'base', 'concept', 'cc_base', 'amount', v_cc)
                     || jsonb_build_object('section', 'base', 'concept', 'cp_base', 'amount', v_cp);
  -- Seguridad Social del mes: la misma de la nómina, sobre las bases de los días trabajados
  for d in select x from jsonb_array_elements(c->'ss_detail') x loop
    v_b := case when f = 1 or d->>'concept' like 'overtime%' then (d->>'base')::numeric else round((d->>'base')::numeric * f, 2) end;
    v_ar := round(v_b * (d->>'employer_pct')::numeric / 100, 2); v_ae := round(v_b * (d->>'employee_pct')::numeric / 100, 2);
    v_mer := v_mer + v_ar; v_mee := v_mee + v_ae;
    v_mdet := v_mdet || (d || jsonb_build_object('base', v_b, 'employer', v_ar, 'employee', v_ae));
  end loop;

  -- ---------- §2.2 · las pagas extra devengadas y no cobradas (0 si se prorratean) ----------
  if not v_prorated and v_extras > 0 then
    select coalesce(sum(s.extra_accrual), 0) into v_prev
    from erp.payslips s join erp.payroll_runs pr on pr.id = s.run_id
    where s.employee_id = e.id and pr.status = 'posted' and pr.period < v_period
      and pr.period > (select coalesce(max(pr2.period), '1900-01-01') from erp.payslips s2 join erp.payroll_runs pr2 on pr2.id = s2.run_id
                       where s2.employee_id = e.id and pr2.status = 'posted' and pr2.period < v_period and s2.extra_paid > 0);
    v_acc := round(v_extra_base * v_extras / 12 * f, 2);   -- lo de este mes (640 / 465)
    v_pending := v_prev + v_acc;                            -- todo se paga ahora (465)
    v_lines := v_lines || jsonb_build_object('section', 'accrual', 'concept', 'extra_accrual', 'qty', v_extras, 'base', v_extra_base,
                                             'amount', v_acc, 'unit', 'month', 'salary_kind', 'salary', 'contributes', true, 'tax', 'taxable', 'variable', false)
                       || jsonb_build_object('section', 'extra_paid', 'concept', 'extra_pending', 'base', v_prev, 'amount', v_pending,
                                             'salary_kind', 'salary', 'contributes', true, 'tax', 'taxable', 'variable', false);
  end if;

  -- ---------- §2.2 · vacaciones no disfrutadas: 30 × días del año hasta el cese / 365 − disfrutadas ----------
  if e.agreement_group is not null then
    select * into ag from erp.labor_agreements where company_id = e.company_id and year = v_year;
    select * into gr from erp.agreement_groups where agreement_id = ag.id and code = e.agreement_group;
    v_vday := (gr.base_salary + coalesce((select (l->>'amount')::numeric from jsonb_array_elements(c->'lines') l
                                          where l->>'concept' = 'seniority' limit 1), 0)) / 30;
  else
    v_vday := e.monthly_salary / 30;
  end if;
  v_from := greatest(make_date(v_year, 1, 1), e.hire_date);
  v_dyear := p_date - v_from + 1;
  v_accrued := round(30.0 * v_dyear / 365, 2);
  v_vdays := v_accrued - coalesce(p_taken, 0);
  if v_vdays < 0 then v_warn := v_warn || jsonb_build_object('code', 'holidays_exceeded', 'days', -v_vdays); v_vdays := 0; end if;
  v_vac := round(v_vdays * v_vday, 2);
  if v_vac <> 0 then
    v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'holidays', 'qty', v_vdays, 'price', round(v_vday, 4),
                                             'amount', v_vac, 'unit', 'day', 'salary_kind', 'salary', 'contributes', true, 'tax', 'taxable', 'variable', false);
  end if;

  -- ---------- §2.3 · salario regulador: el anual de convenio con pagas, sin lo extrasalarial ----------
  if e.agreement_group is not null then
    select coalesce(sum(b.amount), 0) into v_bonus from erp.agreement_bonuses b
    where b.agreement_id = ag.id and b.salary_kind = 'salary' and not b.variable;
    v_annual := (v_vday * 30) * 12 + v_extra_base * v_extras + v_bonus * 12;
  else
    v_annual := e.monthly_salary * (12 + e.extra_payments);
  end if;
  v_annual := round(v_annual, 2);
  v_daily := round(v_annual / 365, 4);
  v_monthly := round(v_annual / 12, 2);

  -- ---------- §2.1 · la indemnización legal de la causa ----------
  v_start := coalesce(e.seniority_date, e.hire_date);
  v_age := age(p_date + 1, v_start);   -- los meses de servicio; el mes empezado cuenta entero (prorrateo por meses)
  v_months := (extract(year from v_age) * 12 + extract(month from v_age) + case when extract(day from v_age) > 0 then 1 else 0 end)::int;
  v_dpy := case p_cause when 'temporary_end' then 12 when 'objective' then 20 when 'unfair' then 33 else 0 end;
  v_cap_m := case p_cause when 'objective' then 12 when 'unfair' then 24 end;
  if v_dpy > 0 then
    if p_cause = 'unfair' and v_start < '2012-02-12' then
      -- 45 días por año hasta el 12-02-2012 y 33 desde entonces (DT 11.ª ET)
      v_age := age('2012-02-12'::date, v_start);
      v_mpre := least((extract(year from v_age) * 12 + extract(month from v_age) + case when extract(day from v_age) > 0 then 1 else 0 end)::int, v_months);
      v_mpost := v_months - v_mpre;
      v_pre_amt := round(v_daily * 45 * v_mpre / 12, 2);
      v_legal_raw := v_pre_amt + round(v_daily * 33 * v_mpost / 12, 2);
      -- v0.80.0 · AF-95: el tope es de 720 días de salario (DT 11.ª ET), salvo que lo anterior al 12-02-2012 dé más
      --           días: entonces manda eso, con un máximo de 42 mensualidades
      v_cap := case when v_pre_amt > round(720 * v_daily, 2) then least(v_pre_amt, round(42 * v_annual / 12, 2)) else round(720 * v_daily, 2) end;
    else
      v_legal_raw := round(v_daily * v_dpy * v_months / 12, 2);
      v_cap := case when v_cap_m is not null then round(v_cap_m * v_annual / 12, 2) end;   -- los topes, sobre el mismo salario
    end if;
    v_legal := case when v_cap is not null and v_legal_raw > v_cap then v_cap else v_legal_raw end;
    v_capped := v_cap is not null and v_legal_raw > v_cap;
  end if;
  if p_agreed is not null and p_agreed < v_legal then
    raise exception 'The agreed amount (%) cannot be lower than the legal severance pay (%)', p_agreed, v_legal;
  end if;
  v_paid := coalesce(p_agreed, v_legal);
  v_excess := v_paid - v_legal;
  -- §2.5 · exenta solo la legal: despido objetivo (causas económicas, técnicas, organizativas o de producción) y el
  --        improcedente reconocido en conciliación o sentencia; el fin de contrato temporal NO está exento
  v_exempt_cause := p_cause = 'objective' or (p_cause = 'unfair' and coalesce(p_recognized, false));
  -- v0.80.0 · AF-94: en el despido objetivo, la exención llega hasta lo que correspondería por improcedente (con sus
  --           topes), no solo hasta los 20 días (art. 7.e LIRPF); en el improcedente reconocido, hasta la legal.
  --           El máximo exento, 180.000 €. La cotización no cambia: solo se excluye la legal de la causa.
  if v_dpy > 0 then v_unfair := erp.termination_unfair_amount(v_start, v_months, v_daily, v_annual); end if;
  if p_cause = 'objective' then v_exempt := least(v_paid, greatest(v_legal, v_unfair), 180000);
  elsif v_exempt_cause then v_exempt := least(v_legal, 180000); end if;
  v_tax_ind := v_paid - v_exempt;
  -- lo que tributa, con la reducción del 30 % si se generó en más de dos años (art. 18.2 LIRPF)
  if v_tax_ind > 0 and v_months > 24 then v_red_ind := round(v_tax_ind * 0.30, 2); end if;
  v_ind_irpf := v_tax_ind - v_red_ind;
  if v_paid <> 0 then
    if v_legal <> 0 then
      v_lines := v_lines || jsonb_build_object('section', 'indemnity', 'concept', 'indemnity_legal', 'qty', round(v_months / 12.0, 4),
        'days_per_year', v_dpy, 'price', v_daily, 'amount', v_legal, 'salary_kind', 'non_salary', 'contributes', false,
        'tax', case when v_exempt_cause then 'exempt' else 'taxable' end, 'unit', 'unit', 'variable', false);
    end if;
    if v_excess <> 0 then
      v_lines := v_lines || jsonb_build_object('section', 'indemnity', 'concept', 'indemnity_excess', 'amount', v_excess,
        'salary_kind', 'non_salary', 'contributes', true, 'tax', case when v_exempt >= v_paid then 'exempt' else 'taxable' end,
        'unit', 'unit', 'variable', false);
    end if;
  end if;

  -- ---------- §2.4 · liquidación complementaria: las vacaciones (y el exceso de indemnización) con los mismos tipos ----------
  v_comp_base := v_vac + v_excess;
  if v_comp_base <> 0 then
    v_lines := v_lines || jsonb_build_object('section', 'base', 'concept', 'comp_base', 'amount', v_comp_base);
    for r in select * from erp.ss_rates s where s.year = v_year and s.concept not like 'overtime%' and s.concept not like 'solidarity%'
             and s.concept <> case e.contract_type when 'indefinite' then 'unemployment_temporary' else 'unemployment_indefinite' end
             order by s.sort loop
      v_ar := round(v_comp_base * r.employer_pct / 100, 2); v_ae := round(v_comp_base * r.employee_pct / 100, 2);
      v_cer := v_cer + v_ar; v_cee := v_cee + v_ae;
      v_cdet := v_cdet || jsonb_build_object('concept', 'comp_' || r.concept, 'name', r.name, 'name_en', r.name_en, 'base', v_comp_base,
                                             'employer_pct', r.employer_pct, 'employee_pct', r.employee_pct, 'employer', v_ar, 'employee', v_ae, 'comp', true);
    end loop;
    v_ar := round(v_comp_base * e.at_ep_pct / 100, 2); v_cer := v_cer + v_ar;
    v_cdet := v_cdet || jsonb_build_object('concept', 'comp_at_ep', 'name', 'Accidentes de trabajo y enfermedades profesionales',
      'name_en', 'Work accidents and occupational diseases', 'base', v_comp_base, 'employer_pct', e.at_ep_pct, 'employee_pct', 0,
      'employer', v_ar, 'employee', 0, 'comp', true);
  end if;
  v_ee := v_mee + v_cee; v_er := v_mer + v_cer;
  -- líneas de las cuotas: las del mes y las de la complementaria
  select v_lines || coalesce(jsonb_agg(jsonb_build_object('section', 'employee', 'concept', z->>'concept', 'name', z->>'name', 'name_en', z->>'name_en',
           'base', (z->>'base')::numeric, 'pct', (z->>'employee_pct')::numeric, 'amount', (z->>'employee')::numeric) order by o), '[]')
    into v_lines
  from jsonb_array_elements(v_mdet || v_cdet) with ordinality x(z, o) where (z->>'employee')::numeric <> 0;

  -- ---------- §2.5 · IRPF: regularización al cese (ya no quedan meses por cobrar) ----------
  v_irpf_base := v_taxable + v_vac + v_pending + v_tax_ind;          -- sobre lo que se retiene
  v_quota_base := v_taxable + v_vac + v_pending + v_ind_irpf;        -- lo que cuenta para el tipo (con la reducción)
  if e.irpf_auto then
    e2 := e; e2.end_date := p_date;                                  -- sin previsión: los meses que quedan son 0
    ic := erp.irpf_compute(e2, v_period, jsonb_build_object('irpf_base', v_quota_base, 'ss_employee', v_ee));
    v_pct := (ic->>'pct')::numeric;
  else
    v_pct := e.irpf_pct;
  end if;
  v_irpf := round(v_irpf_base * v_pct / 100, 2);
  v_lines := v_lines || jsonb_build_object('section', 'irpf', 'concept', 'irpf', 'base', v_irpf_base, 'pct', v_pct, 'amount', v_irpf);
  select v_lines || coalesce(jsonb_agg(jsonb_build_object('section', 'employer', 'concept', z->>'concept', 'name', z->>'name', 'name_en', z->>'name_en',
           'base', (z->>'base')::numeric, 'pct', (z->>'employer_pct')::numeric, 'amount', (z->>'employer')::numeric) order by o), '[]')
    into v_lines
  from jsonb_array_elements(v_mdet || v_cdet) with ordinality x(z, o) where (z->>'employer')::numeric <> 0;

  v_gross := v_month + v_vac + v_pending + v_paid;                   -- total devengado (lo que se cobra antes de descuentos)
  v_net := v_gross - v_ee - v_irpf;
  return jsonb_build_object(
    'employee_id', e.id, 'code', e.code, 'name', e.name, 'contract_type', e.contract_type, 'agreement_group', e.agreement_group,
    'date', p_date, 'period', v_period, 'cause', p_cause, 'recognized', coalesce(p_recognized, false), 'agreed', p_agreed,
    'warnings', v_warn || coalesce(c->'warnings', '[]'),
    'month', jsonb_build_object('days', v_days, 'salary', v_month, 'overtime', v_ot, 'taxable', v_taxable, 'cc_base', v_cc, 'cp_base', v_cp,
                                'ss_employee', v_mee, 'ss_employer', v_mer),
    'extras', jsonb_build_object('count', v_extras, 'prorated', v_prorated, 'base', v_extra_base, 'previous', v_prev, 'this_month', v_acc, 'pending', v_pending),
    'holidays', jsonb_build_object('from', v_from, 'days_in_year', v_dyear, 'accrued', v_accrued, 'taken', coalesce(p_taken, 0),
                                   'days', v_vdays, 'day_salary', round(v_vday, 4), 'amount', v_vac),
    'regulator', jsonb_build_object('annual', v_annual, 'daily', v_daily, 'monthly', v_monthly, 'bonuses', v_bonus),
    'service', jsonb_build_object('start', v_start, 'months', v_months, 'years', round(v_months / 12.0, 4), 'months_pre_2012', v_mpre),
    'indemnity', jsonb_build_object('days_per_year', v_dpy, 'raw', v_legal_raw, 'cap_months', v_cap_m, 'cap', v_cap, 'capped', v_capped,
                                    'legal', v_legal, 'paid', v_paid, 'excess', v_excess, 'exempt_cause', v_exempt_cause, 'exempt', v_exempt,
                                    'unfair_limit', v_unfair,
                                    'taxable', v_tax_ind, 'reduction', v_red_ind, 'no_contribution', v_legal, 'contributes', v_excess),
    'complementary', jsonb_build_object('base', v_comp_base, 'ss_employee', v_cee, 'ss_employer', v_cer, 'detail', v_cdet),
    'ss_detail', v_mdet || v_cdet,
    'irpf_detail', ic, 'irpf_auto', e.irpf_auto, 'irpf_base', v_irpf_base, 'irpf_quota_base', v_quota_base, 'irpf_pct', v_pct, 'irpf', v_irpf,
    'irpf_quota', (ic->>'quota')::numeric,
    'gross', v_gross, 'ss_employee', v_ee, 'ss_employer', v_er, 'net', v_net,
    'cost', v_gross - v_pending + v_acc + v_er,
    'entry', jsonb_build_object('a640', v_month + v_vac + v_acc, 'a641', v_paid, 'a642', v_er, 'a465_debit', v_pending,
                                'a476', v_ee + v_er, 'a4751', v_irpf, 'a465', v_net + v_acc),
    'lines', v_lines);
end $$;

create or replace function erp.post_termination(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare
  e erp.employees; c jsonb; v_date date := (p->>'date')::date; v_period date; v_entry uuid; v_run uuid; v_id uuid; v_no int;
  a640 uuid; a641 uuid; a642 uuid; a476 uuid; a4751 uuid; a465 uuid; x record;
begin
  select * into e from erp.employees where id = (p->>'employee_id')::uuid;
  if e.id is null or not erp.can_write(e.company_id) then raise exception 'No permission to register payroll in this company'; end if;
  if v_date is null then raise exception 'The termination date is required'; end if;
  v_period := (date_trunc('month', v_date) + interval '1 month - 1 day')::date;
  if exists (select 1 from erp.terminations t where t.employee_id = e.id and t.status = 'posted') then
    raise exception 'This employee already has a posted termination: undo it first';
  end if;
  if p->>'cause' = 'temporary_end' and e.contract_type <> 'temporary' then
    raise exception 'The end of a temporary contract needs a temporary contract';
  end if;
  if exists (select 1 from erp.payroll_runs r where r.company_id = e.company_id and r.status = 'posted' and r.kind = 'monthly' and r.period >= v_period) then
    raise exception 'The payroll of % or a later one is already posted: the settlement includes the month, undo it first', to_char(v_period, 'MM/YYYY');
  end if;
  c := erp.termination_compute(e, v_date, p->>'cause', coalesce((p->>'vacation_days_taken')::numeric, 0),
                               coalesce((p->>'recognized')::boolean, false), nullif(p->>'agreed_indemnity', '')::numeric);

  a640 := erp.adjust_account(e.company_id, '640', 'Sueldos y salarios');
  a641 := erp.adjust_account(e.company_id, '641', 'Indemnizaciones');
  a642 := erp.adjust_account(e.company_id, '642', 'Seguridad Social a cargo de la empresa');
  a476 := erp.adjust_account(e.company_id, '476', 'Organismos de la Seguridad Social, acreedores');
  a4751 := erp.adjust_account(e.company_id, '4751', 'Hacienda Pública, acreedora por retenciones practicadas');
  a465 := erp.adjust_account(e.company_id, '465', 'Remuneraciones pendientes de pago');
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e.company_id, erp.adjust_fiscal_year(e.company_id, v_date), v_date, 'Liquidación y finiquito de ' || e.code || ' · ' || e.name)
  returning id into v_entry;
  insert into erp.payroll_runs (company_id, period, entry_id, kind) values (e.company_id, v_period, v_entry, 'termination') returning id into v_run;
  insert into erp.payslips (run_id, employee_id, company_id, salary, extra_accrual, extra_paid, indemnity, ss_base, ss_employee, ss_employer,
                            ss_detail, irpf_pct, irpf, net, warnings, cc_base, cp_base, overtime, employer_cost,
                            irpf_base, irpf_auto, irpf_quota, irpf_detail)
  values (v_run, e.id, e.company_id, (c->'month'->>'salary')::numeric + (c->'holidays'->>'amount')::numeric, (c->'extras'->>'this_month')::numeric,
          (c->'extras'->>'pending')::numeric, (c->'indemnity'->>'paid')::numeric, (c->'month'->>'cc_base')::numeric,
          (c->>'ss_employee')::numeric, (c->>'ss_employer')::numeric, c->'ss_detail', (c->>'irpf_pct')::numeric, (c->>'irpf')::numeric,
          (c->>'net')::numeric, c->'warnings', (c->'month'->>'cc_base')::numeric, (c->'month'->>'cp_base')::numeric,
          (c->'month'->>'overtime')::numeric, (c->>'cost')::numeric, (c->>'irpf_base')::numeric, (c->>'irpf_auto')::boolean,
          (c->>'irpf_quota')::numeric, c->'irpf_detail');
  insert into erp.payslip_lines (run_id, employee_id, company_id, line_no, section, concept, name, name_en, qty, price, base, pct, amount,
                                 salary_kind, contributes, tax, unit, variable)
  select v_run, e.id, e.company_id, o, l->>'section', coalesce(l->>'code', l->>'concept'), l->>'name', l->>'name_en',
         (l->>'qty')::numeric, (l->>'price')::numeric, (l->>'base')::numeric, (l->>'pct')::numeric, (l->>'amount')::numeric,
         l->>'salary_kind', (l->>'contributes')::boolean, l->>'tax', l->>'unit', (l->>'variable')::boolean
  from jsonb_array_elements(c->'lines') with ordinality x(l, o);
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
  select v_entry, e.company_id, row_number() over (order by y.k), y.acc, y.d, y.h, e.code || ' · ' || e.name || ' · ' || y.txt
  from (values
    (1, a640, (c->'month'->>'salary')::numeric, 0::numeric, 'salario del mes del cese'),
    (2, a640, (c->'holidays'->>'amount')::numeric, 0::numeric, 'vacaciones no disfrutadas'),
    (3, a640, (c->'extras'->>'this_month')::numeric, 0::numeric, 'paga extra devengada'),
    (4, a641, (c->'indemnity'->>'paid')::numeric, 0::numeric, 'indemnización'),
    (5, a465, (c->'extras'->>'pending')::numeric, 0::numeric, 'pagas extra pendientes que se pagan'),
    (6, a642, (c->>'ss_employer')::numeric, 0::numeric, 'Seguridad Social a cargo de la empresa (con la liquidación complementaria)'),
    (7, a476, 0::numeric, (c->>'ss_employer')::numeric + (c->>'ss_employee')::numeric, 'cuotas de la Seguridad Social'),
    (8, a4751, 0::numeric, (c->>'irpf')::numeric, 'retención del IRPF'),
    (9, a465, 0::numeric, (c->>'net')::numeric, 'líquido del finiquito'),
    (10, a465, 0::numeric, (c->'extras'->>'this_month')::numeric, 'paga extra devengada')) as y(k, acc, d, h, txt)
  where y.d <> 0 or y.h <> 0;
  v_no := erp.adjust_finish(v_entry);
  insert into erp.terminations (company_id, employee_id, termination_date, cause, vacation_days_taken, recognized, agreed_indemnity,
                                run_id, status, prev_end_date, detail)
  values (e.company_id, e.id, v_date, p->>'cause', coalesce((p->>'vacation_days_taken')::numeric, 0), coalesce((p->>'recognized')::boolean, false),
          case when p->>'cause' in ('unfair', 'objective') then nullif(p->>'agreed_indemnity', '')::numeric end,   -- AF-96
          v_run, 'posted', e.end_date, c)
  returning id into v_id;
  update erp.employees set end_date = v_date where id = e.id;   -- §2.7: de baja; no entra en las nóminas siguientes
  return jsonb_build_object('termination_id', v_id, 'run_id', v_run, 'entry_no', v_no, 'net', c->'net', 'gross', c->'gross');
end $$;


-- ---------------------------------------------------------------------
-- 7) Permisos de las funciones que cambian (las nuevas ya los tienen arriba)
-- ---------------------------------------------------------------------
revoke all on function erp.cost_subactivity(uuid), erp.cost_allocations(uuid) from public, anon, authenticated;
revoke all on function erp.cost_month_calc(uuid), erp.cost_margin(uuid), erp.cost_standard_sheet(uuid, int),
  erp.budget_month_variance(uuid, uuid) from public, anon;
revoke all on function erp.budget_month_variance(uuid, uuid) from authenticated;
grant execute on function erp.cost_month_calc(uuid), erp.cost_margin(uuid), erp.cost_standard_sheet(uuid, int) to authenticated;
revoke all on function erp.cost_case_salsas_payroll(uuid) from public, anon;
grant execute on function erp.cost_case_salsas_payroll(uuid) to authenticated;
revoke all on function erp.termination_compute(erp.employees, date, text, numeric, boolean, numeric), erp.post_termination(jsonb) from public, anon;
grant execute on function erp.termination_compute(erp.employees, date, text, numeric, boolean, numeric), erp.post_termination(jsonb) to authenticated;
