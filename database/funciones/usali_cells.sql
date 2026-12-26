-- =====================================================================
-- erp.usali_cells · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0147_usali_statement   →   la vigente es la de 0147_usali_statement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.usali_cells(p_company uuid, p_month date, p_compare boolean)
 RETURNS TABLE(col text, line text, section text, account_no text, name text, name_en text, concept text, amount numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  with acc as (
    select g.id, g.account_no, g.name, g.name_en, d.kind, z.line, coalesce(case when g.account_no like '6%' then o.section end, erp.usali_section(g.account_no, z.line)) as section
    from erp.gl_accounts g left join erp.account_departments ad on ad.company_id = p_company and ad.gl_account_id = g.id left join erp.departments d on d.id = ad.department_id
    left join erp.account_usali_overrides o on o.company_id = p_company and o.gl_account_id = g.id
    cross join lateral (select coalesce(o.usali_line, erp.usali_line_of(g.account_no, d.kind, coalesce(d.usali_line, d.role))) as line) z
    where g.company_id = p_company and g.account_type = 'posting' and g.account_no ~ '^[67]'),
  mv as (
    select l.gl_account_id as id, (e.posting_date >= make_date(extract(year from p_month)::int, 1, 1)) as now, date_trunc('month', e.posting_date)::date in (p_month, (p_month - interval '1 year')::date) as mo, sum(l.credit - l.debit) as v
    from erp.journal_entries e join erp.journal_lines l on l.entry_id = e.id
    where e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal'
      and (e.posting_date between make_date(extract(year from p_month)::int, 1, 1) and (p_month + interval '1 month')::date - 1
           or p_compare and e.posting_date between make_date(extract(year from p_month)::int - 1, 1, 1) and (p_month - interval '11 months')::date - 1)
    group by 1, 2, 3),
  bud as (
    select l.id, l.month, coalesce(l.label, l.concept) as key, l.label_en, l.concept as eng, b.engine, case when l.section = 'income' then l.amount else -l.amount end as v
    from erp.budget_models b join erp.budget_model_lines l on l.model_id = b.id
    where p_compare and b.company_id = p_company and b.year = extract(year from p_month)::int and l.month <= extract(month from p_month)::int and l.section in ('income', 'variable', 'fixed', 'tax')),
  -- el reparto entre subcuentas, con redondeo acumulado: las partes suman siempre el total
  w as (
    select a.concept, a.gl_account_id, sum(a.weight) over (partition by a.concept) as total, sum(a.weight) over (partition by a.concept order by g.account_no) as cum, a.weight
    from erp.usali_budget_accounts a join erp.gl_accounts g on g.id = a.gl_account_id where a.company_id = p_company),
  bl as (
    select b.month, x.line, x.section, x.account_no, x.name, x.name_en, b.key, round(b.v * w.cum / w.total, 2) - round(b.v * (w.cum - w.weight) / w.total, 2) as v
    from bud b join w on w.concept = b.key join acc x on x.id = w.gl_account_id
    union all
    -- sin reparto guardado: lo que el motor del hotel ya dice de quién es; lo demás, sin clasificar
    select b.month, z.line, z.section, null, b.key, b.label_en, b.key, b.v
    from bud b cross join lateral (select
        case when b.eng = 'corporate_tax' then 'income_tax' when b.eng = 'depreciation' then 'depreciation' when b.engine <> 'hotel' then 'unassigned'
             when b.eng in ('rooms', 'commission', 'amenities') then 'rooms' when b.eng in ('food_beverage', 'food_cost') then 'food_beverage' else 'unassigned' end as line,
        case when b.v > 0 then 'revenue' when b.eng = 'food_cost' then 'cogs' when b.eng = 'payroll' then 'labor' else 'other' end as section) z
    where not exists (select 1 from w where w.concept = b.key))
  select c.col, x.line, x.section, x.account_no, x.name, x.name_en, null::text, sum(mv.v)
  from mv join acc x on x.id = mv.id cross join lateral (values (case when mv.now then 'm' else 'mp' end, mv.mo), (case when mv.now then 'ytd' else 'yp' end, true)) c(col, ok) where c.ok group by 1, 2, 3, 4, 5, 6
  union all
  select c.col, b.line, b.section, b.account_no, b.name, b.name_en, b.key, sum(b.v)
  from bl b cross join lateral (values ('mb', b.month = extract(month from p_month)::int), ('yb', true)) c(col, ok) where c.ok group by 1, 2, 3, 4, 5, 6, 7;
$function$
;
