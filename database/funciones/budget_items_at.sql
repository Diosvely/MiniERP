-- =====================================================================
-- erp.budget_items_at · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_items_at(p_model uuid, p_date date)
 RETURNS TABLE(item text, amount numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  with b as (select * from erp.budget_models where id = p_model),
  h as (select coalesce((b.assumptions#>>'{payroll,ss_share}')::numeric, 24) as p_ss, coalesce((b.assumptions#>>'{payroll,worker}')::numeric, 6.35) as p_wk, coalesce((b.assumptions#>>'{payroll,irpf}')::numeric, 15) as p_ir from b),
  l as (select l.* from erp.budget_model_lines l, b where l.model_id = b.id and (make_date(b.year, l.month, 1) + interval '1 month')::date - 1 <= p_date),
  pay as (select l.month, sum(l.amount) as total, round(sum(l.amount) * (select p_ss from h) / 100, 2) as ss from l where l.flow = 'payroll' group by l.month),
  split as (select total, ss, round((total - ss) * h.p_wk / 100, 2) as wk, round((total - ss) * h.p_ir / 100, 2) as ir from pay, h),
  c as (select c.* from erp.budget_cash_lines c where c.model_id = p_model and c.cash_date <= p_date),
  m as (
    select o.item, o.amount as v from b, erp.budget_opening(b.company_id, b.year) o
    -- lo que se cobra o se paga pasa por el tercero, con su impuesto
    union all select l.party, case l.flow when 'collection' then l.amount + l.tax else -(l.amount + l.tax - l.withholding) end from l where l.flow in ('collection', 'payment')
    union all select 'tax_igic', case l.flow when 'collection' then -l.tax else l.tax end from l where l.flow in ('collection', 'payment')
    union all select 'tax_irpf', -l.withholding from l
    -- la partida que se mueve: contrapartida de un movimiento de balance, o de un ingreso o gasto que no se cobra ni se paga
    union all select l.item, case l.flow when 'collection' then -l.amount when 'payment' then l.amount else case when l.section = 'income' then l.amount else -l.amount end end from l where l.item is not null
    union all select x.item, -x.v from split cross join lateral (values ('staff', total - ss - wk - ir), ('social_security', ss + wk), ('tax_irpf', ir)) x(item, v)
    union all select c.party, case c.kind when 'collection' then -c.amount else c.amount end from c
    union all select 'cash', case c.kind when 'collection' then c.amount else -c.amount end from c)
  select m.item, sum(m.v) from m group by m.item;
$function$
;
