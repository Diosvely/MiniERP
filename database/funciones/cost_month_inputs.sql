-- =====================================================================
-- erp.cost_month_inputs · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_month_inputs(p_month uuid)
 RETURNS TABLE(id uuid, month_id uuid, company_id uuid, center_id uuid, product_id uuid, account text, concept text, description text, quantity numeric, unit text, amount numeric, sort integer, behavior text, source text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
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
$function$
;
