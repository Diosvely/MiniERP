-- =====================================================================
-- 0102 · v0.61.2 · Auditoría a la vista y el cuadre con Power BI (ADR 0068)
-- ---------------------------------------------------------------------
-- Aprobado por Diosvely (02-12-2026; diseño en el proyecto, diseno-v0.61.2.md, F1 a F4). No cambia ningún asiento ni
-- ninguna cifra de los informes.
--   CUADRE CON POWER BI (M-01) · dos vistas nuevas en `bi`, como las demás: solo empresas demo y solo lectura para
--           powerbi_reader.
--             bi.control_tablero: las cifras del «Resumen de dirección» (ventas, resultado, efectivo, fondo de maniobra,
--               liquidez, prueba ácida, endeudamiento, márgenes…) a cada fin de mes, de erp.dash_metric_values;
--             bi.control_saldos_reves: las subcuentas con saldo al revés a cada fin de mes, de erp.balance_anomalies.
--           bi.control_estados ya traía el Balance y la PyG por fin de mes, pero los ratios solo al cierre.
--   SALDOS AL REVÉS · el tablero gana el bloque «¿Me puedo fiar?» (trust, de la 0101) con la alarma de la prueba ácida.
--   AF-44 · la ayuda de la variación de existencias: 610 a 612 (mercaderías, materias primas y otros
--           aprovisionamientos).
--   AF-46 · erp.tax_settlement_calc devuelve también la diferencia del devengado y la del deducible con el libro
--           registro, por separado: dos desvíos opuestos dejaban el neto a cero y no avisaban. El neto
--           (`difference`) sigue igual, y con él post_tax_settlement y lo ya liquidado.
-- Pruebas: fase 86 (las vistas de control y el tablero) y fase 7 (la regresión de AF-46).
-- Se puede ejecutar dos veces.
-- =====================================================================

-- ---------- Cuadre con Power BI: las cifras del Resumen de dirección a cada fin de mes ----------
create or replace function bi.f_control_tablero()
returns table (empresa_id uuid, ejercicio int, fecha date, codigo text, valor numeric)
language sql stable security definer set search_path = erp, public as $$
  with fy as (
    select fy.company_id, fy.year, fy.starting_date, fy.ending_date
    from erp.fiscal_years fy where fy.company_id in (select bi.demo_companies())
  ), meses as (
    select fy.company_id, fy.year,
           array_agg(least((date_trunc('month', m) + interval '1 month - 1 day')::date, fy.ending_date) order by m) as fines
    from fy, generate_series(date_trunc('month', fy.starting_date), fy.ending_date, interval '1 month') m
    group by fy.company_id, fy.year
  )
  select m.company_id, m.year, v.at, k.key, (k.value #>> '{}')::numeric
  from meses m
  cross join lateral erp.dash_metric_values(m.company_id, m.year, m.fines) v
  cross join lateral jsonb_each(v.v) k
  where jsonb_typeof(k.value) = 'number';
$$;
create or replace view bi.control_tablero as select * from bi.f_control_tablero();

-- ---------- Cuadre con Power BI: los saldos al revés a cada fin de mes ----------
create or replace function bi.f_control_saldos_reves()
returns table (empresa_id uuid, ejercicio int, fecha date, subcuenta text, nombre text, saldo numeric, deberia_ser text, gravedad text)
language sql stable security definer set search_path = erp, public as $$
  with fy as (
    select fy.company_id, fy.year, fy.starting_date, fy.ending_date
    from erp.fiscal_years fy where fy.company_id in (select bi.demo_companies())
  ), meses as (
    select fy.company_id, fy.year, least((date_trunc('month', m) + interval '1 month - 1 day')::date, fy.ending_date) as fin_mes
    from fy, generate_series(date_trunc('month', fy.starting_date), fy.ending_date, interval '1 month') m
  )
  select m.company_id, m.year, m.fin_mes, a.account_no, a.name, a.balance, a.expected, a.severity
  from meses m
  cross join lateral erp.balance_anomalies(m.company_id, m.year, null, m.fin_mes, false) a;
$$;
create or replace view bi.control_saldos_reves as select * from bi.f_control_saldos_reves();

comment on view bi.control_tablero is 'What the management summary shows (figures and ratios) at each month end: to check Power BI (v0.61.2).';
comment on view bi.control_saldos_reves is 'Accounts with a balance against their nature at each month end, as the ERP shows them (v0.61.2).';

revoke all on bi.control_tablero, bi.control_saldos_reves from public, anon, authenticated;
revoke all on function bi.f_control_tablero(), bi.f_control_saldos_reves() from public, anon, authenticated;
grant select on bi.control_tablero, bi.control_saldos_reves to powerbi_reader;
grant execute on function bi.f_control_tablero(), bi.f_control_saldos_reves() to powerbi_reader;

-- ---------- Saldos al revés: «¿Me puedo fiar?» al lado de la tabla ----------
insert into erp.dash_widgets (dashboard, sort, kind, size, mode, label, label_en, help, help_en, metrics) values
 ('saldos_reves', 20, 'trust', 'half', 'end', 'La alarma que se ve en los ratios', 'The alarm in the ratios',
  'La prueba ácida resta las existencias a la liquidez: nunca debería ser mayor. Si lo es, las existencias son negativas.',
  'The quick ratio takes inventories away from the current ratio: it should never be higher. If it is, inventories are negative.',
  array['CR', 'QR', 'INV'])
on conflict (dashboard, sort) do update set kind = excluded.kind, size = excluded.size, mode = excluded.mode,
  label = excluded.label, label_en = excluded.label_en, help = excluded.help, help_en = excluded.help_en, metrics = excluded.metrics;

update erp.dashboards set
  description = 'Cada subcuenta con el saldo contrario a su naturaleza, en una tabla (primero los errores) o en tarjetas: si es imposible o hay que revisarla, dónde la pone el Balance y qué preguntaría un auditor. El ERP no compensa: avisa.',
  description_en = 'Each account with a balance against its nature, in a table (errors first) or as cards: whether it is impossible or needs review, where the balance sheet puts it and what an auditor would ask. The ERP does not offset: it warns.'
where code = 'saldos_reves';

-- ---------- AF-44 · la variación de existencias: 610 a 612 ----------
update erp.dash_metrics set
  help = 'Variación de existencias de mercaderías, materias primas y otros aprovisionamientos (610 a 612). Positiva: las existencias bajan y es gasto. La partida 4 suma además el deterioro de existencias (6931-6933 y 7931-7933).',
  help_en = 'Change in inventories of goods, raw materials and other supplies (610 to 612). Positive: inventories go down and it is an expense. Line 4 also includes inventory impairment (6931-6933 and 7931-7933).'
where code = 'INVVAR';

-- ---------- AF-46 · la liquidación con la diferencia de cada lado ----------
CREATE OR REPLACE FUNCTION erp.tax_settlement_calc(p_company uuid, p_tax_type text, p_year integer, p_quarter integer, p_refund boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_start    date := erp.quarter_start(p_year, p_quarter);
  v_end      date := erp.quarter_end(p_year, p_quarter);
  v_set      erp.tax_settlement_setup;
  v_out      numeric;
  v_in       numeric;
  v_reg_out  numeric;
  v_reg_in   numeric;
  v_carry    numeric;
  v_applied  numeric := 0;
  v_result   numeric;
  v_final    numeric;
  v_outcome  text;
  v_boxes    jsonb;
  v_lines    jsonb;
  v_done     erp.tax_settlements;
begin
  if p_quarter not between 1 and 4 then
    raise exception 'Invalid quarter: %', p_quarter;
  end if;
  select * into v_set from erp.tax_settlement_setup where company_id = p_company and tax_type = p_tax_type;
  if not found then
    raise exception '% is not set up for this company (Taxes tab)', p_tax_type;
  end if;
  select * into v_done from erp.tax_settlements
  where company_id = p_company and tax_type = p_tax_type and year = p_year and quarter = p_quarter and status = 'posted';

  -- 1) Movimiento del trimestre en las cuentas de impuesto (lo que dice la CONTABILIDAD)
  -- v0.55.0 (0082): la lista de cuentas de impuesto, en erp.tax_accounts (la usa también el tablero de Impuestos)
  with acc as (
    select a.id, a.side from erp.tax_accounts(p_company, p_tax_type) a
  ), mov as (
    select acc.id, acc.side, g.account_no, g.name,
           coalesce(sum(l.debit - l.credit), 0) as balance   -- saldo deudor (+) / acreedor (−) del trimestre
    from acc
    join erp.gl_accounts g on g.id = acc.id
    left join erp.journal_lines l on l.gl_account_id = acc.id
      and exists (select 1 from erp.journal_entries e where e.id = l.entry_id and e.status = 'posted'
                  and e.posting_date between v_start and v_end and not erp.is_settlement_entry(e.id))
    group by acc.id, acc.side, g.account_no, g.name
  )
  select coalesce(sum(-balance) filter (where side = 'output'), 0),
         coalesce(sum(balance)  filter (where side = 'input'), 0),
         coalesce(jsonb_agg(jsonb_build_object('account_no', account_no, 'account_name', name,
                    -- se salda: un saldo deudor se cierra al Haber y uno acreedor al Debe
                    'debit', case when balance < 0 then -balance else 0 end,
                    'credit', case when balance > 0 then balance else 0 end) order by account_no)
                  filter (where balance <> 0), '[]'::jsonb)
    into v_out, v_in, v_lines
  from mov;

  -- 2) Casillas del borrador por tipo, desde el LIBRO REGISTRO de facturas
  select coalesce(jsonb_agg(jsonb_build_object('side', b.side, 'kind', b.kind, 'tax_code', b.tax_code, 'rate_pct', b.rate_pct,
                    'tax_base', b.base, 'tax_amount', b.amount) order by b.side desc, b.kind desc, b.rate_pct desc), '[]'::jsonb),
         coalesce(sum(b.amount) filter (where b.side = 'output'), 0),
         coalesce(sum(b.amount) filter (where b.side = 'input'), 0)
    into v_boxes, v_reg_out, v_reg_in
  from (
    select x.side, x.kind, x.tax_code, x.rate_pct, sum(x.base) as base, sum(x.amount) as amount
    from (
      -- cuota de cada factura: emitidas → devengada · recibidas → deducible (si lo es)
      --   (en compras, solo la parte deducible: prorrata; lo no deducible del recargo de equivalencia no cuenta)
      select case r.invoice_type when 'sale' then 'output' else 'input' end as side, 'tax' as kind,
             r.tax_code, r.rate_pct, r.tax_base as base,
             case r.invoice_type when 'sale' then r.tax_amount else r.deductible_amount end as amount
      from erp.v_invoice_register r
      where r.company_id = p_company and r.tax_type = p_tax_type and r.posting_date between v_start and v_end
        and (r.invoice_type = 'sale' or r.deductible_amount <> 0 or r.tax_amount = 0)
      union all
      -- inversión del sujeto pasivo y adquisiciones intracomunitarias: la empresa también DEVENGA la cuota
      select 'output', 'reverse_charge', r.tax_code, r.rate_pct, r.tax_base, r.tax_amount
      from erp.v_invoice_register r
      where r.company_id = p_company and r.tax_type = p_tax_type and r.posting_date between v_start and v_end
        and r.invoice_type = 'purchase' and r.rate_category in ('reverse_charge', 'intra_eu_acquisition')
      union all
      -- recargo de equivalencia repercutido a clientes minoristas
      select 'output', 'surcharge', r.tax_code, c.equivalence_surcharge_pct, r.tax_base, r.surcharge_amount
      from erp.v_invoice_register r
      join erp.tax_codes c on c.code = r.tax_code
      where r.company_id = p_company and r.tax_type = p_tax_type and r.posting_date between v_start and v_end
        and r.invoice_type = 'sale' and r.surcharge_amount <> 0
      union all
      -- regularización anual de la prorrata (4T): ajuste del IVA deducido al porcentaje definitivo
      select 'input', 'pro_rata', null, pr.definitive_pct, null, pr.regularization_amount
      from erp.pro_rata pr
      join erp.journal_entries je on je.id = pr.entry_id
      where pr.company_id = p_company and pr.tax_type = p_tax_type and je.posting_date between v_start and v_end
    ) x
    group by 1, 2, 3, 4
  ) b;

  -- 3) Cuotas a compensar de periodos anteriores
  select coalesce(sum(case when outcome = 'carry_forward' then -final_result else 0 end), 0)
         - coalesce(sum(carry_applied), 0)
    into v_carry
  from erp.tax_settlements
  where company_id = p_company and tax_type = p_tax_type and status = 'posted'
    and (year, quarter) < (p_year, p_quarter);

  v_result := v_out - v_in;
  if v_result > 0 and v_carry > 0 then
    v_applied := least(v_result, v_carry);
  end if;
  v_final := v_result - v_applied;
  v_outcome := case when v_final > 0 then 'payable'
                    when v_final = 0 then 'zero'
                    when p_quarter = 4 and p_refund then 'refund'
                    else 'carry_forward' end;

  -- 4) Líneas de compensación y resultado
  if v_applied > 0 then
    v_lines := v_lines || jsonb_build_object('account_no', (select account_no from erp.gl_accounts where id = v_set.receivable_account_id),
      'account_name', (select name from erp.gl_accounts where id = v_set.receivable_account_id), 'debit', 0, 'credit', v_applied);
  end if;
  if v_final > 0 then
    v_lines := v_lines || jsonb_build_object('account_no', (select account_no from erp.gl_accounts where id = v_set.payable_account_id),
      'account_name', (select name from erp.gl_accounts where id = v_set.payable_account_id), 'debit', 0, 'credit', v_final);
  elsif v_final < 0 then
    v_lines := v_lines || jsonb_build_object('account_no', (select account_no from erp.gl_accounts where id = v_set.receivable_account_id),
      'account_name', (select name from erp.gl_accounts where id = v_set.receivable_account_id), 'debit', -v_final, 'credit', 0);
  end if;

  return jsonb_build_object(
    'tax_type', p_tax_type, 'year', p_year, 'quarter', p_quarter,
    'form', case p_tax_type when 'VAT' then '303' else '420' end,
    'period_start', v_start, 'period_end', v_end,
    'boxes', v_boxes,
    'output_tax', v_out, 'input_tax', v_in,
    'register_output', v_reg_out, 'register_input', v_reg_in,
    -- Cuadre auditor: el libro registro debe coincidir con la contabilidad
    'difference', (v_out - v_in) - (v_reg_out - v_reg_in),
    -- 0102 · AF-46: cada lado por separado (dos desvíos opuestos dejan el neto a cero y no se verían)
    'difference_output', v_out - v_reg_out, 'difference_input', v_in - v_reg_in,
    'result', v_result, 'carry_available', v_carry, 'carry_applied', v_applied,
    'final_result', v_final, 'outcome', v_outcome,
    'can_refund', p_quarter = 4 and v_final < 0,
    'lines', v_lines,
    'settled', v_done.id is not null, 'settlement_id', v_done.id);
end $function$;
