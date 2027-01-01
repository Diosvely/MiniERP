-- =====================================================================
-- erp.management_close · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0126_forecast_accuracy 0158_operation_date   →   la vigente es la de 0158_operation_date
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.management_close(p_company uuid, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_start date; v_end date; v_year int; v_month int; v_state text;
  v_products jsonb; v_lines jsonb := '[]'; s numeric; v numeric; sv numeric; v_boxes numeric;
  v_pay_monthly numeric; v_pay_term numeric; v_extra numeric; v_payroll numeric; v_fixed numeric; v_margin numeric;
  cm erp.cost_months; v_costing jsonb;
begin
  if p_company is null or not erp.can_report(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_month is null then raise exception 'The month is required'; end if;
  v_start := date_trunc('month', p_month)::date;
  v_end := (v_start + interval '1 month - 1 day')::date;
  v_year := extract(year from v_start)::int; v_month := extract(month from v_start)::int;
  v_state := erp.forecast_month_state(p_company, v_start);

  -- Las ventas del mes por producto, a coste variable estándar (como la previsión)
  with prod as (
    select p.id, p.code, p.name, p.name_en, p.sort,
           coalesce((select round(sum(l.amount), 4) from erp.cost_variable_lines(p_company, v_year) l where l.product_id = p.id), 0) as vc
    from erp.cost_products p where p.company_id = p_company),
  inv as (
    select il.product_id, sum(il.sign * coalesce(il.quantity, 0) * case when i.document_kind = 'credit_memo' then -1 else 1 end) as boxes,
           sum(il.sign * il.amount * case when i.document_kind = 'credit_memo' then -1 else 1 end) as amount
    from erp.invoice_lines il join erp.invoices i on i.id = il.invoice_id
    where il.company_id = p_company and il.product_id is not null and i.invoice_type = 'sale'
      and coalesce(i.operation_date, i.invoice_date) between v_start and v_end
    group by il.product_id)
  select jsonb_agg(jsonb_build_object('product', prod.code, 'name', prod.name, 'name_en', prod.name_en, 'boxes', inv.boxes,
           'sales', inv.amount, 'variable_cost', prod.vc, 'variable', round(inv.boxes * prod.vc, 2)) order by prod.sort, prod.code)
  into v_products
  from prod join inv on inv.product_id = prod.id
  where inv.boxes <> 0 or inv.amount <> 0;
  v_products := coalesce(v_products, '[]');
  select coalesce(sum((x->>'sales')::numeric), 0), coalesce(sum((x->>'variable')::numeric), 0), coalesce(sum((x->>'boxes')::numeric), 0)
  into s, v, v_boxes from jsonb_array_elements(v_products) x;

  select coalesce(sum(jl.debit - jl.credit), 0) into sv
  from erp.journal_lines jl join erp.journal_entries je on je.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  where je.company_id = p_company and je.posting_date between v_start and v_end and g.account_no like '62%'
    and erp.expense_behaviour_of(p_company, 'admin', g.account_no) = 'variable';

  -- Extraordinarios: lo que los finiquitos del mes añaden a un mes normal (vacaciones, su Seguridad Social, indemnización)
  select coalesce(jsonb_agg(jsonb_build_object('section', 'extraordinary', 'concept', z.concept || ' · ' || z.name,
           'account', z.account, 'amount', z.amount, 'source', 'termination', 'employee', z.name, 'date', z.d) order by z.d, z.name, z.o), '[]')
  into v_lines
  from (select t.termination_date as d, t.detail->>'name' as name, k.o, k.concept, k.account,
               coalesce((select sum((l->>'amount')::numeric) from jsonb_array_elements(t.detail->'lines') l
                         where (k.o = 1 and l->>'concept' = 'holidays')
                            or (k.o = 2 and l->>'section' = 'employer' and l->>'concept' like 'comp\_%')
                            or (k.o = 3 and l->>'section' = 'indemnity')), 0) as amount
        from erp.terminations t
        cross join (values (1, 'Vacaciones no disfrutadas', '640'), (2, 'Seguridad Social de las vacaciones', '642'),
                           (3, 'Indemnización', '641')) k(o, concept, account)
        where t.company_id = p_company and t.status = 'posted' and t.termination_date between v_start and v_end) z
  where z.amount <> 0;
  select coalesce(sum((l->>'amount')::numeric), 0) into v_extra from jsonb_array_elements(v_lines) l;

  -- La nómina contabilizada del mes: la mensual + los finiquitos del mes, sin lo extraordinario (que va aparte)
  select coalesce(sum(ps.employer_cost), 0) into v_pay_monthly
  from erp.payslips ps join erp.payroll_runs r on r.id = ps.run_id
  where r.company_id = p_company and r.period = v_end and r.kind = 'monthly' and r.status = 'posted';
  select coalesce(sum(ps.employer_cost), 0) into v_pay_term
  from erp.payslips ps join erp.payroll_runs r on r.id = ps.run_id
  where r.company_id = p_company and r.period = v_end and r.kind = 'termination' and r.status = 'posted';
  v_payroll := v_pay_monthly + v_pay_term - v_extra;

  -- Los fijos reales: la nómina contabilizada, la amortización del cuadro y los contratos fijos del mes
  with f as (
    select 'Nómina del mes (contabilizada)' as concept, '64' as account, 'payroll' as source, v_payroll as amount, 1 as o
    union all
    select 'Amortización · ' || d.name, d.account, 'assets', d.amount, 2 from erp.forecast_depreciation(p_company, v_start) d
    union all
    select c.concept, c.account, 'contracts', c.amount, 3 from erp.fixed_contracts c
    where c.company_id = p_company and c.start_date <= v_end and (c.end_date is null or c.end_date >= v_start))
  select coalesce(jsonb_agg(jsonb_build_object('section', 'fixed', 'concept', f.concept, 'account', f.account, 'amount', f.amount,
           'source', f.source) order by f.o, f.account, f.concept), '[]') || v_lines,
         coalesce(sum(f.amount), 0)
  into v_lines, v_fixed
  from f where f.amount <> 0;

  -- Las desviaciones de coste del mes (aparte: no se estimaron). Si el mes no tiene cálculo de costes, se dice.
  select * into cm from erp.cost_months where company_id = p_company and year = v_year and month = v_month;
  if found then
    v_costing := (erp.cost_margin(cm.id)->'management') || jsonb_build_object('has_costing', true, 'status', cm.status);
  else
    v_costing := jsonb_build_object('has_costing', false);
  end if;

  v_margin := s - v - sv;
  return jsonb_build_object(
    'company_id', p_company, 'year', v_year, 'month', v_month, 'state', v_state, 'closed', v_state = 'closed',
    'products', v_products, 'lines', v_lines,
    'payroll', jsonb_build_object('monthly', v_pay_monthly, 'termination', v_pay_term, 'extraordinary', v_extra, 'total', v_payroll,
                                  'posted', exists (select 1 from erp.payroll_runs r
                                    where r.company_id = p_company and r.period = v_end and r.kind = 'monthly' and r.status = 'posted')),
    'rows', jsonb_build_object('sales', s, 'variable', v, 'selling_variable', sv, 'margin', v_margin, 'fixed', v_fixed,
                               'extraordinary', v_extra, 'result', v_margin - v_fixed - v_extra),
    'boxes', v_boxes,
    'costing', v_costing);
end $function$
;
