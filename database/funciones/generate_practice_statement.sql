-- =====================================================================
-- erp.generate_practice_statement · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0105_bank_reconciliation 0140_delete_with_condition   →   la vigente es la de 0140_delete_with_condition
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.generate_practice_statement(p_company uuid, p_account_no text, p_from date, p_to date, p_seed integer DEFAULT NULL::integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_acc   erp.gl_accounts;
  v_id    uuid;
  v_seed  int := coalesce(p_seed, 1 + floor(random() * 9999)::int);
  v_open  numeric;
  v_diff  int := 0;
  v_n     int := 0;
  r       record;
  v_skip  uuid[] := '{}';
  v_typo  uuid;
  v_amt   numeric;
  v_s     text;
  v_inv   record;
begin
  if not erp.can_write(p_company) then raise exception 'No permission to change this company'; end if;
  select g.* into v_acc from erp.gl_accounts g join erp.cash_accounts ca on ca.gl_account_id = g.id
  where g.company_id = p_company and g.account_no = p_account_no and ca.kind = 'bank' and ca.active;
  if not found then raise exception 'Choose an open bank account (572-575)'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a valid period'; end if;
  perform erp.check_statement_period(v_acc.id, p_from, p_to);
  perform setseed(((v_seed % 10000) / 10000.0) - 0.5);
  v_open := erp.statement_opening(v_acc.id, p_from);

  insert into erp.bank_statements (company_id, gl_account_id, period_from, period_to, opening_balance, closing_balance,
                                   source, seed)
  values (p_company, v_acc.id, p_from, p_to, v_open, v_open, 'practice', v_seed) returning id into v_id;

  -- Los apuntes del período (cobros y pagos que el banco también tiene)
  create temp table if not exists pg_temp.gen (jl uuid, d date, amount numeric, descr text, carry boolean) on commit drop;
  delete from pg_temp.gen where true;   -- v1.0.1: la API de Supabase rechaza un borrado sin condición
  insert into pg_temp.gen
  select jl.id, e.posting_date, (jl.debit - jl.credit), coalesce(nullif(jl.description, ''), e.description), false
  from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
  where jl.gl_account_id = v_acc.id and e.status = 'posted' and e.entry_type not in ('closing', 'closing_pl')
    and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
    and e.posting_date between p_from and p_to;
  -- y lo que quedó en tránsito en la conciliación anterior: llega al banco el primer día del período
  insert into pg_temp.gen
  select l.journal_line_id, p_from, l.amount, l.description, true from erp.statement_ledger(v_id) l
  where l.posting_date < p_from and l.match_id is null;

  -- 1 · Tránsito: el último pago de los 5 últimos días no ha llegado al banco
  select array_agg(jl) into v_skip from (
    select jl from pg_temp.gen where amount < 0 and d > p_to - 5 and not carry order by d desc, amount limit 1) x;
  v_skip := coalesce(v_skip, '{}');
  v_diff := v_diff + coalesce(array_length(v_skip, 1), 0);

  -- 2 · Error de transcripción en la contabilidad: el banco tiene el importe de verdad, con dos cifras seguidas
  --     cambiadas y más pequeño (2.140 apuntado, 2.104 en el banco: la diferencia, 36, es múltiplo de 9)
  for r in select * from pg_temp.gen where not (jl = any (v_skip)) and not carry and abs(amount) >= 100 order by random() loop
    v_s := floor(abs(r.amount))::bigint::text;
    for i in 2 .. length(v_s) - 1 loop
      if substr(v_s, i, 1) > substr(v_s, i + 1, 1) then
        v_typo := r.jl;
        v_amt := sign(r.amount) * ((left(v_s, i - 1) || substr(v_s, i + 1, 1) || substr(v_s, i, 1) || substr(v_s, i + 2))::numeric
                                   + (abs(r.amount) - floor(abs(r.amount))));
        exit;
      end if;
    end loop;
    if v_typo is not null then v_diff := v_diff + 1; exit; end if;
  end loop;

  -- Las líneas que el banco comparte con la contabilidad (fecha valor 0-2 días después)
  for r in select * from pg_temp.gen where not (jl = any (v_skip)) order by d, amount loop
    v_n := v_n + 1;
    insert into erp.bank_statement_lines (company_id, statement_id, line_no, booking_date, value_date, concept, amount)
    values (p_company, v_id, v_n, r.d, r.d + floor(random() * 3)::int,
            left(case when r.amount > 0 then 'Abono · ' else 'Cargo · ' end || coalesce(r.descr, ''), 120),
            case when r.jl = v_typo then v_amt else r.amount end);
  end loop;

  -- 3 · Lo que el banco tiene y la contabilidad no: comisión, intereses y un cobro sin registrar
  v_n := v_n + 1;
  insert into erp.bank_statement_lines (company_id, statement_id, line_no, booking_date, value_date, concept, amount)
  values (p_company, v_id, v_n, p_to, p_to, 'Comisión de mantenimiento', -(12 + floor(random() * 19))::numeric);
  v_n := v_n + 1;
  insert into erp.bank_statement_lines (company_id, statement_id, line_no, booking_date, value_date, concept, amount)
  values (p_company, v_id, v_n, p_to, p_to, 'Liquidación de intereses (neto)', round((1 + random() * 4)::numeric, 2));
  v_diff := v_diff + 2;
  select o.invoice_id, o.pending, coalesce(o.external_document_no, o.invoice_no) as doc, o.partner_name into v_inv
  from erp.open_items(p_company, p_to) o
  where o.invoice_type = 'sale' and o.pending > 0.005 order by random() limit 1;
  if found then
    v_n := v_n + 1;
    insert into erp.bank_statement_lines (company_id, statement_id, line_no, booking_date, value_date, concept, amount, reference)
    values (p_company, v_id, v_n, greatest(p_from, p_to - 2), greatest(p_from, p_to - 2),
            left('Transferencia recibida · ' || coalesce(v_inv.partner_name, ''), 120), v_inv.pending, v_inv.doc);
    v_diff := v_diff + 1;
  end if;

  -- Ordenadas por fecha
  with o as (select id, row_number() over (order by booking_date, line_no) + 100000 as n from erp.bank_statement_lines where statement_id = v_id)
  update erp.bank_statement_lines l set line_no = o.n from o where o.id = l.id;
  update erp.bank_statement_lines set line_no = line_no - 100000 where statement_id = v_id;
  update erp.bank_statements s set hidden_differences = v_diff,
         closing_balance = v_open + coalesce((select sum(amount) from erp.bank_statement_lines where statement_id = v_id), 0)
  where s.id = v_id;
  return v_id;
end $function$
;
