-- =====================================================================
-- erp.purge_company_step · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0072_temporary_companies 0103_treasury_accounts_transfers_advances 0105_bank_reconciliation 0106_bills_portfolio 0110_annual_report_notes 0111_process_costing 0137_errors_estimates_related 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.purge_company_step(p_company uuid, p_batch integer DEFAULT 5000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_ids  uuid[];
  v_left int;
begin
  perform set_config('erp.deleting_company', 'on', true);   -- solo dura esta transacción

  -- Documentos que apuntan a asientos (en la primera tanda; en las siguientes ya no hay nada)
  delete from erp.subsequent_events      where company_id = p_company;   -- v0.98.0
  delete from erp.prior_period_adjustments where company_id = p_company; -- v0.98.0 (lo imputado y el cambio de método, en cascada)
  delete from erp.related_party_operations where company_id = p_company; -- v0.98.0
  delete from erp.related_parties        where company_id = p_company;   -- v0.98.0
  delete from erp.cost_months            where company_id = p_company;   -- v0.72.0 (el parte y la valoración, en cascada)
  delete from erp.cost_centers           where company_id = p_company;   -- v0.72.0
  delete from erp.cost_products          where company_id = p_company;   -- v0.72.0
  delete from erp.grants                 where company_id = p_company;   -- v0.44.0 (sus movimientos, en cascada)
  delete from erp.loans                  where company_id = p_company;   -- v0.43.0 (su cuadro y sus movimientos, en cascada)
  delete from erp.equity_operations      where company_id = p_company;   -- v0.42.0
  delete from erp.corporate_tax_returns  where company_id = p_company;   -- v0.41.0 (sus ajustes, en cascada)
  delete from erp.payroll_runs           where company_id = p_company;   -- v0.38.0 (las nóminas de cada empleado, en cascada)
  delete from erp.employees              where company_id = p_company;   -- v0.38.0
  delete from erp.inventory_counts       where company_id = p_company;   -- v0.37.0 (sus líneas, en cascada)
  delete from erp.provision_movements    where company_id = p_company;   -- v0.37.0
  delete from erp.provisions             where company_id = p_company;   -- v0.37.0
  delete from erp.receivable_writeoffs   where company_id = p_company;   -- v0.36.0 (antes que los pagos)
  delete from erp.receivable_impairments where company_id = p_company;   -- v0.36.0
  delete from erp.accruals               where company_id = p_company;   -- v0.36.0
  delete from erp.asset_depreciations where company_id = p_company;
  delete from erp.fixed_assets    where company_id = p_company;
  delete from erp.bank_statements where company_id = p_company;   -- 0105 (sus líneas y parejas, en cascada; apuntan a apuntes)
  delete from erp.cash_transfers  where company_id = p_company;   -- v0.62.0 (apuntan a asientos)
  delete from erp.memory_notes    where company_id = p_company;   -- 0110
  delete from erp.bills           where company_id = p_company;   -- 0106 (sus pasos, en cascada; antes que los pagos)
  delete from erp.bill_remittances where company_id = p_company;  -- 0106
  delete from erp.payments        where company_id = p_company;   -- sus aplicaciones, en cascada
  delete from erp.year_closings   where company_id = p_company;
  delete from erp.pro_rata        where company_id = p_company;
  delete from erp.tax_settlements where company_id = p_company;
  delete from erp.invoice_lines   where company_id = p_company;   -- v1.7.0: antes que las facturas, porque la que descuenta un anticipo apunta a otra
  delete from erp.invoices        where company_id = p_company;   -- sus líneas, en cascada

  -- Tanda de asientos (los más recientes primero) + su pareja de anulación
  with b as (
    select id, reversal_of, reversed_by from erp.journal_entries
    where company_id = p_company
    order by posting_date desc, entry_no desc nulls first
    limit greatest(p_batch, 1)
  )
  select array_agg(distinct x) into v_ids
  from (select id from b
        union all select reversal_of from b where reversal_of is not null
        union all select reversed_by from b where reversed_by is not null) s(x);

  if v_ids is not null then
    delete from erp.journal_lines   where entry_id = any (v_ids);
    delete from erp.journal_entries where id = any (v_ids);
  end if;

  select count(*)::int into v_left from erp.journal_entries where company_id = p_company;
  if v_left = 0 then
    delete from erp.import_lines where company_id = p_company;
    delete from erp.companies    where id = p_company;
  end if;

  perform set_config('erp.deleting_company', 'off', true);
  return v_left;
end $function$
;
