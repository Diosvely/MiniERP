-- =====================================================================
-- 0152 · v1.15.1 · BORRAR UNA EMPRESA IMPORTADA GRANDE: «La consulta ha tardado demasiado»
-- ---------------------------------------------------------------------
-- erp.purge_company_step borraba 5.000 asientos por llamada, y en la última, todas las cuentas y terceros a la vez. Por cada
-- fila, la base de datos comprueba todas las tablas que podrían apuntarle: eran unas pocas en la v0.26.0 y hoy son unas 70.
-- Una empresa importada, con miles de asientos y de clientes, ya no cabía en el tope de tiempo de Supabase.
--   · ahora borra en trozos pequeños y para a los 2 segundos: la web vuelve a llamar hasta terminar, como siempre;
--   · los apuntes importados, los terceros y las cuentas también salen por partes. Mientras quede algo devuelve 1, no 0.
-- No cambia quién puede borrar ni qué se borra. No borra nada por sí sola: solo cambia la función.
-- Pruebas: fase 134. Se puede ejecutar dos veces.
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
  v_rows int;
  v_done int := 0;                                         -- asientos borrados en esta llamada
  v_stop timestamptz := statement_timestamp() + interval '2 seconds';   -- desde que la web hizo la llamada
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

  -- Asientos, de 250 en 250 (los más recientes primero) y cada uno con su pareja de anulación. Se para al llegar a p_batch o a
  -- los 2 segundos: cada asiento obliga a mirar unas 70 tablas que podrían apuntarle, y 5.000 de golpe no caben en el tope
  -- de tiempo de Supabase (v1.15.1).
  loop
    with b as (
      select id, reversal_of, reversed_by from erp.journal_entries
      where company_id = p_company
      order by posting_date desc, entry_no desc nulls first
      limit least(greatest(p_batch, 1) - v_done, 250)
    )
    select array_agg(distinct x) into v_ids
    from (select id from b
          union all select reversal_of from b where reversal_of is not null
          union all select reversed_by from b where reversed_by is not null) s(x);
    exit when v_ids is null;

    delete from erp.journal_lines   where entry_id = any (v_ids);
    delete from erp.journal_entries where id = any (v_ids);
    v_done := v_done + cardinality(v_ids);
    exit when v_done >= greatest(p_batch, 1) or clock_timestamp() > v_stop;
  end loop;

  select count(*)::int into v_left from erp.journal_entries where company_id = p_company;

  -- Sin asientos ya: lo importado, los terceros y las cuentas, también por partes. Devuelve 1 mientras quede algo.
  if v_left = 0 then
    v_left := 1;
    loop
      if v_done > 0 and clock_timestamp() > v_stop then exit; end if;   -- seguirá en la próxima llamada
      v_done := 1;

      delete from erp.import_lines where ctid = any (array(select ctid from erp.import_lines where company_id = p_company limit 10000));
      get diagnostics v_rows = row_count;
      continue when v_rows > 0;

      begin
        delete from erp.business_partners where id in (select id from erp.business_partners where company_id = p_company limit 250);
        get diagnostics v_rows = row_count;
        if v_rows = 0 then
          delete from erp.tax_setup            where company_id = p_company;   -- apuntan a cuentas
          delete from erp.tax_settlement_setup where company_id = p_company;
          delete from erp.withholding_setup    where company_id = p_company;
          delete from erp.gl_accounts where id in (select id from erp.gl_accounts where company_id = p_company limit 250);
          get diagnostics v_rows = row_count;
        end if;
      exception when foreign_key_violation then
        v_rows := 0;   -- un documento de los casos aún apunta a alguno: sale todo junto con la empresa, como hasta ahora
      end;
      continue when v_rows > 0;

      delete from erp.companies where id = p_company;   -- lo que queda, en cascada
      v_left := 0;
      exit;
    end loop;
  end if;

  perform set_config('erp.deleting_company', 'off', true);
  return v_left;
end $function$;

revoke execute on function erp.purge_company_step(uuid, integer) from public, anon, authenticated;
