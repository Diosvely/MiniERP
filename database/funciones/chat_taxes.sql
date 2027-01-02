-- =====================================================================
-- erp.chat_taxes · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0154_chat_taxes 0161_tax_year_end 0162_pro_rata_cost 0164_withholdings_when_due   →   la vigente es la de 0164_withholdings_when_due
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.chat_taxes(p_company uuid, p_year integer, p_date date, p_en boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_type text := erp.company_tax_type(p_company); v_vat text; v_first int; v_end date;
  v_rows jsonb; v_total numeric; v_n int; v_late numeric; v_parts text; v_set jsonb; v_open jsonb; v_missing jsonb := '[]'::jsonb; v_favour jsonb; v_corp jsonb; v_c jsonb;
  v_q int; v_out numeric; v_in numeric; v_start date; v_phrase text; v_day text := to_char(p_date, 'DD/MM/YYYY');
  v_refund numeric; v_kept numeric; v_expired numeric; v_4700 numeric;   -- 0161
  v_pro jsonb; v_pc jsonb;   -- 0162
  v_wait jsonb; v_waits numeric; v_man int; v_mana numeric;   -- 0164
begin
  v_vat := case when v_type = 'IGIC' then 'IGIC' when p_en then 'IVA (VAT)' else 'IVA' end;
  select min(y.year)::int, max(y.ending_date) filter (where y.year = p_year) into v_first, v_end from erp.fiscal_years y where y.company_id = p_company;

  -- ----- Lo que se debe: la 475, por impuesto y periodo -----
  -- todos los ejercicios, sin los asientos de cierre ni los de apertura que solo repiten el saldo del año anterior
  with l as (
    select g.account_no, g.id as acc_id, e.id as entry_id, e.posting_date, e.entry_type, y.year as fy, y.ending_date, x.debit, x.credit, t.year as ty, t.quarter as tq, c.year as cy, c.ending_date as cend
    from erp.gl_accounts g
    join erp.journal_lines x on x.gl_account_id = g.id and x.company_id = p_company
    join erp.journal_entries e on e.id = x.entry_id and e.status = 'posted' and e.posting_date <= p_date and e.entry_type <> 'closing'
    join erp.fiscal_years y on y.id = e.fiscal_year_id
    left join erp.tax_settlements t on t.entry_id = e.id
    left join lateral (select z.year, z.ending_date from erp.corporate_tax_returns r join erp.fiscal_years z on z.id = r.fiscal_year_id where r.current_entry_id = e.id limit 1) c on true
    where g.company_id = p_company and g.account_no like '475%' and not (e.entry_type = 'opening' and y.year > v_first)),
  -- 0164: los asientos con factura o nómina detrás. Su retención no se debe desde el asiento, sino desde que nace (ADR 0140)
  docs as (
    select i.entry_id from erp.invoices i where i.company_id = p_company and i.invoice_type = 'purchase' and i.withholding_amount <> 0
    union select x from erp.payroll_runs r, unnest(array[r.entry_id, r.cancel_entry_id]) x where r.company_id = p_company and x is not null),
  ev as (
    select coalesce((select min(erp.withholding_form_of(p_company, l.acc_id)) from l where l.entry_id = w.entry_id and l.account_no like '4751%' and l.account_no not like '47512%'), w.form) as form,
           (date_trunc('quarter', w.event_date) + interval '3 months')::date - 1 as pend, w.amount
    from erp.withholding_events(p_company) w where w.side = 'withheld' and w.posting_date <= p_date and w.event_date <= p_date),
  k as (
    select '4751' as acc, ev.form, ev.pend, greatest(-sum(ev.amount), 0) as debit, greatest(sum(ev.amount), 0) as credit from ev group by 2, 3
    union all
    select left(l.account_no, 4) as acc, case when l.account_no like '4751%' then erp.withholding_form_of(p_company, l.acc_id) when l.account_no like '4752%' then '200'
             when l.account_no like '4750%' then case v_type when 'IGIC' then '420' else '303' end end as form,
           case when l.entry_type = 'opening' then null                                 -- de antes de usar el ERP: no se sabe de qué periodo es
                when l.account_no like '4752%' then coalesce(l.cend, l.ending_date)
                when l.ty is not null then erp.quarter_end(l.ty, l.tq)
                else (date_trunc('quarter', l.posting_date) + interval '3 months')::date - 1 end as pend,
           l.debit, l.credit from l where not (l.account_no like '4751%' and l.entry_id in (select d.entry_id from docs d))),
  p as (select k.acc, k.form, k.pend, sum(k.credit) as amount from k group by 1, 2, 3 having sum(k.credit) > 0),
  b as (select k.acc, k.form, sum(k.credit - k.debit) as balance from k group by 1, 2),
  -- del periodo más nuevo al más antiguo: lo que queda del saldo es de los últimos
  s as (select p.*, greatest(0, least(p.amount, b.balance - coalesce(sum(p.amount) over (partition by p.acc, p.form order by p.pend desc nulls last rows between unbounded preceding and 1 preceding), 0))) as pending,
               case when p.pend is not null and p.form is not null then erp.tax_due_date(p.form, p.pend) end as due
        from p join b on b.acc = p.acc and b.form is not distinct from p.form),
  o as (select s.*, case s.acc when '4750' then v_vat when '4751' then case when p_en then 'withholdings (IRPF)' else 'retenciones (IRPF)' end
                      when '4752' then case when p_en then 'corporate income tax' else 'impuesto sobre beneficios' end else case when p_en then 'other tax debts' else 'otras deudas con Hacienda' end end as tax,
                    case when s.pend is null then case when p_en then 'from before' else 'de antes' end when s.acc = '4752' then extract(year from s.pend)::text
                         else format(case when p_en then 'Q%s %s' else '%sT %s' end, extract(quarter from s.pend), extract(year from s.pend)) end as period
        from s where s.pending > 0 or s.pend >= make_date(p_year, 1, 1))
  select coalesce(sum(o.pending), 0), count(*) filter (where o.pending > 0), coalesce(sum(o.pending) filter (where o.due < p_date), 0),
         coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('impuesto', o.tax, 'modelo', o.form, 'cuenta', o.acc, 'periodo', o.period, 'importe', o.amount, 'pendiente', o.pending, 'ultimo_dia', o.due,
           'situacion', case when o.pending = 0 then case when p_en then 'paid' else 'pagado' end when o.due < p_date then case when p_en then 'overdue' else 'fuera de plazo' end else case when p_en then 'to be paid' else 'por pagar' end end))
           order by (o.pending > 0) desc, o.due desc nulls last, o.acc), '[]'::jsonb),
         string_agg(format(case when p_en then '%s of %s (%s%s)' else '%s de %s (%s%s)' end, erp.chat_money(o.pending, p_en), o.tax, o.period,
           case when o.due is null then '' when o.due < p_date then case when p_en then ', the deadline was ' else ', el plazo acabó el ' end || to_char(o.due, 'DD/MM/YYYY')
                else case when p_en then ', until ' else ', hasta el ' end || to_char(o.due, 'DD/MM/YYYY') end), case when p_en then '; ' else '; ' end order by o.acc, o.due) filter (where o.pending > 0)
    into v_total, v_n, v_late, v_rows, v_parts from o;

  -- ----- 0164 · Retenido en los libros, pero aún sin pagar a quien se le retiene: todavía no se debe -----
  select coalesce(sum(w.amount), 0), jsonb_agg(jsonb_strip_nulls(jsonb_build_object('modelo', w.form, 'documento', case when w.source = 'payroll' then case when p_en then 'Payroll ' else 'Nómina ' end else '' end || w.doc_no, 'tercero', w.recipient, 'importe', w.amount)) order by w.posting_date, w.doc_no) filter (where w.rn <= 10)
    into v_waits, v_wait from (select x.*, row_number() over (order by x.posting_date, x.doc_no) as rn from erp.withholding_waiting(p_company, p_date) x where x.amount > 0) w;
  select m.entries, m.amount into v_man, v_mana from erp.withholding_manual(p_company, make_date(p_year, 1, 1), p_date) m;

  -- ----- A favor de la empresa -----
  -- 0161: en la 4700 están juntos lo que se ha pedido en devolución y no consta cobrado, lo que se puede compensar y lo que pasa de cuatro años
  select coalesce(sum(i.pending), 0), coalesce(sum(i.pending) filter (where i.expired), 0) into v_kept, v_expired
  from erp.tax_carry_items(p_company, v_type, extract(year from p_date + 1)::int, extract(quarter from p_date + 1)::int) i;
  -- el saldo, como el de la 475: de todos los ejercicios, para que no falte nada si el anterior está sin cerrar
  select coalesce(sum(x.debit - x.credit), 0) into v_4700
  from erp.gl_accounts g join erp.journal_lines x on x.gl_account_id = g.id and x.company_id = p_company
  join erp.journal_entries e on e.id = x.entry_id and e.status = 'posted' and e.posting_date <= p_date and e.entry_type <> 'closing'
  join erp.fiscal_years y on y.id = e.fiscal_year_id
  where g.company_id = p_company and g.account_no like '4700%' and not (e.entry_type = 'opening' and y.year > v_first);
  select least(coalesce(-sum(t.final_result), 0), greatest(v_4700 - v_kept, 0)) into v_refund from erp.tax_settlements t
  where t.company_id = p_company and t.tax_type = v_type and t.status = 'posted' and t.outcome = 'refund' and t.period_end <= p_date;
  v_expired := least(v_expired, greatest(v_4700 - v_refund, 0));
  select jsonb_agg(jsonb_build_object('cuenta', q.acc, 'concepto', case q.acc when '4700' then case when p_en then v_vat || ' to offset' else v_vat || ' a compensar' end
             when '4709' then case when p_en then 'refunds due' else 'devoluciones de impuestos' end else case when p_en then 'withholdings and payments on account' else 'retenciones y pagos a cuenta' end end, 'importe', q.a) order by q.acc) into v_favour
  from (select '4700' as acc, v_4700 - v_refund - v_expired as a union all select left(b.account_no, case when b.account_no like '473%' then 3 else 4 end) as acc, sum(b.debit_balance - b.credit_balance) as a from erp.trial_balance(p_company, p_year, null, p_date) b
        where b.account_no ~ '^(4709|473)' group by 1 having sum(b.debit_balance - b.credit_balance) > 0) q where q.a > 0;
  if v_refund > 0 then
    v_favour := coalesce(v_favour, '[]'::jsonb) || jsonb_build_object('cuenta', '4700', 'concepto', format(case when p_en then '%s requested as a refund and not collected yet: it can no longer be offset' else '%s pedido en devolución y aún sin cobrar: ya no se puede compensar' end, v_vat), 'importe', v_refund);
  end if;
  if v_expired > 0 then
    v_favour := coalesce(v_favour, '[]'::jsonb) || jsonb_build_object('cuenta', '4700', 'concepto', format(case when p_en then '%s from more than four years ago: it can no longer be offset' else '%s de hace más de cuatro años: ya no se puede compensar' end, v_vat), 'importe', v_expired);
  end if;

  -- ----- El IGIC o el IVA, trimestre a trimestre: lo liquidado, lo que falta por liquidar y el que va por la mitad -----
  select jsonb_agg(jsonb_build_object('trimestre', format(case when p_en then 'Q%s %s' else '%sT %s' end, t.quarter, t.year), 'repercutido', t.output_tax, 'soportado', t.input_tax, 'compensado', case when t.outcome = 'refund' then 0 else t.carry_applied end,
             'saldo_anterior_incluido', case when t.outcome = 'refund' and t.carry_applied > 0 then t.carry_applied end, 'resultado', t.final_result,   -- 0161
             'sale', case t.outcome when 'payable' then case when p_en then 'to pay' else 'a pagar' end when 'carry_forward' then case when p_en then 'to offset later' else 'a compensar' end when 'refund' then case when p_en then 'to be refunded' else 'a devolver' end
                       else case when p_en then 'zero' else 'cero' end end) order by t.quarter) into v_set
  from erp.tax_settlements t where t.company_id = p_company and t.tax_type = v_type and t.year = p_year and t.status = 'posted' and t.period_end <= p_date;
  for v_q in 1..4 loop
    v_start := erp.quarter_start(p_year, v_q);
    continue when v_start > p_date or exists (select 1 from erp.tax_settlements t where t.company_id = p_company and t.tax_type = v_type and t.year = p_year and t.quarter = v_q and t.status = 'posted' and t.period_end <= p_date);
    if erp.quarter_end(p_year, v_q) <= p_date then
      begin v_c := erp.tax_settlement_calc(p_company, v_type, p_year, v_q); exception when raise_exception then v_c := null; end;   -- sin configurar: no hay nada que decir
      if (v_c ->> 'output_tax')::numeric <> 0 or (v_c ->> 'input_tax')::numeric <> 0 then
        v_missing := v_missing || jsonb_build_object('trimestre', format(case when p_en then 'Q%s %s' else '%sT %s' end, v_q, p_year), 'repercutido', v_c -> 'output_tax', 'soportado', v_c -> 'input_tax', 'compensado', v_c -> 'carry_applied',
          'resultado', v_c -> 'final_result', 'ultimo_dia', erp.tax_due_date(v_c ->> 'form', erp.quarter_end(p_year, v_q)));
      end if;
    else
      select coalesce(sum(x.credit - x.debit) filter (where a.side = 'output'), 0), coalesce(sum(x.debit - x.credit) filter (where a.side = 'input'), 0) into v_out, v_in
      from erp.tax_accounts(p_company, v_type) a join erp.journal_lines x on x.gl_account_id = a.id
      join erp.journal_entries e on e.id = x.entry_id and e.status = 'posted' and e.posting_date between v_start and p_date and not erp.is_settlement_entry(e.id);
      if v_out <> 0 or v_in <> 0 then
        v_open := jsonb_build_object('trimestre', format(case when p_en then 'Q%s %s' else '%sT %s' end, v_q, p_year), 'repercutido', v_out, 'soportado', v_in, 'diferencia_hasta_ese_dia', v_out - v_in,
          'nota', case when p_en then 'The quarter is not over: this is not a debt yet.' else 'El trimestre no ha terminado: todavía no es una deuda.' end);
      end if;
    end if;
  end loop;

  -- ----- 0162 · La prorrata: «soportado», en las liquidaciones, es solo lo que se deduce. Aquí está el resto -----
  if exists (select 1 from erp.pro_rata x where x.company_id = p_company and x.tax_type = v_type and x.year = p_year) then
    v_pc := erp.pro_rata_calc(p_company, v_type, p_year);
    select jsonb_build_object('porcentaje_provisional', v_pc -> 'provisional_pct', 'porcentaje_definitivo', case when p_date = v_end and (v_pc ->> 'regularized')::boolean then v_pc -> 'definitive_pct' end,
      'cuota_soportada', coalesce(sum(q.tax), 0), 'deducible', coalesce(sum(q.ded), 0), 'no_deducible', coalesce(sum(q.tax - q.ded), 0),
      'por_trimestre', jsonb_agg(jsonb_build_object('trimestre', format(case when p_en then 'Q%s %s' else '%sT %s' end, q.n, p_year), 'cuota_soportada', q.tax, 'deducible', q.ded, 'no_deducible', q.tax - q.ded) order by q.n),
      'regularizacion', case when p_date < v_end then null when not (v_pc ->> 'regularized')::boolean then case when p_en then 'pending' else 'pendiente' end
                             when (v_pc ->> 'outdated')::boolean then case when p_en then 'out of date: undo it and repeat it' else 'desactualizada: hay que deshacerla y repetirla' end
                             else case when p_en then 'done' else 'hecha' end end,
      'ajuste', case when p_date = v_end then case when (v_pc ->> 'regularized')::boolean and not (v_pc ->> 'outdated')::boolean then v_pc -> 'adjustment' else v_pc -> 'current_adjustment' end end,
      'nota', case when p_en then 'General pro rata: only part of the input tax is deducted. The rest is a higher cost in the same expense or asset accounts of each purchase. In the settlements, soportado is only the deducted part. This ERP does not do the special pro rata.'
                   else 'Prorrata general: solo se deduce una parte de la cuota soportada. El resto es más coste, en las mismas cuentas de gasto o de activo de cada compra. En las liquidaciones, soportado es solo la parte que se deduce. Este ERP no hace la prorrata especial.' end)
      into v_pro
    from (select extract(quarter from r.posting_date)::int as n, sum(r.tax_amount) as tax, sum(r.deductible_amount) as ded from erp.v_invoice_register r
          where r.company_id = p_company and r.tax_type = v_type and r.fiscal_year = p_year and r.invoice_type = 'purchase' and r.posting_date <= p_date and r.tax_amount <> 0 group by 1) q;
  end if;

  -- ----- El impuesto sobre beneficios: solo al final del ejercicio, que es cuando se calcula -----
  if p_date = v_end then
    begin v_c := erp.corporate_tax_calc(p_company, p_year); exception when raise_exception then v_c := null; end;
    if v_c is not null then
      v_corp := jsonb_build_object('ejercicio', p_year, 'estado', case when v_c ->> 'status' = 'posted' then case when p_en then 'posted' else 'contabilizado' end else case when p_en then 'calculated, not posted: it is not in the debt' else 'calculado, sin contabilizar: no está en la deuda' end end,
        'resultado_antes_de_impuestos', v_c -> 'pre_tax_result', 'base_imponible', v_c -> 'taxable_base', 'cuota', v_c -> 'quota', 'retenciones_y_pagos_a_cuenta', v_c -> 'withholdings', 'resultado', v_c -> 'differential', 'ultimo_dia', erp.tax_due_date('200', v_end));
    end if;
  end if;

  v_phrase := case when v_total > 0 then format(case when p_en then 'At %s, %s is owed to the tax office: %s.' else 'A %s se deben a Hacienda %s: %s.' end, v_day, erp.chat_money(v_total, p_en), v_parts)
                   else format(case when p_en then 'At %s there is no debt with the tax office in the accounts.' else 'A %s no hay deuda con Hacienda en la contabilidad.' end, v_day) end
    || case when v_waits > 0 then format(case when p_en then ' Another %s is withheld on documents not paid yet: it is declared in the quarter they are paid, so it is not owed yet.' else ' Hay %s más retenidos en documentos sin pagar: se declaran en el trimestre en que se paguen, así que aún no se deben.' end, erp.chat_money(v_waits, p_en)) else '' end
    || case when v_refund > 0 then format(case when p_en then ' A refund of %s of %s has been requested and is not recorded as collected.' else ' Hay pedida una devolución de %s de %s que no consta cobrada.' end, erp.chat_money(v_refund, p_en), v_vat) else '' end
    || case when v_corp is not null and (v_corp ->> 'resultado')::numeric > 0 and v_c ->> 'status' <> 'posted' then format(case when p_en then ' The income tax of %s, calculated but not posted, comes to %s.' else ' Aparte, el impuesto sobre beneficios de %s está calculado y sin contabilizar: %s.' end, p_year, erp.chat_money((v_corp ->> 'resultado')::numeric, p_en)) else '' end
    || case when jsonb_array_length(v_missing) > 0 then format(case when p_en then ' Still to be settled, %s: %s.' else ' Falta por liquidar, de %s: %s.' end, v_vat,
         (select string_agg(format(case (x ->> 'resultado')::numeric > 0 when true then case when p_en then '%s, %s to pay until %s' else '%s, %s a pagar hasta el %s' end else case when p_en then '%s, %s to offset' else '%s, %s a compensar' end end,
            x ->> 'trimestre', erp.chat_money(abs((x ->> 'resultado')::numeric), p_en), to_char((x ->> 'ultimo_dia')::date, 'DD/MM/YYYY')), '; ' order by n) from jsonb_array_elements(v_missing) with ordinality z(x, n))) else '' end;

  return jsonb_strip_nulls(jsonb_build_object('hasta', p_date, 'en_una_frase', v_phrase, 'deuda_total', v_total, 'fuera_de_plazo', nullif(v_late, 0), 'a_favor', v_favour,
    'plazos', case when p_en then 'ultimo_dia is the quarterly deadline without direct debit. If it is not a working day, it moves to the next one.' else 'ultimo_dia es el plazo de quien presenta por trimestres y sin domiciliar. Si cae en día inhábil, pasa al siguiente hábil.' end,
    'filas', v_rows,
    'retenido_sin_pagar', case when v_waits > 0 then jsonb_build_object('total', v_waits, 'documentos', v_wait) end,
    'retenciones_por_asiento', case when v_man > 0 then jsonb_build_object('asientos', v_man, 'importe', v_mana, 'nota', case when p_en then 'Withholdings posted with an entry, with no invoice or payroll run behind them: this ERP does not know who they were withheld from, and they are not in its draft of forms 111 and 115.'
      else 'Retenciones registradas con un asiento, sin factura ni nómina detrás: este ERP no sabe a quién se retuvo y no están en su borrador de los modelos 111 y 115.' end) end,
    'liquidaciones_' || lower(v_type), v_set, 'sin_liquidar', nullif(v_missing, '[]'::jsonb), 'trimestre_en_curso', v_open, 'prorrata', v_pro, 'impuesto_sobre_beneficios', v_corp,
    'fuente', case when p_en then 'Taxes calculated by the ERP, ' else 'Impuestos calculados por el ERP, ' end || v_day, 'pantalla', 'settlement'));
end $function$
;
