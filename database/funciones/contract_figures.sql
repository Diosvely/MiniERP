-- =====================================================================
-- erp.contract_figures · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.contract_figures(p_company uuid, p_year integer, p_month integer)
 RETURNS TABLE(contract_id uuid, estimated numeric, first_estimate numeric, cost_month numeric, cost numeric, income numeric, income_month numeric, certified_month numeric, certified numeric, balance numeric, provision numeric, provision_move numeric, posted_income numeric, posted_balance numeric, posted_provision numeric, posted_move numeric, done boolean, later boolean, to_post numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  with d as (select make_date(p_year, p_month, 1) as d0, (make_date(p_year, p_month, 1) + interval '1 month')::date - 1 as d1),
  c as (select k.* from erp.contracts k, d where k.company_id = p_company and k.start_date <= d.d1 and (k.closed_on is null or k.closed_on >= d.d0)),
  x as (
    select c.id, c.price, c.asset_account_id, c.measure,
      coalesce((select r.estimated_cost from erp.contract_revisions r where r.contract_id = c.id and r.revision_date <= d.d1 order by r.revision_date desc limit 1), 0) as est,
      (select r.estimated_cost from erp.contract_revisions r where r.contract_id = c.id order by r.revision_date limit 1) as est0,
      -- el coste incurrido: los gastos del departamento (sin las provisiones, 69x)
      case c.measure when 'hours' then th.total else cm.total end as cost, case c.measure when 'hours' then th.this else cm.this end as cost_m,   -- 0135
       ct.total as cert, ct.this as cert_m,
      -- el último mes calculado hasta este (si es este mismo, está hecho) y el anterior
      l as last, pr as prev
    from c cross join d
    cross join lateral (select coalesce(sum(jl.debit - jl.credit), 0) as total, coalesce(sum(jl.debit - jl.credit) filter (where j.posting_date >= d.d0), 0) as this
      from erp.account_departments ad join erp.gl_accounts g on g.id = ad.gl_account_id and g.account_no like '6%' and g.account_no not like '69%'
      join erp.journal_lines jl on jl.gl_account_id = g.id and jl.company_id = p_company join erp.journal_entries j on j.id = jl.entry_id
      where ad.company_id = p_company and ad.department_id = c.department_id and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date <= d.d1) cm
    -- 0135 · en horas: las de sus partes
    cross join lateral (select coalesce(sum(t.hours), 0) as total, coalesce(sum(t.hours) filter (where t.work_date >= d.d0), 0) as this
      from erp.service_jobs sj join erp.timesheets t on t.job_id = sj.id where sj.contract_id = c.id and t.work_date <= d.d1) th
    -- lo certificado: lo facturado contra la 4309 del contrato
    cross join lateral (select coalesce(sum(il.amount * il.sign), 0) as total, coalesce(sum(il.amount * il.sign) filter (where i.posting_date >= d.d0), 0) as this
      from erp.invoices i join erp.invoice_lines il on il.invoice_id = i.id and il.gl_account_id = c.asset_account_id
      where i.contract_id = c.id and i.invoice_type = 'sale' and i.posting_date <= d.d1) ct
    left join lateral (select m.* from erp.contract_months m where m.contract_id = c.id and (m.year, m.month) <= (p_year, p_month) order by m.year desc, m.month desc limit 1) l on true
    left join lateral (select m.* from erp.contract_months m where m.contract_id = c.id and (m.year, m.month) < (p_year, p_month) order by m.year desc, m.month desc limit 1) pr on true),
  y as (select x.*, erp.contract_income(x.price, x.cost, x.est) as inc from x),
  z as (select y.*, case y.measure when 'hours' then 0 else erp.contract_provision(y.price, y.est, y.cost, y.inc) end as prov from y)
  select z.id, z.est, z.est0, z.cost_m, z.cost, z.inc, z.inc - coalesce((z.prev).income, 0), z.cert_m, z.cert, z.inc - z.cert,
    z.prov, z.prov - coalesce((z.prev).provision, 0),
    coalesce((z.last).income, 0), coalesce((z.last).balance, 0), coalesce((z.last).provision, 0),
    case when ((z.last).year, (z.last).month) = (p_year, p_month) then (z.last).provision_move else 0 end,
    coalesce(((z.last).year, (z.last).month) = (p_year, p_month), false),
    exists (select 1 from erp.contract_months m where m.contract_id = z.id and (m.year, m.month) > (p_year, p_month)),
    abs(z.inc - coalesce((z.last).income, 0)) + abs(z.prov - coalesce((z.last).provision, 0))
      + abs(greatest(z.cert - z.inc, 0) - greatest(-coalesce((z.last).balance, 0), 0))
  from z;
$function$
;
