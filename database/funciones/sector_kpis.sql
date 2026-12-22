-- =====================================================================
-- erp.sector_kpis · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case 0132_hotel_case 0133_online_store_case 0134_construction_case 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.sector_kpis(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_from date; v_to date; v_days int; m jsonb; t jsonb; v_facts erp.business_facts; v_fy erp.fiscal_years;
  v_sales numeric; v_real numeric; v_avg_stock numeric; v_stock_days numeric; v_pmp numeric; v_pmc numeric;
  v_cust0 numeric; v_cust1 numeric; v_tickets int; v_total numeric; v_result numeric; v_ac numeric; v_pc numeric;
  v_purch numeric; v_purch_days numeric; v_open_days int; b jsonb;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  -- 0132 · v0.93.0: la plantilla de hotel tiene sus propios indicadores (erp.hotel_kpis)
  if (select bf.template from erp.business_facts bf where bf.company_id = p_company and bf.year = p_year and bf.month = p_month) = 'hotel' then
    return erp.hotel_kpis(p_company, p_year, p_month);
  end if;
  -- 0133 · v0.94.0: y la de tienda online (erp.online_kpis)
  if (select bf.template from erp.business_facts bf where bf.company_id = p_company and bf.year = p_year and bf.month = p_month) = 'online' then
    return erp.online_kpis(p_company, p_year, p_month);
  end if;
  -- 0134 · v0.95.0: y la de constructora (erp.construction_kpis)
  if (select bf.template from erp.business_facts bf where bf.company_id = p_company and bf.year = p_year and bf.month = p_month) = 'construction' then
    return erp.construction_kpis(p_company, p_year, p_month);
  end if;
  -- 0135 · v0.96.0: y la de asesoría (erp.advisory_kpis)
  if (select bf.template from erp.business_facts bf where bf.company_id = p_company and bf.year = p_year and bf.month = p_month) = 'advisory' then
    return erp.advisory_kpis(p_company, p_year, p_month);
  end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1; v_days := v_to - v_from + 1;
  select * into v_fy from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date;
  m := erp.goods_margin(p_company, p_year, p_month); t := m->'totals';
  select * into v_facts from erp.business_facts where company_id = p_company and year = p_year and month = p_month;
  v_sales := (t->>'sales')::numeric; v_real := (t->>'real_cost')::numeric;
  -- días de stock: existencias medias del mes / coste real × días del mes
  v_avg_stock := case when (m->>'counted')::boolean then round(((t->>'initial')::numeric + (t->>'final')::numeric) / 2, 2) end;
  v_stock_days := case when v_real > 0 then v_avg_stock / v_real * v_days end;
  -- periodo medio de pago: el plazo de cada familia, ponderado por sus compras
  select sum((x->>'purchases')::numeric), sum((x->>'purchases')::numeric * (x->>'payment_days')::numeric)
    into v_purch, v_purch_days from jsonb_array_elements(m->'families') x;
  v_pmp := case when v_purch > 0 then v_purch_days / v_purch end;
  -- periodo medio de cobro: saldo medio de clientes / ventas con impuesto × días (en una tienda, casi siempre 0)
  select coalesce(sum(l.debit - l.credit) filter (where j.posting_date < v_from), 0), coalesce(sum(l.debit - l.credit), 0)
    into v_cust0, v_cust1
  from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = p_company and j.status = 'posted' and j.fiscal_year_id = v_fy.id and j.entry_type in ('normal', 'opening')
    and j.posting_date <= v_to and g.account_no ~ '^43[0-6]';
  select coalesce(sum(d.tickets), 0), coalesce(sum(d.total), 0), count(*) into v_tickets, v_total, v_open_days
  from erp.daily_sales d where d.company_id = p_company and d.sale_date between v_from and v_to;
  v_pmc := case when v_sales > 0 then ((v_cust0 + v_cust1) / 2) / (v_sales + coalesce((select sum(d.total_tax) from erp.daily_sales d
             where d.company_id = p_company and d.sale_date between v_from and v_to), 0)) * v_days end;
  -- resultado del mes: ingresos (7) − gastos (6), sin el cierre del ejercicio
  select coalesce(sum(l.credit - l.debit), 0) into v_result
  from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = p_company and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between v_from and v_to
    and g.account_no ~ '^[67]';
  -- fondo de maniobra a fin de mes: activo corriente − pasivo corriente (el Balance de siempre)
  if v_fy.id is not null then
    select jsonb_object_agg(f.code, f.amount) into b from erp.financial_statement(p_company, p_year, 'balance', v_to) f;
    v_ac := coalesce((b->>'AC')::numeric, 0); v_pc := coalesce((b->>'PC')::numeric, 0);
  end if;
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', v_days, 'template', coalesce(v_facts.template, 'retail'),
    'counted', (m->>'counted')::boolean,
    'facts', jsonb_build_object('surface_m2', v_facts.surface_m2, 'staff', v_facts.staff, 'tickets', v_tickets,
                                'open_days', v_open_days, 'sales_with_tax', v_total),
    'kpis', jsonb_build_array(
      jsonb_build_object('code', 'gross_margin', 'unit', 'pct', 'value', t->'margin_pct',
        'parts', jsonb_build_object('margin', t->'margin', 'sales', v_sales, 'target', t->'target_margin_pct')),
      jsonb_build_object('code', 'shrink', 'unit', 'pct', 'value', t->'shrink_pct',
        'parts', jsonb_build_object('known', t->'known_shrink', 'unknown', t->'unknown_shrink', 'sales', v_sales,
          'known_pct', case when v_sales > 0 then round((t->>'known_shrink')::numeric / v_sales * 100, 2) end,
          'unknown_pct', case when v_sales > 0 and (m->>'counted')::boolean then round((t->>'unknown_shrink')::numeric / v_sales * 100, 2) end)),
      jsonb_build_object('code', 'stock_days', 'unit', 'days', 'value', round(v_stock_days, 2),
        'parts', jsonb_build_object('avg_stock', v_avg_stock, 'real_cost', v_real, 'days', v_days)),
      jsonb_build_object('code', 'payment_period', 'unit', 'days', 'value', round(v_pmp, 2),
        'parts', jsonb_build_object('purchases', v_purch)),
      jsonb_build_object('code', 'collection_period', 'unit', 'days', 'value', round(coalesce(v_pmc, 0), 2),
        'parts', jsonb_build_object('customers', round((v_cust0 + v_cust1) / 2, 2))),
      jsonb_build_object('code', 'cash_cycle', 'unit', 'days',
        'value', case when v_stock_days is not null and v_pmp is not null then round(v_stock_days + coalesce(v_pmc, 0) - v_pmp, 2) end,
        'parts', jsonb_build_object('stock_days', round(v_stock_days, 2), 'collection_period', round(coalesce(v_pmc, 0), 2),
                                    'payment_period', round(v_pmp, 2))),
      jsonb_build_object('code', 'sales_m2', 'unit', 'eur', 'value', case when v_facts.surface_m2 > 0 then round(v_sales / v_facts.surface_m2, 2) end,
        'parts', jsonb_build_object('sales', v_sales, 'surface_m2', v_facts.surface_m2)),
      jsonb_build_object('code', 'avg_ticket', 'unit', 'eur', 'value', case when v_tickets > 0 then round(v_total / v_tickets, 2) end,
        'parts', jsonb_build_object('sales_with_tax', v_total, 'tickets', v_tickets)),
      jsonb_build_object('code', 'net_margin', 'unit', 'pct', 'value', case when v_sales > 0 then round(v_result / v_sales * 100, 2) end,
        'parts', jsonb_build_object('result', v_result, 'sales', v_sales)),
      jsonb_build_object('code', 'working_capital', 'unit', 'eur', 'value', v_ac - v_pc,
        'parts', jsonb_build_object('current_assets', v_ac, 'current_liabilities', v_pc))));
end $function$
;
