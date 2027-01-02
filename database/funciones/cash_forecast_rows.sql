-- =====================================================================
-- erp.cash_forecast_rows · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0104_treasury_forecast 0106_bills_portfolio 0118_payroll_termination 0164_withholdings_when_due   →   la vigente es la de 0164_withholdings_when_due
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cash_forecast_rows(p_company uuid, p_date date, p_mode text)
 RETURNS TABLE(line text, flow_date date, amount numeric, estimated boolean, doc_id uuid, doc text, partner text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
#variable_conflict use_column
declare
  v_date  date := coalesce(p_date, current_date);
  v_ws    date := date_trunc('week', coalesce(p_date, current_date))::date;   -- el lunes de la semana (H5)
  v_end   date;
  v_bal   numeric;
  v_run   record;
  v_net   numeric; v_ss numeric; v_irpf numeric; v_old numeric; v_new numeric; v_pref text; v_line text;
  m       date;
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed'; end if;
  if p_mode not in ('due', 'delay') then raise exception 'Invalid forecast mode: %', p_mode; end if;
  v_end := v_ws + 13 * 7 - 1;

  -- Saldo inicial: las fichas de caja y banco abiertas · crédito: descubiertos y lo que queda de las pólizas
  return query
  select 'opening'::text, null::date, coalesce(sum(erp.cash_balance(ca.gl_account_id, v_date)), 0), false, null::uuid, null::text, null::text
  from erp.cash_accounts ca where ca.company_id = p_company and ca.active and ca.kind in ('cash', 'bank');
  return query
  select 'credit'::text, null::date, coalesce(sum(case when ca.kind = 'bank' then ca.limit_amount
                                           else greatest(0, ca.limit_amount + erp.cash_balance(ca.gl_account_id, v_date)) end), 0),
         false, null::uuid, null::text, null::text
  from erp.cash_accounts ca where ca.company_id = p_company and ca.active and ca.kind in ('bank', 'credit_line');

  -- Cobros y pagos de las partidas abiertas (H1, H2)
  return query
  select case when o.invoice_type = 'sale' and o.due_date < v_date then 'overdue_collections'
              when o.invoice_type = 'sale' then 'collections' else 'payments' end,
         case when o.invoice_type = 'sale' and o.due_date < v_date then o.due_date
              when o.invoice_type = 'sale' and p_mode = 'delay' then o.due_date + erp.partner_payment_delay(o.partner_id)
              when o.invoice_type = 'sale' then o.due_date
              else greatest(o.due_date, v_date) end,
         (case when o.invoice_type = 'sale' then o.pending else -o.pending end)::numeric,
         false, o.invoice_id, coalesce(o.external_document_no, o.invoice_no), o.partner_name
  from erp.open_items(p_company, v_date) o
  where abs(o.pending) > 0.005;

  -- 0106 · los efectos vivos (D8): a cobrar, en su vencimiento (los impagados, como cobros vencidos, con los gastos
  -- repercutidos); a pagar, en su vencimiento. El banco cobra la remesa al vencimiento: no cambia la fecha.
  return query
  select case when b.direction = 'receivable' and (b.status = 'unpaid' or b.due_date < v_date) then 'overdue_collections'
              when b.direction = 'receivable' then 'collections' else 'payments' end,
         case when b.direction = 'payable' then greatest(b.due_date, v_date) else b.due_date end,
         (case when b.direction = 'receivable' then b.amount + b.expenses else -b.amount end)::numeric,
         false, b.id, erp.bill_label(b.instrument, b.bill_no), bp.name
  from erp.bills b join erp.business_partners bp on bp.id = b.partner_id
  where b.company_id = p_company and b.status in ('portfolio', 'collection', 'unpaid') and b.issue_date <= v_date;

  -- Cuotas de préstamos y leasing
  return query
  select 'loans'::text, s.due_date, -s.payment::numeric, false, l.id, coalesce(l.description, l.kind) || ' · ' || s.n, null::text
  from erp.loan_schedule s join erp.loans l on l.id = s.loan_id
  where s.company_id = p_company and s.due_date between v_date and v_end;

  -- IVA/IGIC liquidado sin pagar (4750) y retenciones (4751): lo del trimestre anterior, en su plazo (vencido: ya);
  -- lo del trimestre en curso, en el suyo
  for v_pref, v_line in select * from (values ('4750', 'tax'), ('4751', 'withholdings')) x loop
    -- 0164: la 4751, por el trimestre en que nace cada retención
    if v_pref = '4751' then select * into v_old, v_new from erp.withholding_split(p_company, v_date, date_trunc('quarter', v_date)::date);
    else select * into v_old, v_new from erp.forecast_split(p_company, v_pref, v_date, date_trunc('quarter', v_date)::date); end if;
    if v_old > 0.005 then
      return query select v_line, greatest(v_date, erp.quarter_tax_deadline((date_trunc('quarter', v_date) - interval '1 day')::date)),
                          -v_old, false, null::uuid, v_pref, null::text;
    end if;
    if v_new > 0.005 then
      return query select v_line, erp.quarter_tax_deadline(v_date), -v_new, false, null::uuid, v_pref, null::text;
    end if;
  end loop;
  -- 0164: lo retenido en documentos sin pagar se ingresa en el plazo del trimestre en que se prevé pagarlos
  return query
  select 'withholdings'::text, q.d, -sum(q.a), false, null::uuid, '4751'::text, null::text
  from (select erp.quarter_tax_deadline(greatest(w.due_date, v_date)) as d, w.amount as a from erp.withholding_waiting(p_company, v_date) w) q
  where q.d <= v_end group by q.d having sum(q.a) > 0.005;
  -- H6 · el IVA/IGIC del trimestre en curso, estimado: 477 − 472 a la fecha (a devolver no cuenta)
  select coalesce(sum(jl.credit - jl.debit), 0) into v_bal
  from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  join erp.fiscal_years fy on fy.id = e.fiscal_year_id
  where g.company_id = p_company and (g.account_no like '477%' or g.account_no like '472%') and e.status = 'posted'
    and e.posting_date <= v_date and v_date between fy.starting_date and fy.ending_date;
  if v_bal > 0.005 then
    return query select 'tax'::text, erp.quarter_tax_deadline(v_date), -v_bal, true, null::uuid, '477 − 472'::text, null::text;
  end if;

  -- Seguridad Social (476): lo de antes de este mes, a fin de mes; lo de este mes, a fin del siguiente ·
  -- sueldos pendientes (465): ya
  select * into v_old, v_new from erp.forecast_split(p_company, '476', v_date, date_trunc('month', v_date)::date);
  if v_old > 0.005 then
    return query select 'social_security'::text, (date_trunc('month', v_date) + interval '1 month - 1 day')::date,
                        -v_old, false, null::uuid, '476'::text, null::text;
  end if;
  if v_new > 0.005 then
    return query select 'social_security'::text, (date_trunc('month', v_date) + interval '2 months - 1 day')::date,
                        -v_new, false, null::uuid, '476'::text, null::text;
  end if;
  select coalesce(sum(jl.credit - jl.debit), 0) into v_bal
  from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  join erp.fiscal_years fy on fy.id = e.fiscal_year_id
  where g.company_id = p_company and g.account_no like '465%' and e.status = 'posted' and e.posting_date <= v_date
    and v_date between fy.starting_date and fy.ending_date;
  if v_bal > 0.005 then
    return query select 'payroll'::text, v_date, -v_bal, false, null::uuid, '465'::text, null::text;
  end if;

  -- H3 · las nóminas de los meses que vienen, repitiendo la última (neto a fin de mes, Seguridad Social al mes
  -- siguiente, IRPF en el plazo de su trimestre)
  select r.* into v_run from erp.payroll_runs r
  where r.company_id = p_company and r.status = 'posted' and r.kind = 'monthly' and r.period <= v_end order by r.period desc limit 1;
  if found then
    select coalesce(sum(jl.credit - jl.debit) filter (where g.account_no like '465%'), 0),
           coalesce(sum(jl.credit - jl.debit) filter (where g.account_no like '476%'), 0),
           coalesce(sum(jl.credit - jl.debit) filter (where g.account_no like '4751%'), 0)
      into v_net, v_ss, v_irpf
    from erp.journal_lines jl join erp.gl_accounts g on g.id = jl.gl_account_id where jl.entry_id = v_run.entry_id;
    m := (date_trunc('month', v_run.period) + interval '2 months - 1 day')::date;   -- el fin del mes siguiente
    while m <= v_end loop
      if m >= v_date and v_net > 0 then return query select 'payroll'::text, m, -v_net, true, null::uuid, to_char(m, 'MM/YYYY'), null::text; end if;
      if (date_trunc('month', m) + interval '2 months - 1 day')::date between v_date and v_end and v_ss > 0 then
        return query select 'social_security'::text, (date_trunc('month', m) + interval '2 months - 1 day')::date, -v_ss, true, null::uuid,
                                       to_char(m, 'MM/YYYY'), null::text;
      end if;
      if erp.quarter_tax_deadline(m) between v_date and v_end and v_irpf > 0 then
        return query select 'withholdings'::text, erp.quarter_tax_deadline(m), -v_irpf, true, null::uuid, to_char(m, 'MM/YYYY'), null::text;
      end if;
      m := (date_trunc('month', m) + interval '2 months - 1 day')::date;
    end loop;
  end if;

  -- Impuesto sobre Sociedades (4752): el 25 de julio (ejercicio natural)
  select coalesce(sum(jl.credit - jl.debit), 0) into v_bal
  from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  where g.company_id = p_company and g.account_no like '4752%' and e.status = 'posted' and e.posting_date <= v_date;
  if v_bal > 0.005 then
    return query select 'corporate_tax'::text,
      case when v_date <= make_date(extract(year from v_date)::int, 7, 25) then make_date(extract(year from v_date)::int, 7, 25)
           else make_date(extract(year from v_date)::int + 1, 7, 25) end, -v_bal, false, null::uuid, '4752'::text, null::text;
  end if;

  -- H4 · partidas manuales, con su repetición
  return query
  select 'manual'::text, d::date, i.amount::numeric, false, i.id, i.description, null::text
  from erp.cash_forecast_items i
  cross join lateral generate_series(i.item_date,
           case i.repeat when 'none' then i.item_date else least(coalesce(i.repeat_until, v_end), v_end) end,
           case i.repeat when 'weekly' then interval '1 week' else interval '1 month' end) d
  where i.company_id = p_company and d::date between v_date and v_end;

  return;
end $function$
;
