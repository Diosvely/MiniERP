-- =====================================================================
-- erp.cost_month_inputs · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0119_labour_variance 0120_stock_kardex 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_month_inputs(p_month uuid)
 RETURNS TABLE(id uuid, month_id uuid, company_id uuid, center_id uuid, product_id uuid, account text, concept text, description text, quantity numeric, unit text, amount numeric, sort integer, behavior text, source text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with m as (select cm.id, cm.company_id, erp.cost_has_payroll(cm.id) as pay, erp.stock_active(cm.company_id, cm.year, cm.month) as stock,
                    make_date(cm.year, cm.month, 1) as d0, (make_date(cm.year, cm.month, 1) + interval '1 month' - interval '1 day')::date as d1
             from erp.cost_months cm where cm.id = p_month),
  sv as (   -- 0120: los vales y los recuentos del mes
    select sm.center_id, ma.purchase_account as acc,
           sum(case sm.kind when 'issue' then sm.amount when 'return' then -sm.amount else 0 end) as consumption,
           sum(case when sm.kind = 'count' and sm.qty < 0 then sm.amount when sm.kind = 'count' then -sm.amount else 0 end) as diff,
           sum(case when sm.kind in ('vendor_return', 'price') then -coalesce(sm.spent_amount, 0) else 0 end) as spent   -- 0166
    from m join erp.stock_moves sm on sm.company_id = m.company_id and sm.move_date between m.d0 and m.d1
    join erp.materials ma on ma.id = sm.material_id
    where m.stock group by sm.center_id, ma.purchase_account),
  pl as (select * from erp.cost_payroll_labour(p_month)),
  outc as (select c.id from erp.cost_centers c join m on c.company_id = m.company_id where c.kind = 'outside' order by c.sort, c.code limit 1)
  select i.id, i.month_id, i.company_id, i.center_id, i.product_id, i.account, i.concept, i.description, i.quantity::numeric, i.unit,
         i.amount::numeric, i.sort, i.behavior, 'parte'
  from erp.cost_inputs i join m on m.id = i.month_id
  where not (m.pay and i.concept = 'labour') and not (m.stock and i.concept = 'material')
  union all
  select null, m.id, m.company_id, sv.center_id, null, sv.acc, 'material', 'Vales de almacén', null, null, sv.consumption,
         (800 + row_number() over (order by sv.acc))::int, null, 'stock'
  from m join sv on sv.center_id is not null where sv.consumption <> 0
  union all
  select null, m.id, m.company_id, outc.id, null, sv.acc, 'other', 'Diferencias de inventario (gasto del periodo)', null, null,
         sum(sv.diff), (850 + row_number() over (order by sv.acc))::int, null, 'stock_difference'
  from m join sv on true join outc on true group by m.id, m.company_id, outc.id, sv.acc having sum(sv.diff) <> 0
  union all   -- 0166: la parte de los abonos del proveedor que corresponde a material ya gastado
  select null, m.id, m.company_id, outc.id, null, sv.acc, 'other', 'Abonos del proveedor de material ya gastado', null, null,
         sum(sv.spent), (870 + row_number() over (order by sv.acc))::int, null, 'stock_credit'
  from m join sv on true join outc on true group by m.id, m.company_id, outc.id, sv.acc having sum(sv.spent) <> 0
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
$function$
;
