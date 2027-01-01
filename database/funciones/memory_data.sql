-- =====================================================================
-- erp.memory_data · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0110_annual_report_notes 0137_errors_estimates_related 0146_seasonal_payroll 0160_refunds_and_locks   →   la vigente es la de 0160_refunds_and_locks
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.memory_data(p_company uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_fy  erp.fiscal_years;
  v_co  erp.companies;
  b     jsonb;
  pg    jsonb;
  mv    jsonb;
  v_dist jsonb;
  v_staff numeric;
  v_new jsonb;   -- 0137
  v_paid numeric; v_paid_days numeric; v_pend numeric; v_pend_days numeric;
begin
  if not erp.can_report(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then return null; end if;
  select * into v_co from erp.companies where id = p_company;
  select jsonb_object_agg(f.code, f.amount) into b from erp.financial_statement(p_company, p_year, 'balance') f;
  select jsonb_object_agg(f.code, f.amount) into pg from erp.financial_statement(p_company, p_year, 'pyg') f;
  select jsonb_object_agg(m.prefix, jsonb_build_object('opening', m.opening, 'debit', m.debit, 'credit', m.credit, 'closing', m.closing))
  into mv from erp.memory_moves(p_company, p_year, array[
    '20', '21', '22', '280', '281', '282', '29',              -- inmovilizado, amortización y deterioro
    '25', '26', '53', '54', '43', '44', '57',                 -- activos financieros
    '170', '171', '173', '174', '175', '176', '177', '178', '179', '520', '521', '523', '524', '525', '526', '527', '528', '529',
    '40', '41', '465',                                        -- pasivos financieros
    '100', '102', '103', '104', '110', '112', '113', '114', '115', '118', '119', '120', '121', '129', '557',
    '473', '4752', '474', '479', '630',                       -- situación fiscal
    '600', '601', '602', '61', '640', '641', '642', '643', '644', '649',
    '130', '131', '132', '746', '747']) m;

  -- Aplicación del resultado: la distribución aprobada al año siguiente (si ya se hizo)
  select coalesce(jsonb_agg(jsonb_build_object('account_no', x.account_no, 'name', x.name, 'amount', x.amount) order by x.account_no), '[]')
  into v_dist
  from (select g.account_no, g.name, sum(l.credit - l.debit) as amount
        from erp.equity_operations o
        join erp.journal_lines l on l.entry_id = any (o.entry_ids)
        join erp.gl_accounts g on g.id = l.gl_account_id
        where o.company_id = p_company and o.kind = 'distribution' and o.status <> 'cancelled'
          and o.op_date > v_fy.ending_date and o.op_date <= v_fy.ending_date + interval '1 year'
          and g.account_no not like '129%'
        group by g.account_no, g.name having sum(l.credit - l.debit) <> 0) x;

  -- Plantilla media: los días de alta de cada empleado (ficticio) en el ejercicio / los días del ejercicio
  select coalesce(round(sum(erp.activity_days(em.id, v_fy.starting_date, v_fy.ending_date))::numeric   -- v1.10.0: un fijo discontinuo, sus días de actividad
                        / (v_fy.ending_date - v_fy.starting_date + 1), 2), 0)
  into v_staff
  from erp.employees em where em.company_id = p_company and em.hire_date <= v_fy.ending_date
    and (em.end_date is null or em.end_date >= v_fy.starting_date);

  -- Periodo medio de pago a proveedores: pagos del ejercicio (días desde la factura) y facturas pendientes al cierre
  select coalesce(sum(a.amount), 0), coalesce(sum(a.amount * (p.payment_date - i.invoice_date)), 0)
  into v_paid, v_paid_days
  from erp.payment_applications a
  join erp.payments p on p.id = a.payment_id
  join erp.invoices i on i.id = a.invoice_id
  where a.company_id = p_company and i.invoice_type = 'purchase' and a.amount > 0 and a.unapplied_on is null and p.cancelled_on is null
    and p.payment_date between v_fy.starting_date and v_fy.ending_date
    and not exists (select 1 from erp.bills bl where bl.payment_id = p.id);
  select coalesce(sum(o.pending), 0), coalesce(sum(o.pending * (v_fy.ending_date - i.invoice_date)), 0)
  into v_pend, v_pend_days
  from erp.open_items(p_company, v_fy.ending_date) o join erp.invoices i on i.id = o.invoice_id
  where o.invoice_type = 'purchase' and o.pending > 0;

  -- 0137 · v0.98.0: hechos posteriores, partes vinculadas, comparativos reexpresados y cambios de estimación
  v_new := jsonb_build_object(
    'subsequent', coalesce((select jsonb_agg(jsonb_build_object('date', s.event_date, 'description', s.description, 'kind', s.kind, 'effect', s.estimated_effect,
        'notes', s.notes, 'partner', (select bp.name from erp.business_partners bp where bp.id = s.partner_id)) order by s.event_date, s.created_at)
      from erp.subsequent_events s where s.company_id = p_company and s.year = p_year and s.status = 'active'), '[]'),
    'formulated_on', (select f.formulated_on from erp.accounts_formulations f where f.company_id = p_company and f.year = p_year),
    'related', erp.related_party_summary(p_company, p_year),
    'restatements', coalesce((select jsonb_agg(jsonb_build_object('code', a.code, 'kind', a.kind, 'affected_year', a.affected_year, 'date', a.adjustment_date,
        'description', a.description, 'gross', a.gross, 'tax', a.tax, 'net', a.net, 'restate', a.restate_comparatives) order by a.code)
      from erp.prior_period_adjustments a where a.company_id = p_company and a.status = 'active' and a.adjustment_date between v_fy.starting_date and v_fy.ending_date), '[]'),
    'estimates', coalesce((select jsonb_agg(jsonb_build_object('asset', fa.name, 'date', c.effective_date, 'old_life_months', c.old_life_months, 'new_life_months', c.new_life_months,
        'old_residual', c.old_residual, 'new_residual', c.new_residual, 'old_monthly', c.old_monthly, 'new_monthly', c.new_monthly, 'reason', c.reason) order by c.effective_date, fa.code)
      from erp.asset_estimate_changes c join erp.fixed_assets fa on fa.id = c.asset_id
      where c.company_id = p_company and c.effective_date between v_fy.starting_date and v_fy.ending_date), '[]'));

  return v_new || jsonb_build_object(
    'company', jsonb_build_object('name', v_co.name, 'vat_no', v_co.vat_registration_no, 'legal_form', v_co.legal_form,
                                  'currency', v_co.currency_code, 'territory', v_co.tax_territory),
    'year', p_year, 'starting_date', v_fy.starting_date, 'ending_date', v_fy.ending_date, 'status', v_fy.status,
    'balance', b, 'pyg', pg, 'moves', mv, 'distribution', v_dist,
    'result', coalesce((pg->>'PD')::numeric, 0),
    'staff_avg', v_staff,
    'pmp', jsonb_build_object('paid', v_paid, 'paid_ratio', case when v_paid > 0 then round(v_paid_days / v_paid, 1) end,
                              'pending', v_pend, 'pending_ratio', case when v_pend > 0 then round(v_pend_days / v_pend, 1) end,
                              'days', case when v_paid + v_pend > 0 then round((v_paid_days + v_pend_days) / (v_paid + v_pend), 1) end));
end $function$
;
