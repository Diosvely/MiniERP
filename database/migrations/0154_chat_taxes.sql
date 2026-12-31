-- =====================================================================
-- 0154 · v1.20.0 · LOPI LEE LOS IMPUESTOS YA CALCULADOS (ADR 0130)
-- ---------------------------------------------------------------------
-- «¿Cuánto debo a Hacienda?» obligaba al modelo a elegir cuentas y a interpretar saldos, y se equivocaba. Ahora lo contesta el ERP entero.
--   1. erp.tax_due_date (interna): hasta qué día se presenta cada modelo, con su fuente oficial.
--   2. erp.chat_taxes (interna): lo que se debe a Hacienda a un día, por impuesto, periodo y plazo; las liquidaciones del IGIC o del IVA;
--      el trimestre que va por la mitad y el impuesto sobre beneficios.
--   3. erp.chat_tool: la consulta nueva, «impuestos». Las demás no cambian.
-- No calcula impuestos: ordena los saldos 475, 470 y 473, erp.tax_settlements, erp.tax_settlement_calc y erp.corporate_tax_calc.
-- Sin tablas nuevas y de solo lectura. Va después de la 0153. Pruebas: fase 136. Re-ejecutable.
-- =====================================================================

-- ---------- 1. Hasta qué día se presenta cada modelo ----------
-- 420 (IGIC): días 1 a 20 de abril, julio y octubre; el 4.º trimestre, todo enero (Agencia Tributaria Canaria, página del modelo 420).
-- 303 (IVA): días 1 a 20; el 4.º trimestre, hasta el 30 de enero. 111 y 115 (retenciones): días 1 a 20, también en enero (AEAT, calendario
-- del contribuyente). 200 (Sociedades): 25 días después de los 6 meses del cierre (art. 124 LIS).
-- Es el plazo de quien presenta por trimestres y sin domiciliar. Si el último día es inhábil, pasa al siguiente hábil: aquí no se calcula.
create or replace function erp.tax_due_date(p_form text, p_period_end date) returns date
language sql immutable as $$
  select case when p_form = '200' then (p_period_end + 1 + interval '6 months')::date + 24
              when p_form = '420' and extract(month from p_period_end) = 12 then p_period_end + 31
              when p_form = '303' and extract(month from p_period_end) = 12 then p_period_end + 30
              else p_period_end + 20 end;
$$;
comment on function erp.tax_due_date(text, date) is 'Último día para presentar un modelo, según el fin de su periodo (v1.20.0, ADR 0130)';

-- 1.234,56 € o €1,234.56
create or replace function erp.chat_money(p numeric, p_en boolean) returns text language sql immutable as $$
  select case when p_en then '€' || to_char(p, 'FM999,999,999,990.00') else translate(to_char(p, 'FM999,999,999,990.00'), ',.', '.,') || ' €' end;
$$;

-- ---------- 2. Los impuestos a un día ----------
-- La llama solo erp.chat_tool, que ya ha comprobado el permiso y que la fecha es del ejercicio.
-- Lo pendiente es el saldo de la 475. Para saber de qué periodo es, lo pagado se descuenta de lo más antiguo, como hace la previsión de
-- tesorería (0104). «en_una_frase» es la respuesta ya redactada: el modelo la copia y, si se inventa una cifra, el servidor enseña esta.
create or replace function erp.chat_taxes(p_company uuid, p_year int, p_date date, p_en boolean)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  v_type text := erp.company_tax_type(p_company); v_vat text; v_first int; v_end date;
  v_rows jsonb; v_total numeric; v_n int; v_late numeric; v_parts text; v_set jsonb; v_open jsonb; v_missing jsonb := '[]'::jsonb; v_favour jsonb; v_corp jsonb; v_c jsonb;
  v_q int; v_out numeric; v_in numeric; v_start date; v_phrase text; v_day text := to_char(p_date, 'DD/MM/YYYY');
begin
  v_vat := case when v_type = 'IGIC' then 'IGIC' when p_en then 'IVA (VAT)' else 'IVA' end;
  select min(y.year)::int, max(y.ending_date) filter (where y.year = p_year) into v_first, v_end from erp.fiscal_years y where y.company_id = p_company;

  -- ----- Lo que se debe: la 475, por impuesto y periodo -----
  -- todos los ejercicios, sin los asientos de cierre ni los de apertura que solo repiten el saldo del año anterior
  with l as (
    select g.account_no, g.name, e.posting_date, e.entry_type, y.year as fy, y.ending_date, x.debit, x.credit, t.year as ty, t.quarter as tq, c.year as cy, c.ending_date as cend
    from erp.gl_accounts g
    join erp.journal_lines x on x.gl_account_id = g.id and x.company_id = p_company
    join erp.journal_entries e on e.id = x.entry_id and e.status = 'posted' and e.posting_date <= p_date and e.entry_type <> 'closing'
    join erp.fiscal_years y on y.id = e.fiscal_year_id
    left join erp.tax_settlements t on t.entry_id = e.id
    left join lateral (select z.year, z.ending_date from erp.corporate_tax_returns r join erp.fiscal_years z on z.id = r.fiscal_year_id where r.current_entry_id = e.id limit 1) c on true
    where g.company_id = p_company and g.account_no like '475%' and not (e.entry_type = 'opening' and y.year > v_first)),
  k as (
    select left(l.account_no, 4) as acc, case when l.account_no like '4751%' then coalesce(substring(l.name from '(?:mod\.|modelo) *(\d{3})'), '111') when l.account_no like '4752%' then '200'
             when l.account_no like '4750%' then case v_type when 'IGIC' then '420' else '303' end end as form,
           case when l.entry_type = 'opening' then null                                 -- de antes de usar el ERP: no se sabe de qué periodo es
                when l.account_no like '4752%' then coalesce(l.cend, l.ending_date)
                when l.ty is not null then erp.quarter_end(l.ty, l.tq)
                else (date_trunc('quarter', l.posting_date) + interval '3 months')::date - 1 end as pend,
           l.debit, l.credit from l),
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

  -- ----- A favor de la empresa -----
  select jsonb_agg(jsonb_build_object('cuenta', q.acc, 'concepto', case q.acc when '4700' then case when p_en then v_vat || ' to offset' else v_vat || ' a compensar' end
             when '4709' then case when p_en then 'refunds due' else 'devoluciones de impuestos' end else case when p_en then 'withholdings and payments on account' else 'retenciones y pagos a cuenta' end end, 'importe', q.a) order by q.acc) into v_favour
  from (select left(b.account_no, case when b.account_no like '473%' then 3 else 4 end) as acc, sum(b.debit_balance - b.credit_balance) as a from erp.trial_balance(p_company, p_year, null, p_date) b
        where b.account_no ~ '^(4700|4709|473)' group by 1 having sum(b.debit_balance - b.credit_balance) > 0) q;

  -- ----- El IGIC o el IVA, trimestre a trimestre: lo liquidado, lo que falta por liquidar y el que va por la mitad -----
  select jsonb_agg(jsonb_build_object('trimestre', format(case when p_en then 'Q%s %s' else '%sT %s' end, t.quarter, t.year), 'repercutido', t.output_tax, 'soportado', t.input_tax, 'compensado', t.carry_applied, 'resultado', t.final_result,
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
    || case when v_corp is not null and (v_corp ->> 'resultado')::numeric > 0 and v_c ->> 'status' <> 'posted' then format(case when p_en then ' The income tax of %s, calculated but not posted, comes to %s.' else ' Aparte, el impuesto sobre beneficios de %s está calculado y sin contabilizar: %s.' end, p_year, erp.chat_money((v_corp ->> 'resultado')::numeric, p_en)) else '' end
    || case when jsonb_array_length(v_missing) > 0 then format(case when p_en then ' Still to be settled, %s: %s.' else ' Falta por liquidar, de %s: %s.' end, v_vat,
         (select string_agg(format(case (x ->> 'resultado')::numeric > 0 when true then case when p_en then '%s, %s to pay until %s' else '%s, %s a pagar hasta el %s' end else case when p_en then '%s, %s to offset' else '%s, %s a compensar' end end,
            x ->> 'trimestre', erp.chat_money(abs((x ->> 'resultado')::numeric), p_en), to_char((x ->> 'ultimo_dia')::date, 'DD/MM/YYYY')), '; ' order by n) from jsonb_array_elements(v_missing) with ordinality z(x, n))) else '' end;

  return jsonb_strip_nulls(jsonb_build_object('hasta', p_date, 'en_una_frase', v_phrase, 'deuda_total', v_total, 'fuera_de_plazo', nullif(v_late, 0), 'a_favor', v_favour,
    'plazos', case when p_en then 'ultimo_dia is the quarterly deadline without direct debit. If it is not a working day, it moves to the next one.' else 'ultimo_dia es el plazo de quien presenta por trimestres y sin domiciliar. Si cae en día inhábil, pasa al siguiente hábil.' end,
    'filas', v_rows, 'liquidaciones_' || lower(v_type), v_set, 'sin_liquidar', nullif(v_missing, '[]'::jsonb), 'trimestre_en_curso', v_open, 'impuesto_sobre_beneficios', v_corp,
    'fuente', case when p_en then 'Taxes calculated by the ERP, ' else 'Impuestos calculados por el ERP, ' end || v_day, 'pantalla', 'settlement'));
end $$;

revoke all on function erp.tax_due_date(text, date), erp.chat_taxes(uuid, int, date, boolean), erp.chat_money(numeric, boolean) from public, anon, authenticated;

-- ---------- 3. Las consultas del chat (la 0153, con una más) ----------
create or replace function erp.chat_tool(p_company uuid, p_year int, p_tool text, p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  a jsonb := coalesce(p_args, '{}'::jsonb);
  en boolean := coalesce(p_args ->> 'idioma', '') = 'en';
  fy record; r jsonb; f jsonb; v_k text; v_d date; v_desde date; v_hasta date; v_cuenta text; v_limite int; v_texto text; v_tipo text;
  v_n int; v_len int; v_unica text; v_prev boolean; v_nota text; v_card erp.pgc_cards%rowtype; v_name text;
begin
  if p_company is null or not coalesce(erp.can_read(p_company), false) or not coalesce(erp.ai_allowed(p_company), false) then
    raise exception 'chat_denied'; end if;
  if p_tool is null or p_tool not in ('contexto', 'explicar_cuenta', 'saldo_cuenta', 'mayor_cuenta', 'estado_financiero', 'ratios', 'flash_del_dia', 'buscar_asientos', 'real_contra_presupuesto', 'impuestos') then
    raise exception 'chat_unknown_tool'; end if;
  if jsonb_typeof(a) <> 'object' then raise exception 'chat_bad_args' using detail = 'args: object'; end if;
  select y.year::int as year, y.starting_date, y.ending_date, y.status into fy from erp.fiscal_years y where y.company_id = p_company and y.year = p_year;
  if fy.year is null then raise exception 'chat_bad_args' using detail = 'ejercicio: ' || coalesce(p_year::text, '—'); end if;

  -- ----- Lo que llega del modelo no es de fiar: se comprueba todo -----
  foreach v_k in array array['fecha', 'desde', 'hasta'] loop
    if nullif(a ->> v_k, '') is not null then
      if a ->> v_k !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'chat_bad_args' using detail = v_k || ': AAAA-MM-DD'; end if;
      begin v_d := (a ->> v_k)::date;
      exception when others then raise exception 'chat_bad_args' using detail = v_k || ': AAAA-MM-DD'; end;
      if v_d not between fy.starting_date and fy.ending_date then
        raise exception 'chat_bad_args' using detail = format('%s: %s … %s', v_k, fy.starting_date, fy.ending_date); end if;
    end if;
  end loop;
  v_d := nullif(a ->> 'fecha', '')::date; v_desde := nullif(a ->> 'desde', '')::date; v_hasta := nullif(a ->> 'hasta', '')::date;
  if v_desde > v_hasta then raise exception 'chat_bad_args' using detail = 'desde > hasta'; end if;
  if p_tool in ('explicar_cuenta', 'saldo_cuenta', 'mayor_cuenta') then
    v_cuenta := a ->> 'cuenta';
    if coalesce(v_cuenta, '') !~ (case p_tool when 'explicar_cuenta' then '^[0-9]{3,4}$' else '^[0-9]{1,10}$' end) then
      raise exception 'chat_bad_args' using detail = case p_tool when 'explicar_cuenta' then 'cuenta: 3-4 cifras' else 'cuenta: 1-10 cifras' end; end if;
  end if;
  if p_tool in ('mayor_cuenta', 'buscar_asientos') then
    v_n := case p_tool when 'mayor_cuenta' then 30 else 20 end;
    if nullif(a ->> 'limite', '') is null then v_limite := v_n;
    elsif a ->> 'limite' !~ '^[0-9]{1,4}$' or (a ->> 'limite')::int not between 1 and v_n then
      raise exception 'chat_bad_args' using detail = 'limite: 1-' || v_n;
    else v_limite := (a ->> 'limite')::int; end if;
  end if;

  case p_tool
  when 'contexto' then
    select jsonb_build_object('empresa', c.name, 'actividad', c.industry, 'impuesto', case c.tax_territory when 'canary_islands' then 'IGIC' else 'IVA' end,
             'ejercicio', fy.year, 'desde', fy.starting_date, 'hasta', fy.ending_date, 'cerrado', fy.status <> 'open',
             'ultimo_asiento', (select max(e.posting_date) from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id
                                where e.company_id = p_company and y.year = p_year and e.status = 'posted' and e.entry_type = 'normal'),
             'dia_flash', erp.flash_default_date(p_company),
             'ejercicios', (select jsonb_agg(jsonb_build_object('ejercicio', y.year, 'desde', y.starting_date, 'hasta', y.ending_date) order by y.year)
                            from erp.fiscal_years y where y.company_id = p_company),
             'fuente', case when en then 'Company data' else 'Ficha de la empresa' end, 'pantalla', '') into r
    from erp.companies c where c.id = p_company;

  when 'explicar_cuenta' then
    select * into v_card from erp.pgc_cards k where k.code in (v_cuenta, left(v_cuenta, 3)) order by length(k.code) desc limit 1;
    v_name := coalesce(case when en then (select t.name_en from erp.coa_template t where t.account_no = v_cuenta) end,
                       (select g.name from erp.pgc_accounts g where g.account = v_cuenta), (select t.name from erp.coa_template t where t.account_no = v_cuenta));
    if v_name is null and v_card.code is distinct from v_cuenta then raise exception 'chat_bad_args' using detail = 'cuenta: no está en el PGC PYMES'; end if;
    r := jsonb_strip_nulls(jsonb_build_object('cuenta', v_cuenta, 'nombre', v_name,
      'grupo', (select s.grp || ' ' || s.name from erp.pgc_groups s where s.grp = left(v_cuenta, 1)),
      'subgrupo', (select s.subgroup || ' ' || s.name from erp.pgc_subgroups s where s.subgroup = left(v_cuenta, 2)),
      'para_que_sirve', v_card.usage, 'al_debe', v_card.debits, 'al_haber', v_card.credits, 'saldo_normal', v_card.balance, 'ojo', nullif(v_card.warning, ''),
      'en_las_cuentas_anuales', (select jsonb_agg(distinct l) from erp.pgc_accounts g, jsonb_array_elements_text(g.statement_lines) l where g.account like v_cuenta || '%'),
      'validacion', case when v_card.code is not null and not v_card.validated then case when en then 'pending validation' else 'pendiente de validar' end end,
      'fuente', case when en then 'Chart of accounts card ' else 'Ficha del plan contable, cuenta ' end || v_cuenta, 'pantalla', 'pgc/' || v_cuenta));
    -- los números de norma no salen nunca por el chat
    r := regexp_replace(regexp_replace(r::text, '\s*\([^()]*NRV[^()]*\)', '', 'g'), '(la )?NRV\s*\d+\S*', 'el PGC', 'g')::jsonb;

  when 'saldo_cuenta' then
    select count(*), coalesce(jsonb_agg(jsonb_build_object('cuenta', t.account_no, 'nombre', case when en then coalesce(t.name_en, t.name) else t.name end,
             'saldo', abs(t.s), 'lado', case when t.s > 0 then 'deudor' when t.s < 0 then 'acreedor' else 'cero' end) order by abs(t.s) desc, t.account_no) , '[]'::jsonb),
           jsonb_build_object('debe', coalesce(sum(t.total_debit), 0), 'haber', coalesce(sum(t.total_credit), 0),
             'saldo', abs(coalesce(sum(t.s), 0)), 'lado', case when sum(t.s) > 0 then 'deudor' when sum(t.s) < 0 then 'acreedor' else 'cero' end)
             || case when sum(t.debit_balance) > 0 and sum(t.credit_balance) > 0 then
                  jsonb_build_object('suma_saldos_deudores', sum(t.debit_balance), 'suma_saldos_acreedores', sum(t.credit_balance)) else '{}'::jsonb end,
           case when count(*) = 1 then min(t.account_no) end
      into v_n, f, r, v_unica
    from (select b.*, b.debit_balance - b.credit_balance as s from erp.trial_balance(p_company, p_year, null, v_d) b where b.account_no like v_cuenta || '%') t;
    v_name := coalesce((select case when en then coalesce(g.name_en, g.name) else g.name end from erp.gl_accounts g where g.company_id = p_company and g.account_no = v_cuenta),
      case when en then (select t.name_en from erp.coa_template t where t.account_no = v_cuenta) end, (select t.name from erp.coa_template t where t.account_no = v_cuenta),
      (select g.name from erp.pgc_accounts g where g.account = v_cuenta), (select s.name from erp.pgc_subgroups s where s.subgroup = v_cuenta), (select s.name from erp.pgc_groups s where s.grp = v_cuenta));
    v_nota := case when v_n = 0 and v_name is null then case when en then 'This account does not exist in the company. Try fewer digits.' else 'Esa cuenta no existe en la empresa. Prueba con menos cifras.' end
      when v_n = 0 then case when en then 'No entries in this account up to that date.' else 'Esta cuenta no tiene movimientos hasta esa fecha.' end
      when left(v_cuenta, 1) in ('6', '7') and exists (select 1 from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id
             where e.company_id = p_company and y.year = p_year and e.status = 'posted' and e.entry_type = 'closing_pl' and e.posting_date <= coalesce(v_d, fy.ending_date))
        then case when en then 'The year is closed: the closing entry sets income and expenses to zero. For the figure of the year use estado_financiero with tipo pyg, or a date before the closing.'
             else 'El ejercicio está regularizado: el asiento de cierre deja a cero los ingresos y los gastos. Para la cifra del año, usa estado_financiero con tipo pyg o una fecha anterior al cierre.' end end;
    r := jsonb_strip_nulls(jsonb_build_object('cuenta', v_cuenta, 'nombre', v_name, 'hasta', coalesce(v_d, fy.ending_date)) || r || jsonb_build_object(
      'saldo_normal', (select k.balance from erp.pgc_cards k where k.code in (left(v_cuenta, 4), left(v_cuenta, 3)) order by length(k.code) desc limit 1),
      'nota', v_nota, 'cuentas', v_n, 'filas', case when v_unica = v_cuenta then null else f end,
      'fuente', format(case when en then 'Trial balance, account %s, %s' else 'Sumas y saldos, cuenta %s, %s' end, v_cuenta, coalesce(to_char(v_d, 'DD/MM/YYYY'), p_year::text)),
      'pantalla', coalesce('reports/mayor/' || v_unica || '/' || p_year, 'reports')));

  when 'mayor_cuenta' then
    select count(*), case when count(*) = 1 then min(g.account_no) end into v_n, v_unica from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no like v_cuenta || '%'
      and exists (select 1 from erp.journal_lines l where l.company_id = p_company and l.gl_account_id = g.id);
    if v_n > 40 then raise exception 'chat_bad_args' using detail = 'cuenta: más cifras (hay ' || v_n || ' cuentas)'; end if;
    with m as materialized (
      select g.account_no, g.name, l.posting_date, l.entry_no, l.document_no, l.description, l.debit, l.credit, l.ord
      from erp.gl_accounts g, lateral erp.general_ledger(p_company, p_year, g.account_no, v_hasta) with ordinality l(posting_date, entry_no, document_no, description, debit, credit, running_balance, ord)
      where g.company_id = p_company and g.account_type = 'posting' and g.account_no like v_cuenta || '%'
        and exists (select 1 from erp.journal_lines x where x.company_id = p_company and x.gl_account_id = g.id)),
    p as (select * from m where v_desde is null or m.posting_date >= v_desde),
    u as (select * from p order by p.posting_date desc, p.entry_no desc nulls first, p.account_no, p.ord desc limit v_limite)
    select (select count(*) from p), jsonb_build_object('saldo_inicial', (select coalesce(sum(m.debit - m.credit), 0) from m where m.posting_date < v_desde),
             'debe', (select coalesce(sum(p.debit), 0) from p), 'haber', (select coalesce(sum(p.credit), 0) from p),
             'saldo_final', (select coalesce(sum(m.debit - m.credit), 0) from m)),
           coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('fecha', u.posting_date, 'asiento', u.entry_no, 'cuenta', nullif(u.account_no, v_cuenta), 'documento', nullif(u.document_no, ''),
             'concepto', left(u.description, 120), 'debe', nullif(u.debit, 0), 'haber', nullif(u.credit, 0))) order by u.posting_date desc, u.entry_no desc nulls first, u.account_no, u.ord desc) from u), '[]'::jsonb)
      into v_n, r, f;
    v_nota := case when exists (select 1 from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id
             where e.company_id = p_company and y.year = p_year and e.status = 'posted' and e.entry_type in ('closing', 'closing_pl') and e.posting_date <= coalesce(v_hasta, fy.ending_date))
      then case when en then 'It includes the year-end closing entries, which leave accounts at zero.' else 'Incluye los asientos de cierre del ejercicio, que dejan las cuentas a cero.' end end;
    r := jsonb_strip_nulls(jsonb_build_object('cuenta', v_cuenta, 'nombre', coalesce((select g.name from erp.gl_accounts g where g.company_id = p_company and g.account_no = v_cuenta),
        (select t.name from erp.coa_template t where t.account_no = v_cuenta), (select g.name from erp.pgc_accounts g where g.account = v_cuenta)),
      'desde', coalesce(v_desde, fy.starting_date), 'hasta', coalesce(v_hasta, fy.ending_date)) || r || jsonb_build_object(
      'saldos', case when en then 'positive = debit, negative = credit' else 'positivo = deudor, negativo = acreedor' end, 'movimientos', v_n, 'orden', case when en then 'newest first' else 'del más nuevo al más antiguo' end,
      'nota', v_nota, 'filas', f, 'truncated', case when v_n > jsonb_array_length(f) then true end,
      'fuente', format(case when en then 'General ledger, account %s, %s' else 'Libro mayor, cuenta %s, %s' end, v_cuenta, p_year),
      'pantalla', coalesce('reports/mayor/' || v_unica || '/' || p_year, 'reports')));

  when 'estado_financiero' then
    v_tipo := a ->> 'tipo';
    if v_tipo is null or v_tipo not in ('balance', 'pyg') then raise exception 'chat_bad_args' using detail = 'tipo: balance, pyg'; end if;
    v_prev := exists (select 1 from erp.fiscal_years y where y.company_id = p_company and y.year = p_year - 1);
    -- si hubiera más de 40 líneas, primero se quitan las de más detalle
    with s as (select x.*, row_number() over (order by x.level, x.sort) as orden from erp.financial_statement(p_company, p_year, v_tipo, v_d) x
               where x.amount <> 0 or (v_prev and coalesce(x.amount_prev, 0) <> 0))
    select (select count(*) from s), coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('linea', case when en then coalesce(s.label_en, s.label) else s.label end, 'nivel', s.level,
             'importe', s.amount, 'anterior', case when v_prev then s.amount_prev end)) order by s.sort), '[]'::jsonb) into v_n, f
    from s where s.orden <= 40;
    r := jsonb_strip_nulls(jsonb_build_object('estado', v_tipo, 'ejercicio', p_year, 'hasta', coalesce(v_d, fy.ending_date), 'modelo', 'PYMES',
      'ejercicio_anterior', case when v_prev then p_year - 1 end,
      'nota', case when not v_prev then case when en then 'There is no previous year in this company.' else 'Esta empresa no tiene ejercicio anterior.' end end,
      'filas', f, 'truncated', case when v_n > 40 then true end,
      'fuente', case v_tipo when 'balance' then case when en then 'Balance sheet, ' else 'Balance de situación, ' end else case when en then 'Income statement, ' else 'Cuenta de resultados, ' end end
        || coalesce(to_char(v_d, 'DD/MM/YYYY'), p_year::text),
      'pantalla', v_tipo || '/' || coalesce(v_d::text, p_year::text)));

  when 'ratios' then
    v_prev := exists (select 1 from erp.fiscal_years y where y.company_id = p_company and y.year = p_year - 1);
    select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('ratio', case when en then x.label_en else x.label end, 'valor', erp.ai_ratio_value(x.value, x.unit),
             'unidad', case x.unit when 'pct' then '%' when 'eur' then '€' when 'days' then case when en then 'days' else 'días' end end,
             'anterior', case when v_prev then erp.ai_ratio_value(x.value_prev, x.unit) end, 'formula', case when en then x.formula_en else x.formula end,
             'numerador', case when x.unit <> 'days' and x.den is not null then x.num end, 'denominador', case when x.unit <> 'days' then x.den end,   -- en días el numerador lleva ya × 365
             'minimo', erp.ai_ratio_value(x.ref_min, x.unit), 'maximo', erp.ai_ratio_value(x.ref_max, x.unit),
             'estado', case x.status when 'ok' then case when en then 'in range' else 'en zona' end when 'low' then case when en then 'low' else 'bajo' end when 'high' then case when en then 'high' else 'alto' end end)) order by x.sort), '[]'::jsonb)
      into f from erp.financial_ratios(p_company, p_year) x;
    r := jsonb_strip_nulls(jsonb_build_object('ejercicio', p_year, 'nota', case when en then 'minimo and maximo are a general guide, not a rule.' else 'minimo y maximo son una guía general, no una norma.' end, 'filas', f,
      'fuente', 'Ratios, ' || p_year, 'pantalla', 'ratios/' || p_year));

  when 'flash_del_dia' then
    v_d := coalesce(v_d, erp.flash_default_date(p_company));
    begin
      f := erp.daily_flash(p_company, v_d);
      v_nota := null;
    exception when raise_exception then f := null; v_nota := sqlerrm; end;   -- sin plan o sin días de trabajo: se dice, no falla
    if f is null or jsonb_typeof(f -> 'metrics') is distinct from 'array' then
      r := jsonb_build_object('fecha', v_d, 'sin_datos', true, 'motivo', coalesce(v_nota, case when en then 'There is no daily plan.' else 'No hay plan diario.' end));
    else
      r := erp.flash_cascade(p_company, v_d);
      select jsonb_build_object('fecha', v_d, 'datos_hasta', f -> 'data_date', 'dias_hechos', f #> '{days,done}', 'dias_que_quedan', f #> '{days,left}',
               'como_leerlo', case when en then 'avance = % of the plan to date; causes in euros' else 'avance = % del plan hasta ayer (o del mes, si no hay ritmo); causas en euros' end,
               'filas', coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                 'medida', case when en then m.v ->> 'label_en' else case m.v ->> 'metric' when 'boxes' then 'Cajas de ' when 'sales' then 'Ventas de ' when 'shrinkage' then 'Mermas de ' when 'orders' then 'Pedidos: '
                             when 'return_rate' then 'Devoluciones: ' when 'grade_hours' then 'Horas: ' when 'realization' then 'Cobrado sobre la tarifa: ' when 'expected_cost' then 'Coste previsto: '
                             when 'incurred' then 'Gastado hasta ahora: ' else '' end || (m.v ->> 'label') end,
                 'unidad', case m.v ->> 'unit' when 'box' then 'cajas' when 'night' then 'noches' when 'order' then 'pedidos' when 'ticket' then 'tiques' when 'unit' then 'uds.' when 'pct' then '%'
                             when 'eur' then '€' when 'eur_unit' then '€' else m.v ->> 'unit' end,
                 'semaforo', case m.v ->> 'light' when 'red' then 'rojo' when 'amber' then 'ámbar' when 'green' then 'verde' else 'sin datos' end,
                 'es_coste', case when m.v ->> 'direction' = 'down' then true end,
                 'plan_mes', round((m.v ->> 'plan')::numeric, 2), 'real', round((m.v ->> 'actual')::numeric, 2), 'plan_hasta_ayer', m.v #> '{pace,to_date}', 'avance', m.v -> 'ratio',
                 'ritmo_al_dia', m.v #> '{pace,pace}', 'necesario_al_dia', m.v #> '{pace,needed}', 'fin_de_mes_a_este_ritmo', m.v #> '{pace,at_pace}',
                 'causas', (select jsonb_agg(jsonb_build_object('causa', case k.v ->> 'cause' when 'volume' then 'volumen' when 'sale_price' then 'precio de venta' when 'productivity' then 'productividad'
                                when 'rate' then 'tarifa' when 'quantity' then 'cantidad' when 'price' then 'precio' when 'spending' then 'gasto' when 'spent' then 'gastado' when 'committed' then 'comprometido'
                                when 'month_plan' then 'plan del mes' when 'tickets' then 'número de tiques' when 'ticket_value' then 'tique medio' when 'discount' then 'descuento' when 'revision' then 'revisión del coste'
                                when 'rhythm' then 'ritmo de la obra' when 'customer' then 'cliente' else k.v ->> 'cause' end, 'euros', k.v -> 'amount') order by k.n)
                            from jsonb_array_elements(r -> 'metrics') c, jsonb_array_elements(c -> 'causes') with ordinality k(v, n)
                            where c ->> 'metric' = m.v ->> 'metric' and c ->> 'item' = m.v ->> 'item' and (k.v ->> 'amount')::numeric <> 0 and m.v ->> 'light' in ('red', 'amber') and k.n <= 5))) order by m.n), '[]'::jsonb)) into r
      from jsonb_array_elements(f -> 'metrics') with ordinality m(v, n);
    end if;
    r := r || jsonb_build_object('fuente', case when en then 'Today, ' else 'Hoy (flash), ' end || to_char(v_d, 'DD/MM/YYYY'), 'pantalla', 'today/' || v_d);

  when 'real_contra_presupuesto' then   -- v1.16.0 · ADR 0128
    if nullif(a ->> 'mes', '') is not null then
      if a ->> 'mes' !~ '^\d{4}-(0[1-9]|1[0-2])$' then raise exception 'chat_bad_args' using detail = 'mes: AAAA-MM'; end if;
      v_d := (a ->> 'mes' || '-01')::date;
      if v_d not between date_trunc('month', fy.starting_date)::date and fy.ending_date then
        raise exception 'chat_bad_args' using detail = format('mes: %s … %s', to_char(fy.starting_date, 'YYYY-MM'), to_char(fy.ending_date, 'YYYY-MM')); end if;
    else
      -- sin mes, el que abre la pantalla; si es de otro ejercicio, el último del que se pide
      v_d := erp.usali_month(p_company, null);
      if v_d not between date_trunc('month', fy.starting_date)::date and fy.ending_date then v_d := date_trunc('month', fy.ending_date)::date; end if;
    end if;
    v_tipo := coalesce(nullif(a ->> 'periodo', ''), 'mes');
    if v_tipo not in ('mes', 'acumulado') then raise exception 'chat_bad_args' using detail = 'periodo: mes, acumulado'; end if;
    r := erp.chat_departments(p_company, v_d, v_tipo = 'acumulado', en);

  when 'buscar_asientos' then
    v_texto := btrim(coalesce(a ->> 'texto', ''));
    if length(v_texto) not between 2 and 60 then raise exception 'chat_bad_args' using detail = 'texto: 2-60'; end if;
    -- sin distinguir tildes ni mayúsculas; «%» y «_» son letras normales
    v_k := '%' || replace(replace(replace(translate(lower(v_texto), 'áéíóúü', 'aeiouu'), '\', '\\'), '%', '\%'), '_', '\_') || '%';
    -- da lo mismo que entries_list (lo comprueba la fase 133), pero primero filtra y solo suma las líneas de lo que enseña: con 43.000
    -- asientos, entries_list entera tarda casi 4 segundos
    with e as materialized (select j.id, j.entry_no, j.posting_date, j.description, j.document_no from erp.journal_entries j
      where j.company_id = p_company and j.status = 'posted' and j.posting_date between coalesce(v_desde, fy.starting_date) and coalesce(v_hasta, fy.ending_date)
        and translate(lower(coalesce(j.description, '') || ' ' || coalesce(j.document_no, '')), 'áéíóúü', 'aeiouu') like v_k)
    select (select count(*) from e), coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('asiento', u.entry_no, 'fecha', u.posting_date, 'concepto', left(u.description, 140), 'documento', nullif(u.document_no, ''),
             'importe', (select sum(l.debit) from erp.journal_lines l where l.entry_id = u.id))) order by u.posting_date desc, u.entry_no desc), '[]'::jsonb) into v_n, f
    from (select * from e order by e.posting_date desc, e.entry_no desc limit v_limite) u;
    r := jsonb_strip_nulls(jsonb_build_object('texto', v_texto, 'desde', coalesce(v_desde, fy.starting_date), 'hasta', coalesce(v_hasta, fy.ending_date), 'encontrados', v_n, 'filas', f,
      'truncated', case when v_n > jsonb_array_length(f) then true end,
      'fuente', case when en then 'Journal entries, ' else 'Asientos, ' end || p_year, 'pantalla', 'entries'));
  when 'impuestos' then
    -- sin fecha, el último día con asientos y no el fin del ejercicio: si el año va por la mitad, lo que aún está en plazo saldría vencido
    v_d := coalesce(v_d, (select max(e.posting_date) from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id
                          where e.company_id = p_company and y.year = p_year and e.status = 'posted'), fy.starting_date);
    r := erp.chat_taxes(p_company, p_year, v_d, en);
  end case;

  -- ----- Lo que no cabe se recorta por el final, y se dice -----
  if jsonb_typeof(r -> 'filas') = 'array' then
    v_len := length((r - 'filas')::text) + 30;
    select coalesce(jsonb_agg(x.v order by x.n), '[]'::jsonb) into f
    from (select t.v, t.n, sum(length(t.v::text) + 2) over (order by t.n) as acumulado from jsonb_array_elements(r -> 'filas') with ordinality t(v, n)) x
    where x.n <= 40 and x.acumulado <= 6000 - v_len;
    if jsonb_array_length(f) < jsonb_array_length(r -> 'filas') then r := r || jsonb_build_object('truncated', true); end if;
    r := jsonb_set(r, '{filas}', f);
  end if;
  return r;
end $$;

comment on function erp.chat_tool(uuid, int, text, jsonb) is 'Las consultas de solo lectura del chat «Pregúntale a tu empresa» (v1.14.0, ADR 0126; v1.16.0, ADR 0128)';
revoke all on function erp.chat_tool(uuid, int, text, jsonb) from public, anon;
grant execute on function erp.chat_tool(uuid, int, text, jsonb) to authenticated;
