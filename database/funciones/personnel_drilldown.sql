-- =====================================================================
-- erp.personnel_drilldown · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0116_payroll_agreement 0118_payroll_termination   →   la vigente es la de 0118_payroll_termination
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.personnel_drilldown(p_company uuid, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_year int := extract(year from p_to)::int;
  v_pyg numeric; v_accounts jsonb; v_acc_total numeric; v_entries jsonb; v_ent_total numeric; v_runs jsonb := '[]';
  r record; v_slips jsonb; v_slip_total numeric; v_centers jsonb; v_cent_total numeric; v_run_amount numeric;
begin
  if not erp.can_read(p_company) then raise exception 'Company not found'; end if;
  if p_from is null or p_to is null or p_from > p_to then raise exception 'Choose a valid period'; end if;
  if extract(year from p_from)::int <> v_year then raise exception 'The period must be within one fiscal year'; end if;

  -- 1. La partida 6 de la PyG (acumulada hasta «hasta» menos la acumulada hasta el día antes de «desde»)
  select -(coalesce((select amount from erp.fs_amounts(p_company, v_year, 'pyg', p_to) where code = 'P6'), 0)
         - case when p_from > make_date(v_year, 1, 1)
                then coalesce((select amount from erp.fs_amounts(p_company, v_year, 'pyg', p_from - 1) where code = 'P6'), 0) else 0 end)
    into v_pyg;

  -- 2. Sus cuentas (por cuenta de tres cifras), con el mismo cálculo
  with a as (
    select left(c.account_no, 3) as acc, -sum(c.amount) as amt from erp.fs_classified_at(p_company, v_year, 'pyg', array[p_to]) c
    where c.line_code = 'P6' group by 1
    union all
    select left(c.account_no, 3), sum(c.amount) from erp.fs_classified_at(p_company, v_year, 'pyg', array[p_from - 1]) c
    where c.line_code = 'P6' and p_from > make_date(v_year, 1, 1) group by 1
  ), g as (select acc, sum(amt) as amt from a group by acc having sum(amt) <> 0)
  select coalesce(jsonb_agg(jsonb_build_object('account', g.acc, 'name', pg.name, 'name_en', pg.name_en, 'amount', g.amt) order by g.acc), '[]'),
         coalesce(sum(g.amt), 0)
    into v_accounts, v_acc_total
  from g left join erp.coa_template pg on pg.account_no = g.acc;

  -- 3. Los asientos del periodo que mueven esas cuentas
  with l as (
    select j.id, j.entry_no, j.posting_date, j.description, fy.year, left(ga.account_no, 3) as acc, sum(jl.debit - jl.credit) as amt
    from erp.journal_entries j
    join erp.fiscal_years fy on fy.id = j.fiscal_year_id and fy.year = v_year
    join erp.journal_lines jl on jl.entry_id = j.id and jl.company_id = p_company
    join erp.gl_accounts ga on ga.id = jl.gl_account_id
    where j.company_id = p_company and j.posting_date between p_from and p_to
      and erp.counts_in_reports(j.status, j.id) and j.entry_type not in ('closing_pl', 'closing')
      and exists (select 1 from erp.fs_mapping fm where fm.statement = 'pyg' and ga.account_no like fm.prefix || '%'
                  and 'P6' in (fm.debit_line, fm.credit_line)
                  and not exists (select 1 from erp.fs_mapping f2 where f2.statement = 'pyg' and ga.account_no like f2.prefix || '%'
                                  and length(f2.prefix) > length(fm.prefix)))
    group by 1, 2, 3, 4, 5, 6
  ), e as (
    select l.id, l.entry_no, l.posting_date, l.description, l.year, sum(l.amt) as amt,
           jsonb_object_agg(l.acc, l.amt) as by_account
    from l group by 1, 2, 3, 4, 5
  )
  select coalesce(jsonb_agg(jsonb_build_object('entry_id', e.id, 'entry_no', e.entry_no, 'year', e.year, 'date', e.posting_date,
           'description', e.description, 'amount', e.amt, 'by_account', e.by_account,
           'run_id', (select pr.id from erp.payroll_runs pr where pr.entry_id = e.id),
           'cancels_run', (select pr.id from erp.payroll_runs pr where pr.cancel_entry_id = e.id))
           order by e.posting_date, e.entry_no), '[]'),
         coalesce(sum(e.amt), 0)
    into v_entries, v_ent_total
  from e;

  -- 4 a 6. Cada nómina contabilizada de esos asientos: sus empleados, sus conceptos y sus centros
  for r in select pr.*, (x->>'amount')::numeric as entry_amount
           from jsonb_array_elements(v_entries) x join erp.payroll_runs pr on pr.id = (x->>'run_id')::uuid order by pr.period loop
    select coalesce(jsonb_agg(jsonb_build_object('employee_id', s.employee_id, 'code', em.code, 'name', em.name,
             'contract_type', em.contract_type, 'agreement_group', em.agreement_group,
             'gross', s.salary + s.extra_accrual + s.indemnity, 'indemnity', s.indemnity, 'ss_employer', s.ss_employer, 'ss_employee', s.ss_employee, 'irpf', s.irpf, 'net', s.net,
             'cost', s.salary + s.extra_accrual + s.indemnity + s.ss_employer, 'cc_base', s.cc_base, 'cp_base', s.cp_base,
             'lines', coalesce((select jsonb_agg(jsonb_build_object('section', pl.section, 'concept', pl.concept, 'name', pl.name, 'name_en', pl.name_en,
                         'qty', pl.qty, 'price', pl.price, 'base', pl.base, 'pct', pl.pct, 'amount', pl.amount, 'tax', pl.tax, 'contributes', pl.contributes) order by pl.line_no)
                       from erp.payslip_lines pl where pl.run_id = s.run_id and pl.employee_id = s.employee_id), '[]'),
             'earnings_total', coalesce((select sum(pl.amount) from erp.payslip_lines pl where pl.run_id = s.run_id and pl.employee_id = s.employee_id
                                         and pl.section in ('earning', 'accrual', 'indemnity')), 0),
             'employer_total', coalesce((select sum(pl.amount) from erp.payslip_lines pl where pl.run_id = s.run_id and pl.employee_id = s.employee_id
                                         and pl.section = 'employer'), 0),
             'has_lines', exists (select 1 from erp.payslip_lines pl where pl.run_id = s.run_id and pl.employee_id = s.employee_id),
             'hours', coalesce((select jsonb_agg(jsonb_build_object('center_code', cc.code, 'center', cc.name, 'center_en', cc.name_en,
                         'normal_hours', ph.normal_hours, 'extra_hours', ph.extra_hours, 'overtime_kind', ph.overtime_kind,
                         'amount', (select sp.amount from erp.payroll_center_split(r.id) sp where sp.employee_id = s.employee_id and sp.center_id = cc.id))
                         order by cc.sort, cc.code)
                       from erp.payroll_hours ph join erp.cost_centers cc on cc.id = ph.center_id
                       where ph.employee_id = s.employee_id and ph.period = r.period), '[]'))
             order by em.code), '[]'),
           coalesce(sum(s.salary + s.extra_accrual + s.indemnity + s.ss_employer), 0)
      into v_slips, v_slip_total
    from erp.payslips s join erp.employees em on em.id = s.employee_id where s.run_id = r.id;
    select coalesce(jsonb_agg(jsonb_build_object('center_code', c.code, 'center', c.name, 'center_en', c.name_en, 'hours', c.hours, 'amount', c.amount)
             order by c.sort nulls last, c.code), '[]'), coalesce(sum(c.amount), 0)
      into v_centers, v_cent_total
    from (select sp.center_code as code, cc.name, cc.name_en, cc.sort, sum(sp.hours) as hours, sum(sp.amount) as amount
          from erp.payroll_center_split(r.id) sp left join erp.cost_centers cc on cc.id = sp.center_id
          group by 1, 2, 3, 4) c;
    v_run_amount := r.entry_amount;
    v_runs := v_runs || jsonb_build_object('run_id', r.id, 'period', r.period, 'status', r.status, 'entry_amount', v_run_amount,
      'kind', r.kind, 'termination', (select jsonb_build_object('id', t.id, 'date', t.termination_date, 'cause', t.cause) from erp.terminations t where t.run_id = r.id),
      'payslips', v_slips, 'total', v_slip_total, 'diff', v_run_amount - v_slip_total,
      'centers', v_centers, 'centers_total', v_cent_total, 'centers_diff', v_slip_total - v_cent_total);
  end loop;

  return jsonb_build_object('company_id', p_company, 'from', p_from, 'to', p_to,
    'pyg', jsonb_build_object('amount', v_pyg),
    'accounts', jsonb_build_object('items', v_accounts, 'total', v_acc_total, 'diff', v_pyg - v_acc_total),
    'entries', jsonb_build_object('items', v_entries, 'total', v_ent_total, 'diff', v_acc_total - v_ent_total),
    'runs', v_runs);
end $function$
;
