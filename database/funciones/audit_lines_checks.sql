-- =====================================================================
-- erp.audit_lines_checks · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0079_checks_relevant_lines 0103_treasury_accounts_transfers_advances 0133_online_store_case 0134_construction_case 0135_advisory_case 0137_errors_estimates_related 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.audit_lines_checks(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date)
 RETURNS SETOF erp.audit_line
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 20000
 SET search_path TO 'erp', 'public'
AS $function$
  with docs as (
    select i.entry_id as k, 1 as p, 'invoice' as s from erp.invoices i where i.company_id = p_company
    union all select s.entry_id, 2, 'settlement' from erp.tax_settlements s where s.company_id = p_company
    union all select p.entry_id, 3, 'pro_rata' from erp.pro_rata p where p.company_id = p_company
    -- v0.36.0: periodificaciones y deterioros (antes que los cobros: la insolvencia firme también lo es)
    union all select x, 4, 'accrual' from erp.accruals ac, unnest(array[ac.entry_id, ac.reversal_entry_id]) x where ac.company_id = p_company
    union all select x, 5, 'impairment' from erp.receivable_impairments ri, unnest(array[ri.entry_id, ri.end_entry_id]) x where ri.company_id = p_company
    union all select w.entry_id, 5, 'impairment' from erp.receivable_writeoffs w where w.company_id = p_company
    -- v0.37.0: provisiones · v0.36.0: existencias
    union all select pm.entry_id, 6, 'provision' from erp.provision_movements pm where pm.company_id = p_company
    union all select ic.entry_id, 7, 'inventory' from erp.inventory_counts ic where ic.company_id = p_company
    -- 0133 · v0.94.0: el recuento del comercio, la mercancía devuelta, las devoluciones esperadas y las liquidaciones de intermediarios
    union all select x, 7, 'inventory' from erp.goods_counts gc, unnest(array[gc.entry_id, gc.undo_entry_id]) x where gc.company_id = p_company
    union all select sr.stock_entry_id, 7, 'inventory' from erp.sales_returns sr where sr.company_id = p_company
    union all select x, 6, 'provision' from erp.return_months rm, unnest(rm.entry_ids) x where rm.company_id = p_company
    -- 0134 · v0.95.0: el grado de avance de los contratos y las retenciones de garantía
    union all select x, 4, 'accrual' from erp.contract_months cm, unnest(cm.entry_ids) x where cm.company_id = p_company
    union all select rv.entry_id, 13, 'payment' from erp.retention_moves rv where rv.company_id = p_company
    -- 0137 · v0.98.0: errores y cambios de criterio (con lo que se imputa después) y hechos posteriores
    union all select pa.entry_id, 4, 'accrual' from erp.prior_period_adjustments pa where pa.company_id = p_company and pa.entry_id is not null
    union all select pr2.entry_id, 4, 'accrual' from (select distinct x.entry_id from erp.prior_period_releases x where x.company_id = p_company) pr2
    union all select x, 4, 'accrual' from erp.subsequent_events se, unnest(se.entry_ids) x where se.company_id = p_company and cardinality(se.impairment_ids) = 0
    -- 0135 · v0.96.0: el trabajo en curso por horas y los suplidos
    union all select x, 4, 'accrual' from erp.job_months jm, unnest(jm.entry_ids) x where jm.company_id = p_company
    union all select ol.entry_id, 13, 'payment' from erp.outlays ol where ol.company_id = p_company
    union all select sl.entry_id, 13, 'payment' from erp.settlements sl where sl.company_id = p_company
    -- v0.41.0: Impuesto sobre Sociedades · v0.42.0: operaciones societarias
    union all select x, 8, 'corporate_tax' from erp.corporate_tax_returns ct, unnest(array[ct.current_entry_id, ct.deferred_entry_id]) x where ct.company_id = p_company
    union all select x, 9, 'equity' from erp.equity_operations eo, unnest(eo.entry_ids) x where eo.company_id = p_company
    -- v0.43.0: préstamos y arrendamiento financiero · v0.44.0: subvenciones
    union all select le.entry_id, 10, 'financing' from erp.loan_events le where le.company_id = p_company
    union all select ge.entry_id, 11, 'grant' from erp.grant_events ge where ge.company_id = p_company
    -- v0.38.0: nóminas y sus pagos
    union all select x, 12, 'payroll' from erp.payroll_runs pr, unnest(array[pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id]) x where pr.company_id = p_company
    union all select x, 13, 'payment' from erp.payments py, unnest(array[py.entry_id, py.cancel_entry_id]) x where py.cancelled_on is null and py.company_id = p_company and not py.linked
    union all select d.entry_id, 14, 'asset' from erp.asset_depreciations d where d.company_id = p_company
    union all select fa.disposal_entry_id, 14, 'asset' from erp.fixed_assets fa where fa.company_id = p_company
    union all select ae.entry_id, 14, 'asset' from erp.asset_events ae where ae.company_id = p_company
    -- 0166: los cierres y módulos que entry_is_manual ya conocía y aquí salían como asientos a mano
    union all select sm.entry_id, 7, 'inventory' from erp.stock_months sm where sm.company_id = p_company
    union all select x, 7, 'inventory' from erp.cost_months cm, unnest(array[cm.close_entry_id, cm.wip_entry_id]) x where cm.company_id = p_company
    union all select om.entry_id, 7, 'inventory' from erp.order_months om where om.company_id = p_company
    union all select ic2.entry_id, 7, 'inventory' from erp.internal_consumptions ic2 where ic2.company_id = p_company
    union all select x, 14, 'asset' from erp.asset_operations ao, unnest(ao.entry_ids) x where ao.company_id = p_company
    union all select fx.entry_id, 4, 'accrual' from erp.invoice_fx_revaluations fx where fx.company_id = p_company
    union all select x, 4, 'accrual' from erp.stay_accruals sa, unnest(array[sa.entry_id, sa.reversal_entry_id]) x where sa.company_id = p_company
    union all select x, 13, 'payment' from erp.stays st, unnest(array[st.deposit_entry_id, st.no_show_entry_id, st.cancel_entry_id]) x where st.company_id = p_company
    union all select x, 13, 'payment' from erp.daily_closes dc, unnest(dc.entry_ids) x where dc.company_id = p_company
    union all select be.entry_id, 13, 'payment' from erp.bill_events be where be.company_id = p_company
    union all select br.entry_id, 13, 'payment' from erp.bill_remittances br where br.company_id = p_company
  ), src as (
    select d.k, (array_agg(d.s order by d.p))[1] as s from docs d where d.k is not null group by d.k
  )
, ents as (
    -- los asientos del ejercicio (por su índice), con su origen
    select e.id, e.entry_no, e.posting_date, coalesce(e.reversal_of, e.id) as k,
           coalesce(src.s, case when (case when e.reversal_of is null then e.import_batch_id
                                           else (select o.import_batch_id from erp.journal_entries o where o.id = e.reversal_of) end)
                                     is not null then 'import' else 'manual' end) as source
    from (select e.* from erp.journal_entries e
          where e.fiscal_year_id = (select fy.id from erp.fiscal_years fy where fy.company_id = p_company and fy.year = p_year)
            and e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal'
            and (p_to_date is null or e.posting_date <= p_to_date) and erp.can_report(p_company)
          offset 0) e
    left join src on src.k = coalesce(e.reversal_of, e.id)
  ), lines as (
    select l.id, l.entry_id, l.gl_account_id, l.debit, l.credit, l.tax_code
    from erp.journal_lines l
    where l.company_id = p_company
      and l.gl_account_id in (select g.id from erp.gl_accounts g where g.company_id = p_company and g.account_no like '47%')
    union
    select l.id, l.entry_id, l.gl_account_id, l.debit, l.credit, l.tax_code
    from erp.journal_lines l
    where l.company_id = p_company and l.tax_code is not null
    union
    select l.id, l.entry_id, l.gl_account_id, l.debit, l.credit, l.tax_code
    from ents e cross join lateral (select jl.* from erp.journal_lines jl where jl.entry_id = e.id offset 0) l
    where e.source = 'manual'
  )
  select e.id, e.entry_no, e.posting_date, e.k, e.source, g.account_no, g.name, l.debit, l.credit, l.tax_code
  from lines l
  join ents e on e.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id;
$function$
;
