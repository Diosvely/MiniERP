-- =====================================================================
-- erp.entry_is_manual · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0036_controlled_accounts 0041_fixed_assets 0043_year_end_adjustments 0045_provisions 0046_asset_impairment 0047_inventory_closing 0049_payroll 0058_corporate_tax_posting 0060_equity_operations 0062_loans 0064_grants 0106_bills_portfolio 0111_process_costing 0112_process_costing_wip 0120_stock_kardex 0121_job_order_costing 0129_fixed_assets_leasing 0130_foreign_currency 0131_retail_case 0132_hotel_case 0133_online_store_case 0134_construction_case 0135_advisory_case 0137_errors_estimates_related 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.entry_is_manual(p_entry uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select e.entry_type = 'normal' and e.reversal_of is null and e.reversed_by is null and e.import_batch_id is null
     and not exists (select 1 from erp.invoices i where i.entry_id = e.id)
     and not exists (select 1 from erp.tax_settlements s where s.entry_id = e.id)
     and not exists (select 1 from erp.pro_rata p where p.entry_id = e.id)
     and not exists (select 1 from erp.year_closings c where e.id in (c.closing_pl_entry_id, c.closing_entry_id, c.opening_entry_id))
     and not exists (select 1 from erp.payments py where py.entry_id = e.id and not py.linked)
     and not exists (select 1 from erp.asset_depreciations d where d.entry_id = e.id)
     and not exists (select 1 from erp.fixed_assets fa where fa.disposal_entry_id = e.id)
     and not exists (select 1 from erp.asset_events ae where ae.entry_id = e.id)   -- v0.37.0
     -- v0.36.0: periodificaciones y deterioros
     and not exists (select 1 from erp.accruals ac where e.id in (ac.entry_id, ac.reversal_entry_id))
     and not exists (select 1 from erp.receivable_impairments ri where e.id in (ri.entry_id, ri.end_entry_id))
     -- v0.37.0: provisiones
     and not exists (select 1 from erp.provision_movements pm where pm.entry_id = e.id)
     and not exists (select 1 from erp.inventory_counts ic where ic.entry_id = e.id)   -- v0.37.0: inventario
     and not exists (select 1 from erp.payroll_runs pr where e.id in (pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id))   -- v0.38.0
     and not exists (select 1 from erp.corporate_tax_returns ct where e.id in (ct.current_entry_id, ct.deferred_entry_id))   -- v0.41.0
     and not exists (select 1 from erp.equity_operations eo where e.id = any (eo.entry_ids))   -- v0.42.0
     and not exists (select 1 from erp.loan_events le where le.entry_id = e.id)   -- v0.43.0
     and not exists (select 1 from erp.grant_events ge where ge.entry_id = e.id)   -- v0.44.0
     and not exists (select 1 from erp.bill_events be where be.entry_id = e.id)     -- v0.64.0: efectos
     and not exists (select 1 from erp.bill_remittances br where br.entry_id = e.id)
     and not exists (select 1 from erp.cost_months cm where e.id in (cm.close_entry_id, cm.wip_entry_id))   -- v0.72.0 y v0.73.0: costes
     and not exists (select 1 from erp.stock_months sm where sm.entry_id = e.id)   -- v0.81.0: cierre de almacén
     and not exists (select 1 from erp.order_months om where om.entry_id = e.id)   -- v0.82.0: cierre de pedidos
     and not exists (select 1 from erp.asset_operations ao where e.id = any (ao.entry_ids))   -- v0.90.0: permuta y compra de un negocio
     and not exists (select 1 from erp.invoice_fx_revaluations fx where fx.entry_id = e.id)   -- v0.91.0: diferencias de cambio del cierre
     and not exists (select 1 from erp.goods_counts gc where e.id in (gc.entry_id, gc.undo_entry_id))   -- v0.92.0: recuento mensual del comercio
     and not exists (select 1 from erp.stays st where e.id in (st.deposit_entry_id, st.no_show_entry_id, st.cancel_entry_id))   -- v0.93.0: depósitos y no-shows; v1.7.0: anulaciones
     and not exists (select 1 from erp.daily_closes dc where e.id = any (dc.entry_ids))   -- v1.7.0: corrección de la caja al cerrar el día
     and not exists (select 1 from erp.stay_accruals sa where e.id in (sa.entry_id, sa.reversal_entry_id))   -- v0.93.0: devengo de noches
     and not exists (select 1 from erp.internal_consumptions ic2 where ic2.entry_id = e.id)   -- v0.93.0: consumo interno de cocina
     and not exists (select 1 from erp.settlements sl where sl.entry_id = e.id)   -- v0.94.0: liquidaciones de intermediarios
     and not exists (select 1 from erp.sales_returns sr where e.id in (sr.entry_id, sr.stock_entry_id))   -- v0.94.0: devoluciones
     and not exists (select 1 from erp.return_months rm where e.id = any (rm.entry_ids))   -- v0.94.0: devoluciones esperadas
     and not exists (select 1 from erp.contract_months cm2 where e.id = any (cm2.entry_ids))   -- v0.95.0: grado de avance de los contratos
     and not exists (select 1 from erp.retention_moves rmv where rmv.entry_id = e.id)   -- v0.95.0: retenciones de garantía
     and not exists (select 1 from erp.job_months jm where e.id = any (jm.entry_ids))   -- v0.96.0: trabajo en curso por horas
     and not exists (select 1 from erp.outlays ol where ol.entry_id = e.id)   -- v0.96.0: suplidos
     and not exists (select 1 from erp.prior_period_adjustments pa where pa.entry_id = e.id)   -- v0.98.0: errores y cambios de criterio
     and not exists (select 1 from erp.prior_period_releases pr2 where pr2.entry_id = e.id)
     and not exists (select 1 from erp.subsequent_events se where e.id = any (se.entry_ids))   -- v0.98.0: hechos posteriores
  from erp.journal_entries e where e.id = p_entry;
$function$
;
