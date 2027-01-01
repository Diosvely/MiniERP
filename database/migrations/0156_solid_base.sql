-- =====================================================================
-- 0156 · v1.21.1 · BASE SÓLIDA: lo que confirmó el contraste de la auditoría externa del Glosario (ADR 0132)
-- ---------------------------------------------------------------------
--   1. Provisiones: las de corto plazo y los excesos iban una cuenta por delante del cuadro del PGC.
--      Impuestos 5291 y 7951 (antes 5292 y 7952) · otras responsabilidades 5292 y 7952 (antes 5293 y 7953, que no existe).
--      Los asientos ya hechos no se tocan: solo cambia la cuenta de los nuevos.
--   2. Capital mínimo de una SA: es el art. 4.2 de la LSC (el mensaje decía 4.3).
--   3. Fuentes: los tipos del IGIC están en el Decreto Legislativo 1/2025 (la Ley 4/2012, arts. 50 a 61, está derogada);
--      entra el Reglamento de facturación. También en el caso de las salsas.
--   4. Glosario: textos corregidos y los 12 pendientes de validar, ampliados (siguen pendientes).
-- Lopi no cambia: ninguna de sus consultas lee nada de esto. Va después de la 0155. Pruebas: fases 40 y 138. Re-ejecutable.
-- Las filas salen de frontend/src (sources.js, glossary.js y ontology.js): los tests de la web vigilan que coincidan.
-- =====================================================================

-- ---------- 1. Provisiones ----------
create or replace function erp.provision_prefix(p_kind text, p_term text)
returns text language sql immutable as $$
  select case p_kind when 'taxes' then case p_term when 'long' then '141' else '5291' end
                     when 'liabilities' then case p_term when 'long' then '142' else '5292' end
                     else '4999' end;
$$;

-- La subcuenta …1 de siempre. Si es una de las que creó el ERP con el nombre cambiado (una 5292 o una 7952 «para impuestos»),
-- se queda como está, con sus apuntes, y las provisiones nuevas van a la …2.
create or replace function erp.provision_subaccount(p_company uuid, p_prefix text, p_name text)
returns uuid language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_id uuid := erp.adjust_account(p_company, p_prefix, p_name); v erp.gl_accounts; v_no text;
begin
  select * into v from erp.gl_accounts where id = v_id;
  if (p_prefix = '5292' and v.name = 'Provisión a corto plazo para impuestos')
     or (p_prefix = '7952' and v.name = 'Exceso de provisión para impuestos') then
    v_no := left(v.account_no, -1) || '2';
    select id into v_id from erp.gl_accounts where company_id = p_company and account_no = v_no;
    if v_id is null then v_id := erp.create_posting_account(p_company, v_no, p_name); end if;
  end if;
  return v_id;
end $$;
comment on function erp.provision_subaccount(uuid, text, text) is 'Posting account of a provision; skips the accounts created with swapped names before v1.21.1 (ADR 0132)';
revoke execute on function erp.provision_subaccount(uuid, text, text) from anon, public, authenticated;

create or replace function erp.provision_account(p_company uuid, p_kind text, p_term text)
returns uuid language sql security definer set search_path = erp, public as $$
  select erp.provision_subaccount(p_company, erp.provision_prefix(p_kind, p_term), case erp.provision_prefix(p_kind, p_term)
    when '141' then 'Provisión para impuestos' when '142' then 'Provisión para otras responsabilidades'
    when '5291' then 'Provisión a corto plazo para impuestos' when '5292' then 'Provisión a corto plazo para otras responsabilidades'
    else 'Provisión para otras operaciones comerciales' end);
$$;

create or replace function erp.provision_excess_account(p_company uuid, p_kind text)
returns uuid language sql security definer set search_path = erp, public as $$
  select erp.provision_subaccount(p_company, case p_kind when 'taxes' then '7951' when 'liabilities' then '7952' else '7954' end,
    case p_kind when 'taxes' then 'Exceso de provisión para impuestos' when 'liabilities' then 'Exceso de provisión para otras responsabilidades'
                else 'Exceso de provisión por operaciones comerciales' end);
$$;
comment on function erp.provision_excess_account(uuid, text) is 'Income account for the excess of a provision: 7951 taxes, 7952 other liabilities, 7954 trade (ADR 0132)';
revoke execute on function erp.provision_excess_account(uuid, text) from anon, public, authenticated;

CREATE OR REPLACE FUNCTION erp.create_provision(p jsonb)
 RETURNS TABLE(provision_id uuid, code text, entry_no integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_kind    text := p->>'kind';
  v_term    text := case when p->>'kind' = 'commercial' then 'short' else coalesce(p->>'term', 'long') end;
  v_date    date := (p->>'provision_date')::date;
  v_amount  numeric := round((p->>'amount')::numeric, 2);
  v_desc    text := btrim(coalesce(p->>'description', ''));
  v_exp     erp.gl_accounts;
  v_prov    erp.provisions;
  v_code    text;
  v_entry   uuid;
  v_no      int;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register provisions in this company'; end if;
  if v_kind is null or v_kind not in ('taxes', 'liabilities', 'commercial') then raise exception 'Invalid provision type: %', v_kind; end if;
  if v_term not in ('long', 'short') then raise exception 'Invalid provision term: %', v_term; end if;
  if v_desc = '' then raise exception 'The provision needs a description'; end if;
  if v_date is null then raise exception 'The provision date is required'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The amount must be greater than zero'; end if;

  if v_kind = 'commercial' then
    v_entry := erp.adjust_account(v_company, '6959', 'Dotación a la provisión para otras operaciones comerciales');
    select * into v_exp from erp.gl_accounts where id = v_entry;   -- (la función, fuera del where: crea la cuenta)
  else
    select * into v_exp from erp.gl_accounts
    where company_id = v_company and account_no = p->>'expense_account_no' and account_type = 'posting';
    if not found or left(v_exp.account_no, 1) <> '6' or left(v_exp.account_no, 2) in ('68', '69') then
      raise exception 'Choose the expense account by nature (group 6, not 68 or 69)';
    end if;
  end if;

  select 'PRV-' || lpad((count(*) + 1)::text, 4, '0') into v_code from erp.provisions x where x.company_id = v_company;
  insert into erp.provisions (company_id, code, kind, term, description, provision_account_id, expense_account_id, excess_account_id)
  values (v_company, v_code, v_kind, v_term, v_desc, erp.provision_account(v_company, v_kind, v_term), v_exp.id,
          erp.provision_excess_account(v_company, v_kind))
  returning * into v_prov;
  v_entry := erp.provision_post(v_company, v_date, 'Provisión ' || v_code || ' · ' || v_desc, jsonb_build_array(
    jsonb_build_object('account_id', v_exp.id, 'debit', v_amount, 'text', 'Dotación'),
    jsonb_build_object('account_id', v_prov.provision_account_id, 'credit', v_amount, 'text', 'Dotación')));
  v_no := erp.provision_add_movement(v_prov, 'allocation', v_date, 0, v_amount, v_entry);
  provision_id := v_prov.id; code := v_code; entry_no := v_no;
  return next;
end $function$;

-- Las provisiones vivas: su saldo se queda en la cuenta donde está; si algún día sobra dinero, el exceso irá a la cuenta buena
do $$ declare r record; begin
  for r in select pv.id, pv.company_id, pv.kind from erp.provisions pv join erp.gl_accounts g on g.id = pv.excess_account_id
           where pv.status = 'active' and ((pv.kind = 'taxes' and g.account_no like '7952%') or (pv.kind = 'liabilities' and g.account_no like '7953%')) loop
    update erp.provisions set excess_account_id = erp.provision_excess_account(r.company_id, r.kind) where id = r.id;
  end loop;
end $$;

-- Cuentas controladas: entra la 5291. La 5293 se queda, porque puede tener provisiones de antes
insert into erp.control_rules (account_prefix, modules, side, note, note_en) values
('5291', '{provisions}', 'both', 'Provisión a corto plazo para impuestos: la mueve el módulo de Provisiones.', 'Short-term provision for taxes: posted by the Provisions module.'),
('5292', '{provisions}', 'both', 'Provisión a corto plazo para otras responsabilidades: la mueve el módulo de Provisiones.', 'Short-term provision for other liabilities: posted by the Provisions module.'),
('5293', '{provisions}', 'both', 'Antes de la v1.21.1, el módulo de Provisiones llevaba aquí las responsabilidades a corto plazo. En el PGC es la del desmantelamiento del inmovilizado.', 'Before v1.21.1, the Provisions module posted short-term liabilities here. In the PGC it is for dismantling fixed assets.')
on conflict (account_prefix) do update set modules = excluded.modules, side = excluded.side, note = excluded.note, note_en = excluded.note_en;

update erp.audit_checks set
  why = replace(why, '5292, 5293 y 499', '5291, 5292 y 499'), why_en = replace(why_en, '5292, 5293 and 499', '5291, 5292 and 499')
where code = 'provisions_ledger';

-- La comprobación de Provisiones mira también la 5291 (el resto de la función no cambia)
CREATE OR REPLACE FUNCTION erp.run_audit_checks(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date)
 RETURNS TABLE(code text, sort integer, area text, status text, title text, title_en text, why text, why_en text, fix text, fix_en text, screen text, book numeric, ledger numeric, difference numeric, items integer, details jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_to     date := coalesce(p_to_date, (select f.ending_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year));
  v_type   text := (select case c.tax_territory when 'canary_islands' then 'IGIC' else 'VAT' end from erp.companies c where c.id = p_company);
  r        record;
  v_sev    text;
  v_prefix text;
  v_sign   int;
  v_err    boolean;
  v_book numeric; v_ledger numeric; v_items int; v_det jsonb;
  v_al     erp.audit_line[];   -- v0.52.3: los apuntes del ejercicio con su origen, calculados UNA vez para todas
  v_rules  jsonb;   -- v0.52.2: reglas de las cuentas controladas de la empresa
begin
  -- v0.52.3: el permiso, una vez (erp.can_report, como la seguridad fila a fila) y no en cada fila de cada consulta;
  -- todas las consultas de abajo filtran por la empresa
  if not erp.can_report(p_company) then return; end if;
  if v_type is null or v_to is null then return; end if;
  -- v0.52.4: solo los apuntes que usan las comprobaciones (cuentas 47, con impuesto y asientos manuales)
  select array_agg(x) into v_al from erp.audit_lines_checks(p_company, p_year, v_to) x;
  v_al := coalesce(v_al, '{}');     -- empresa o ejercicio que no existe (o no se puede ver)

  for r in select * from erp.audit_checks c order by c.sort loop
    v_book := null; v_ledger := null; v_items := 0; v_det := '[]'; v_sev := r.severity;

    if r.code in ('vat_input', 'vat_output') then
      -- 472 al Debe (soportado) · 477 al Haber (repercutido); sin liquidación ni prorrata
      v_prefix := case r.code when 'vat_input' then '472' else '477' end;
      v_sign   := case r.code when 'vat_input' then 1 else -1 end;
      select coalesce(sum(v_sign * (a.debit - a.credit)) filter (where a.source = 'invoice'), 0),
             coalesce(sum(v_sign * (a.debit - a.credit)), 0)
      into v_book, v_ledger
      from unnest(v_al) a
      where a.account_no like v_prefix || '%' and a.source not in ('settlement', 'pro_rata');
      -- Detalle: asientos manuales o importados (cada uno junto con su contraasiento: si se anularon, no salen)
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, sum(v_sign * (a.debit - a.credit)) as amount
        from unnest(v_al) a
        where a.account_no like v_prefix || '%' and a.source in ('manual', 'import')
        group by a.k, a.source having sum(a.debit - a.credit) <> 0
      ), n as (
        select g.*, e.entry_no, e.posting_date, row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'tax_quota' then
      -- v0.33.1: apuntes manuales o importados en 472 / 477 con base y tipo, cuya cuota no es base × tipo
      --   (tolerancia de 1 céntimo por redondeo; un asiento ya anulado no cuenta)
      with x as (
        select e.id as entry_id, e.entry_no, e.posting_date,
               case when e.import_batch_id is not null then 'import' else 'manual' end as source,
               g.account_no, l.tax_code, c.rate_pct, l.tax_base,
               abs(l.debit - l.credit) as amount, round(abs(l.tax_base) * c.rate_pct / 100, 2) as expected
        from erp.journal_lines l
        join erp.journal_entries e on e.id = l.entry_id
        join erp.fiscal_years fy on fy.id = e.fiscal_year_id
        join erp.gl_accounts g on g.id = l.gl_account_id
        join erp.tax_codes c on c.code = l.tax_code
        where e.company_id = p_company and fy.year = p_year and e.status = 'posted' and e.entry_type = 'normal'
          and l.company_id = p_company and g.company_id = p_company and fy.company_id = p_company   -- v0.52.3
          and e.posting_date <= v_to and e.reversal_of is null
          and not exists (select 1 from erp.journal_entries rv
                          where rv.reversal_of = e.id and rv.status = 'posted' and rv.posting_date <= v_to)
          and not exists (select 1 from erp.invoices i where i.entry_id = e.id)
          and (g.account_no like '472%' or g.account_no like '477%')
          and coalesce(l.tax_base, 0) <> 0
      ), n as (
        select x.*, row_number() over (order by x.posting_date, x.entry_no) as rn
        from x where abs(x.amount - x.expected) > 0.01
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.entry_id, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'tax_code', n.tax_code,
                                                   'rate_pct', n.rate_pct, 'tax_base', n.tax_base,
                                                   'amount', n.amount, 'expected', n.expected)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'withholdings' then
      -- Libro: retenciones practicadas en facturas recibidas (modelos 111 / 115)
      select coalesce(sum(w.withholding_amount), 0) into v_book
      from erp.v_withholding_register w
      where w.company_id = p_company and w.fiscal_year = p_year and w.side = 'withheld' and w.posting_date <= v_to;
      -- v0.38.0: más el IRPF de las nóminas (también va al modelo 111, casillas 01 a 03)
      v_book := v_book + coalesce((select sum(s.irpf) from erp.payslips s
                                   join erp.payroll_runs pr on pr.id = s.run_id
                                   join erp.journal_entries je on je.id = pr.entry_id
                                   join erp.fiscal_years f on f.id = je.fiscal_year_id
                                   where pr.company_id = p_company and pr.status = 'posted' and f.year = p_year and pr.period <= v_to), 0);
      -- Contabilidad: asientos que ABONAN la 4751 (las retenciones). Los que la cargan son el ingreso en Hacienda.
      -- Un contraasiento va con su original (por eso se agrupa por k y el signo es el del original).
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, sum(a.credit - a.debit) as amount,
               (select sum(l.credit - l.debit) from erp.journal_lines l join erp.gl_accounts ga on ga.id = l.gl_account_id
                where l.entry_id = a.k and ga.account_no like '4751%' and ga.account_no not like '47512%') as original
        from unnest(v_al) a
        where a.account_no like '4751%' and a.account_no not like '47512%'   -- v0.42.0: la 47512 (dividendos) va al modelo 123
        group by a.k, a.source
      ), n as (
        select g.*, e.entry_no, e.posting_date,
               row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
        where g.original > 0
      )
      select coalesce(sum(n.amount), 0),
             count(*) filter (where n.source in ('manual', 'import') and n.amount <> 0)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'amount', n.amount)
                                order by n.rn) filter (where n.source in ('manual', 'import') and n.amount <> 0), '[]')
      into v_ledger, v_items, v_det
      from n;

    elsif r.code = 'tax_forms_settlements' then
      -- v0.39.0 · el resultado de cada modelo trimestral (303 / 420, desde el libro registro) frente a su liquidación
      --   contabilizada (desde la contabilidad): un trimestre liquidado aceptando una diferencia
      with q as (
        select g.q, erp.quarter_end(p_year, g.q) as q_end,
               (select b.amount from erp.tax_form_boxes(p_company, p_year, g.q) b where b.box = case v_type when 'VAT' then '46' else '41' end) as form_result,
               (select s.output_tax - s.input_tax from erp.tax_settlements s where s.company_id = p_company and s.tax_type = v_type
                  and s.year = p_year and s.quarter = g.q and s.status = 'posted') as settled
        from generate_series(1, 4) g(q)
        where erp.quarter_end(p_year, g.q) <= v_to
      ), n as (   -- solo los trimestres liquidados (los que faltan por liquidar los avisa el asistente de cierre)
        select q.*, row_number() over (order by q.q) as rn from q
        where q.settled is not null and q.settled <> q.form_result
      )
      select (select coalesce(sum(form_result), 0) from q where settled is not null), (select coalesce(sum(settled), 0) from q), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('quarter', n.q, 'form', case v_type when 'VAT' then '303' else '420' end,
                                                   'form_result', n.form_result, 'settled', n.settled, 'amount', coalesce(n.settled, 0) - n.form_result)
                                order by n.rn), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'form347_missing_vat' then
      -- v0.39.0 · terceros que hay que declarar en el 347 (más de 3.005,06 € en el año) y no tienen NIF
      with n as (select f.*, row_number() over (order by f.partner_name) as rn from erp.form_347(p_company, p_year) f where f.missing_vat_no)
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('partner_id', n.partner_id, 'partner_name', n.partner_name, 'op_key', n.op_key,
                                                   'amount', n.total) order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'sources_review' then
      -- v0.39.0 · fuentes oficiales sin revisar en más de un año (las normas y las instrucciones cambian)
      with n as (select s.*, row_number() over (order by s.checked, s.key) as rn from erp.sources s where s.checked < current_date - interval '1 year')
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('key', n.key, 'name', n.title, 'issuer', n.issuer, 'checked', n.checked) order by n.rn), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'partners' then
      with x as (
        select 'purchase' as t, a.* from erp.aging(p_company, 'purchase', v_to) a
        union all
        select 'sale', a.* from erp.aging(p_company, 'sale', v_to) a
      ), d as (
        select x.*, row_number() over (order by abs(x.account_balance - x.total) desc, x.partner_name) as rn
        from x where x.account_balance <> x.total
      )
      select coalesce(sum(d.total), 0), coalesce(sum(d.account_balance), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('partner_id', d.partner_id, 'partner_name', d.partner_name,
                                                   'account_no', d.partner_account_no, 'invoice_type', d.t,
                                                   'pending', d.total, 'balance', d.account_balance,
                                                   'amount', d.account_balance - d.total)
                                order by d.rn) filter (where d.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from d;

    elsif r.code = 'anomalies' then
      select count(*)::int, bool_or(b.severity = 'error'),
             coalesce(jsonb_agg(jsonb_build_object('account_no', b.account_no, 'account_name', b.name, 'expected', b.expected,
                                                   'amount', b.balance, 'reclass_to', b.reclass_to, 'severity', b.severity,
                                                   'note', b.note, 'note_en', b.note_en)), '[]')
      into v_items, v_err, v_det
      from erp.balance_anomalies(p_company, p_year, null, v_to) b;
      if v_err then v_sev := 'error'; end if;
      v_det := coalesce((select jsonb_agg(j.d) from jsonb_array_elements(v_det) with ordinality j(d, n) where j.n <= 50), '[]');

    elsif r.code = 'tax_territory' then
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, min(a.tax_code) as tax_code, sum(a.debit - a.credit) as amount
        from unnest(v_al) a join erp.tax_codes c on c.code = a.tax_code
        where c.tax_type <> v_type
        group by a.k, a.source
        having count(*) filter (where a.entry_id = a.k) > count(*) filter (where a.entry_id <> a.k)  -- sin anular
      ), n as (
        select g.*, e.entry_no, e.posting_date, row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'tax_code', n.tax_code,
                                                   'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'controlled' then
      -- Manuales sin anular que tocan una cuenta controlada; no cuentan los vinculados a un pago (ya están conciliados)
      -- v0.52.2: en bloque (antes, erp.entry_controlled_lines asiento por asiento: 20 s con muchos asientos manuales).
      -- Las reglas de las cuentas de la empresa, en un mapa { cuenta: { modules, side } } (una búsqueda por cuenta), y
      -- cada asiento se queda con su primera línea (por su orden) que toca una cuenta controlada por el lado que controla.
      select coalesce(jsonb_object_agg(d.account_no, jsonb_build_object('modules', to_jsonb(x.modules), 'side', x.side)), '{}')
      into v_rules
      from (select g.account_no from erp.gl_accounts g where g.company_id = p_company) d
      cross join lateral erp.control_rule_for(d.account_no) x
      where x.account_prefix is not null and cardinality(x.modules) > 0;

      with m as (
        select distinct a.entry_id, a.entry_no, a.posting_date
        from unnest(v_al) a
        where a.source = 'manual' and a.entry_id = a.k
      ), hit as (
        select distinct on (m.entry_id) m.entry_id, m.entry_no, m.posting_date, g.account_no,
               v_rules -> g.account_no -> 'modules' as modules
        from m
        join erp.journal_lines l on l.entry_id = m.entry_id
        join erp.gl_accounts g on g.id = l.gl_account_id
        where v_rules ? g.account_no
          and (v_rules -> g.account_no ->> 'side' = 'both'
               or (v_rules -> g.account_no ->> 'side' = 'debit'  and coalesce(l.debit, 0) > 0)
               or (v_rules -> g.account_no ->> 'side' = 'credit' and coalesce(l.credit, 0) > 0))
          and not exists (select 1 from erp.journal_entries x
                          where x.reversal_of = m.entry_id and x.status = 'posted' and x.posting_date <= v_to)
          and not exists (select 1 from erp.payments py where py.entry_id = m.entry_id and py.linked and py.cancelled_on is null)
        order by m.entry_id, l.line_no
      ), n as (
        select hit.*, row_number() over (order by hit.posting_date, hit.entry_no) as rn from hit
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.entry_id, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'account_no', n.account_no, 'modules', n.modules)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'assets_ledger' then
      -- v0.35.0 · cada cuenta de inmovilizado (coste de los activos en uso) y de amortización acumulada (lo amortizado)
      --   frente a su saldo contable a la fecha (sin terrenos 210 / 220, que no tienen ficha amortizable)
      with f as (
        select a.asset_account_id as acc, sum(a.cost) as book from erp.fixed_assets a
        where a.company_id = p_company and (a.status = 'active' or a.disposal_date > v_to) and a.acquisition_date <= v_to
        group by 1
        union all
        select a.depreciation_account_id, -sum(d.amount) from erp.fixed_assets a
        join erp.asset_depreciations d on d.asset_id = a.id and d.period_end <= v_to
        where a.company_id = p_company and (a.status = 'active' or a.disposal_date > v_to)
        group by 1
        union all
        -- v0.37.0 · el deterioro (29x) frente al deterioro neto de las fichas
        select (select jl.gl_account_id from erp.journal_lines jl join erp.gl_accounts g2 on g2.id = jl.gl_account_id
                where jl.entry_id = ev.entry_id and g2.account_no like '29%' limit 1),
               -sum(case ev.kind when 'impairment' then ev.amount else -ev.amount end)
        from erp.asset_events ev join erp.fixed_assets a on a.id = ev.asset_id
        where ev.company_id = p_company and ev.kind in ('impairment', 'reversal') and ev.event_date <= v_to
          and (a.status = 'active' or a.disposal_date > v_to)
        group by 1
      ), l as (
        -- saldo acumulado a la fecha: todos los ejercicios, sin los asientos de cierre ni las aperturas del propio ERP
        -- (repetirían saldos); una apertura IMPORTADA sí cuenta
        select g.id as acc, sum(jl.debit - jl.credit) as ledger
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and (left(g.account_no, 2) in ('20', '21', '22', '28') or left(g.account_no, 3) in ('290', '291', '292'))
          and left(g.account_no, 3) not in ('210', '220')
        group by 1
      ), x as (
        select coalesce(f.acc, l.acc) as acc, coalesce(sum(f.book), 0) as book, coalesce(max(l.ledger), 0) as ledger
        from f full join l on l.acc = f.acc group by coalesce(f.acc, l.acc)
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'assets_pending' then
      -- v0.35.0 · activos con amortización pendiente hasta el último fin de mes de la fecha de corte
      -- (último fin de mes: la propia fecha si es fin de mes; si no, el del mes anterior)
      with c as (select (date_trunc('month', v_to + 1) - interval '1 day')::date as cut),
      p as (
        select a.id, a.code, a.name, a.start_date,
               erp.asset_depr_at(a.id, c.cut) - erp.asset_posted(a.id) as pending,
               (select max(d.period_end) from erp.asset_depreciations d where d.asset_id = a.id) as last_period
        from erp.fixed_assets a cross join c
        where a.company_id = p_company and a.status = 'active'
      ), n as (select p.*, row_number() over (order by p.code) as rn from p where p.pending > 0)
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('asset_id', n.id, 'code', n.code, 'name', n.name, 'amount', n.pending,
                                                   'last_period', n.last_period) order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'adjustments_ledger' then
      -- v0.36.0 · 480 / 485 / 4009 / 4309 frente a las periodificaciones vivas y 490 frente a los deterioros vivos, a la fecha
      --   (viva: contabilizada hasta la fecha y aún sin revertir, aplicar ni anular a esa fecha)
      with f as (
        select a.balance_account_id as acc,
               sum(case when a.kind in ('prepaid_expense', 'accrued_income') then a.amount else -a.amount end) as book
        from erp.accruals a
        where a.company_id = p_company and a.cutoff_date <= v_to
          and (a.reversal_date is null or a.reversal_date > v_to)
          and (a.cancel_entry_id is null or (select ce.posting_date from erp.journal_entries ce where ce.id = a.cancel_entry_id) > v_to)
        group by 1
        union all
        select (select g.id from erp.gl_accounts g join erp.journal_lines jl on jl.gl_account_id = g.id
                where jl.entry_id = i.entry_id and g.account_no like '490%' limit 1), -sum(i.amount)
        from erp.receivable_impairments i
        where i.company_id = p_company and i.impair_date <= v_to
          and (i.end_date is null or i.end_date > v_to)
          and (i.cancel_entry_id is null or (select ce.posting_date from erp.journal_entries ce where ce.id = i.cancel_entry_id) > v_to)
        group by 1
        union all
        -- 0134 · v0.95.0: lo pendiente de certificar de cada contrato (ingreso apuntado − certificado + lo que ya está en el pasivo)
        select k.asset_account_id, coalesce(cm.income, 0) + greatest(-coalesce(cm.balance, 0), 0)
               - coalesce((select sum(il.amount * il.sign) from erp.invoices ci join erp.invoice_lines il on il.invoice_id = ci.id and il.gl_account_id = k.asset_account_id
                           where ci.contract_id = k.id and ci.invoice_type = 'sale' and ci.posting_date <= v_to), 0)
        from erp.contracts k left join lateral (select m.income, m.balance from erp.contract_months m where m.contract_id = k.id
          and (make_date(m.year, m.month, 1) + interval '1 month')::date - 1 <= v_to order by m.year desc, m.month desc limit 1) cm on true
        where k.company_id = p_company
        union all
        -- 0137 · v0.98.0: lo corregido de otro año en esas cuentas, menos lo ya imputado
        select pa.account_id, pa.gross - sign(pa.gross) * coalesce((select sum(r2.amount) from erp.prior_period_releases r2 join erp.journal_entries e2 on e2.id = r2.entry_id
               where r2.adjustment_id = pa.id and e2.posting_date <= v_to), 0)
        from erp.prior_period_adjustments pa join erp.gl_accounts pg on pg.id = pa.account_id
        where pa.company_id = p_company and pa.status = 'active' and pa.adjustment_date <= v_to and pg.account_no ~ '^(480|485|4009|4309|490)'
        union all
        -- 0135 · v0.96.0: el trabajo hecho y sin facturar de cada trabajo por horas (lo apuntado − lo que ya salió en sus facturas)
        select sj.asset_account_id,
               coalesce((select sum(jm.move) from erp.job_months jm where jm.job_id = sj.id and (make_date(jm.year, jm.month, 1) + interval '1 month')::date - 1 <= v_to), 0)
               - coalesce((select sum(jb.wip_amount) from erp.job_bills jb where jb.job_id = sj.id and jb.bill_date <= v_to), 0)
        from erp.service_jobs sj where sj.company_id = p_company and sj.kind = 'hourly'
      ), l as (
        -- saldo acumulado a la fecha (todos los ejercicios, sin cierres ni aperturas del propio ERP), como assets_ledger
        select g.id as acc, sum(jl.debit - jl.credit) as ledger
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and (g.account_no like '480%' or g.account_no like '485%' or g.account_no like '4009%'
               or g.account_no like '4309%' or g.account_no like '490%')
        group by 1
      ), x as (
        select coalesce(f.acc, l.acc) as acc, coalesce(sum(f.book), 0) as book, coalesce(max(l.ledger), 0) as ledger
        from f full join l on l.acc = f.acc group by coalesce(f.acc, l.acc)
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'accruals_unreversed' then
      -- v0.36.0 · periodificaciones de un ejercicio anterior que siguen sin revertir en este
      with fy as (select f.starting_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year),
      n as (
        select a.id, a.code, a.description, a.cutoff_date, a.amount, row_number() over (order by a.code) as rn
        from erp.accruals a cross join fy
        where a.company_id = p_company and a.status = 'active' and a.cutoff_date < fy.starting_date and fy.starting_date <= v_to
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('accrual_id', n.id, 'code', n.code, 'name', n.description,
                                                   'cutoff_date', n.cutoff_date, 'amount', n.amount) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code in ('provisions_ledger', 'inventory_ledger', 'payroll_ledger', 'financing_ledger', 'grants_ledger', 'advances_ledger') then
      -- v0.37.0 · las cuentas de provisiones (141 / 142 / 5291 / 5292 / 499, y la 5293 de antes de la v1.21.1) y de existencias (30-36 / 39) frente a lo
      --   que han contabilizado sus módulos: la diferencia es un asiento manual o un saldo importado sin su ficha
      with lm as (
        select g.id as acc, sum(jl.debit - jl.credit) as amount,
               bool_or(exists (select 1 from erp.provision_movements pm where pm.entry_id = e.id)
                       or exists (select 1 from erp.inventory_counts ic where ic.entry_id = e.id and ic.status = 'posted')
                       -- v0.38.0: la nómina y sus pagos
                       or exists (select 1 from erp.payroll_runs pr where e.id in (pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id))
                       -- v0.43.0: los préstamos y el leasing (también la factura de la cuota)
                       or exists (select 1 from erp.loan_events le where le.entry_id = e.id and le.status = 'posted')
                       -- v0.44.0: las subvenciones, y la regularización de los grupos 8 y 9 contra la 130 del cierre
                       or exists (select 1 from erp.grant_events ge where ge.entry_id = e.id and ge.status = 'posted')
                       or e.entry_type = 'closing_pl'
                       -- v0.62.0: las facturas de anticipo y las que lo descuentan (438 / 407)
                       or exists (select 1 from erp.invoices iv where iv.entry_id = e.id
                                  and (iv.is_advance or exists (select 1 from erp.invoice_lines il
                                                                where il.invoice_id = iv.id and il.advance_invoice_id is not null)))
                       -- v0.93.0: los depósitos de las estancias (cobro, aplicación en la factura y no-show)
                       or exists (select 1 from erp.stays st where e.id in (st.deposit_entry_id, st.no_show_entry_id, st.cancel_entry_id))
                       or exists (select 1 from erp.stays st join erp.payments sp on sp.id = st.applied_payment_id where sp.entry_id = e.id)
                       -- v0.94.0: la factura de salida que descuenta un depósito, las devoluciones y su ajuste de fin de mes
                       or exists (select 1 from erp.stays st join erp.invoices si on si.id = st.invoice_id where si.entry_id = e.id and st.deposit > 0)
                       or exists (select 1 from erp.goods_counts gc where e.id in (gc.entry_id, gc.undo_entry_id))
                       or exists (select 1 from erp.sales_returns sr where e.id in (sr.entry_id, sr.stock_entry_id))
                       or exists (select 1 from erp.return_months rm where e.id = any (rm.entry_ids))
                       -- v0.98.0: el cambio de método del almacén (31) y las correcciones de otro año
                       or exists (select 1 from erp.prior_period_adjustments pa where pa.entry_id in (e.id, e.reversal_of))
                       -- v0.95.0: el grado de avance de los contratos (4999 y 4994)
                       or exists (select 1 from erp.contract_months cm where e.id = any (cm.entry_ids))) as module
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and case r.code when 'provisions_ledger' then g.account_no ~ '^(141|142|5291|5292|5293|499)'
                          when 'payroll_ledger' then g.account_no ~ '^(465|476)'   -- v0.38.0
                          when 'financing_ledger' then g.account_no ~ '^(170|171|174|520|521|524|527|528)'   -- v0.43.0
                          when 'grants_ledger' then g.account_no ~ '^(13[0-2]|172|522|4708|8|9)'   -- v0.44.0
                          when 'advances_ledger' then g.account_no ~ '^(407|438|239|209)'   -- v0.62.0 · 0105: AF-51
                          else g.account_no ~ '^3[0-6]|^39' end
          -- un movimiento anulado y su contraasiento se compensan: ninguno de los dos cuenta como del módulo
          and not (e.reversal_of is not null or e.reversed_by is not null)
        group by g.id, e.id
      ), x as (
        select acc, coalesce(sum(amount) filter (where module), 0) as book, sum(amount) as ledger from lm group by acc
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'provisions_review' then
      -- v0.37.0 · al cierre, provisiones vivas sin revisar en el ejercicio (NRV 15.ª: se revisan en cada cierre)
      with fy as (select f.starting_date, f.ending_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year),
      n as (
        select pv.id, pv.code, pv.description, erp.provision_balance(pv.id) as balance,
               (select max(m.movement_date) from erp.provision_movements m where m.provision_id = pv.id) as last_date,
               row_number() over (order by pv.code) as rn
        from erp.provisions pv cross join fy
        where pv.company_id = p_company and pv.status = 'active' and v_to >= fy.ending_date
          and exists (select 1 from erp.provision_movements m where m.provision_id = pv.id and m.movement_date < fy.starting_date)
          and not exists (select 1 from erp.provision_movements m where m.provision_id = pv.id
                          and m.movement_date between fy.starting_date and fy.ending_date)
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('provision_id', n.id, 'code', n.code, 'name', n.description,
                                                   'amount', n.balance, 'last_date', n.last_date) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'bank_reconciliation' then
      -- 0105 · K5: un banco con movimientos en los dos últimos meses y sin conciliación cerrada en ese tiempo
      with n as (
        select g.account_no, g.name,
               (select max(s.period_to) from erp.bank_statements s where s.gl_account_id = g.id and s.status = 'closed') as last_rec,
               row_number() over (order by g.account_no) as rn
        from erp.cash_accounts ca join erp.gl_accounts g on g.id = ca.gl_account_id
        where ca.company_id = p_company and ca.kind = 'bank' and ca.active
          and exists (select 1 from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
                      where jl.gl_account_id = g.id and e.status = 'posted' and e.posting_date between v_to - 60 and v_to
                        and e.entry_type not in ('closing', 'closing_pl'))
          and coalesce((select max(s.period_to) from erp.bank_statements s where s.gl_account_id = g.id and s.status = 'closed'),
                       '-infinity'::date) < v_to - 60
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'last_date', n.last_rec)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'bills_overdue' then
      -- 0107 · efectos vencidos (a la fecha) que siguen en cartera, en el banco, descontados o cedidos
      with n as (
        select b.bill_no, b.instrument, b.status, b.due_date, b.amount, bp.name as partner_name,
               row_number() over (order by b.due_date, b.bill_no) as rn
        from erp.bills b join erp.business_partners bp on bp.id = b.partner_id
        where b.company_id = p_company and b.status in ('portfolio', 'collection', 'discounted', 'factored')
          and b.due_date < v_to and b.issue_date <= v_to
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('bill_no', n.bill_no, 'instrument', n.instrument, 'status', n.status,
                                                   'due_date', n.due_date, 'partner_name', n.partner_name, 'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'impairments_collected' then
      -- v0.36.0 · deterioro individual vivo de una factura que ya no tiene nada pendiente (cobrada o rectificada)
      with n as (
        select i.id, i.code, i.amount, o.invoice_no, o.partner_name, row_number() over (order by i.code) as rn
        from erp.receivable_impairments i
        join erp.open_items(p_company, v_to) o on o.invoice_id = i.invoice_id
        where i.company_id = p_company and i.method = 'individual' and i.status = 'active' and i.impair_date <= v_to
          and o.pending <= 0
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('impairment_id', n.id, 'code', n.code, 'invoice_no', n.invoice_no,
                                                   'partner_name', n.partner_name, 'amount', n.amount) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;
    end if;

    code := r.code; sort := r.sort; area := r.area;
    status := case when coalesce(v_ledger, 0) = coalesce(v_book, 0) and v_items = 0 then 'ok' else v_sev end;
    title := r.title; title_en := r.title_en; why := r.why; why_en := r.why_en; fix := r.fix; fix_en := r.fix_en;
    screen := r.screen; book := v_book; ledger := v_ledger;
    difference := case when v_book is null then null else v_ledger - v_book end;
    items := v_items; details := v_det;
    return next;
  end loop;
end $function$;

-- ---------- 2. El capital mínimo de una SA: art. 4.2 (solo cambia el mensaje) ----------
CREATE OR REPLACE FUNCTION erp.equity_incorporation(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_date date := (p->>'date')::date;
  v_cap numeric := round(coalesce((p->>'capital')::numeric, 0), 2); v_pct numeric := coalesce((p->>'paid_pct')::numeric, 100);
  v_form text; v_code text; v_paid numeric; a_190 uuid; a_194 uuid; a_1030 uuid; a_100 uuid; v_bank uuid; e1 uuid; e2 uuid; e3 uuid;
begin
  v_code := erp.equity_start(v_company, v_date);
  select legal_form into v_form from erp.companies where id = v_company;
  if exists (select 1 from erp.equity_operations where company_id = v_company and status = 'posted' and kind = 'incorporation')
     or erp.equity_bal(v_company, '100', v_date) <> 0 then
    raise exception 'The company already has share capital: use a capital increase';
  end if;
  if v_form = 'sa' and v_cap < 60000 then raise exception 'The share capital of an SA must be at least 60,000 (art. 4.2 LSC)'; end if;
  if v_cap < 1 then raise exception 'The share capital must be at least 1 euro (art. 4.1 LSC)'; end if;
  if v_form = 'sl' and v_pct <> 100 then raise exception 'In an SL the capital must be fully paid at incorporation (art. 78 LSC)'; end if;
  if v_pct < 25 or v_pct > 100 then raise exception 'At least 25 %% of the capital must be paid at incorporation (art. 79 LSC)'; end if;
  v_paid := round(v_cap * v_pct / 100, 2);
  a_190 := erp.adjust_account(v_company, '190', 'Acciones o participaciones emitidas');
  a_194 := erp.adjust_account(v_company, '194', 'Capital emitido pendiente de inscripción');
  a_100 := erp.adjust_account(v_company, '100', 'Capital social');
  v_bank := erp.equity_bank(v_company, p->>'bank_account_no');
  e1 := erp.equity_entry(v_company, v_date, 'Constitución · emisión del capital', v_code,
          jsonb_build_array(erp.equity_line(a_190, v_cap, 0), erp.equity_line(a_194, 0, v_cap)));
  if v_paid < v_cap then a_1030 := erp.adjust_account(v_company, '1030', 'Socios por desembolsos no exigidos, capital social'); end if;
  e2 := erp.equity_entry(v_company, v_date, 'Constitución · suscripción y desembolso', v_code,
          jsonb_build_array(erp.equity_line(v_bank, v_paid, 0), erp.equity_line(a_1030, v_cap - v_paid, 0), erp.equity_line(a_190, 0, v_cap)));
  e3 := erp.equity_entry(v_company, v_date, 'Constitución · inscripción en el Registro Mercantil', v_code,
          jsonb_build_array(erp.equity_line(a_194, v_cap, 0), erp.equity_line(a_100, 0, v_cap)));
  return erp.equity_save(v_company, v_code, 'incorporation', v_date, 'Constitución', p,
    jsonb_build_object('capital', v_cap, 'paid', v_paid, 'uncalled', v_cap - v_paid), array[e1, e2, e3]);
end $function$;

-- ---------- 3. Fuentes ----------
insert into erp.sources (key, issuer, url, checked, title, ref, title_en, ref_en, tax, official_update) values
('aeat303', 'AEAT', 'https://sede.agenciatributaria.gob.es/Sede/todas-gestiones/impuestos-tasas/iva/modelo-303-iva-autoliquidacion_/instrucciones-2026.html', '2027-01-01', 'Modelo 303 · Instrucciones 2026', 'Casillas 01 a 89, 108 a 124, 150 a 158 y 165 a 170', 'Form 303 · 2026 instructions', 'Boxes 01 to 89, 108 to 124, 150 to 158 and 165 to 170', 'VAT', null),
('lsc', 'BOE', 'https://www.boe.es/eli/es/rdlg/2010/07/02/1/con', '2027-01-01', 'Real Decreto Legislativo 1/2010, Ley de Sociedades de Capital', 'Arts. 4 (capital mínimo; SL de menos de 3.000 €, Ley 18/2022), 78 y 79 (desembolso), 273, 274 y 277 (reparto, reserva legal y dividendo a cuenta), 295 a 304 (aumento) y 317 a 322 (reducción por pérdidas)', 'Royal Legislative Decree 1/2010, Spanish Companies Act (LSC)', 'Arts. 4 (minimum capital; SL under €3,000, Law 18/2022), 78 and 79 (payment), 273, 274 and 277 (distribution, legal reserve and interim dividend), 295 to 304 (increase) and 317 to 322 (reduction for losses)', null, '2025-01-03'),
('dl1_2025', 'BOE', 'https://www.boe.es/buscar/act.php?id=BOC-j-2025-90249', '2027-01-01', 'Decreto Legislativo 1/2025 de Canarias, texto refundido de los tributos propios y del REF', 'Arts. 32 a 41: tipos de gravamen del IGIC', 'Legislative Decree 1/2025 of the Canary Islands, consolidated text on its own taxes and the REF', 'Arts. 32 to 41: IGIC rates', 'IGIC', '2026-04-07'),
('rd1619', 'BOE', 'https://www.boe.es/buscar/act.php?id=BOE-A-2012-14696', '2027-01-01', 'Real Decreto 1619/2012, Reglamento de facturación', 'Arts. 6 (contenido de la factura) y 15 (rectificativas). Vale también en el IGIC (disposición adicional 2.ª)', 'Royal Decree 1619/2012, Invoicing Regulation', 'Arts. 6 (invoice contents) and 15 (corrective invoices). It also applies to IGIC (additional provision 2)', null, '2026-03-31')
on conflict (key) do update set issuer = excluded.issuer, url = excluded.url, checked = excluded.checked, title = excluded.title, ref = excluded.ref, title_en = excluded.title_en, ref_en = excluded.ref_en, tax = excluded.tax, official_update = excluded.official_update;

update erp.case_steps set
  why = replace(why, 'Ley 4/2012 de Canarias, art. 52', 'Decreto Legislativo 1/2025 de Canarias, art. 33.Uno'),
  why_en = replace(why_en, 'Canary Islands Act 4/2012, art. 52', 'Canary Islands Legislative Decree 1/2025, art. 33.Uno')
where case_key = 'salsas_laurisilva';

-- ---------- 4. Glosario ----------
insert into erp.concepts (key, sort, term, definition, example, term_en, definition_en, example_en, bc, sap, pgc) values
('chart', 90, 'Plan General Contable (PGC)', 'Norma española (RD 1514/2007) que dice cómo se registran, valoran y presentan las operaciones. Trae un cuadro de cuentas: su numeración no es obligatoria, pero casi todas las empresas la siguen.', null, 'Spanish GAAP (PGC)', 'Spanish standard (RD 1514/2007) that says how transactions are recorded, measured and presented. It includes a chart of accounts: its numbering is not mandatory, but almost every company follows it.', null, 'Chart of Accounts', 'Chart of accounts (SKA1)', '{}'),
('fiscalYear', 110, 'Ejercicio', 'Periodo al que se refieren las cuentas anuales. Normalmente dura 12 meses; menos el año en que la empresa se crea, se disuelve o cambia la fecha de cierre. Se abre, se lleva y se cierra.', null, 'Fiscal year', 'The period the annual accounts refer to. It normally lasts 12 months; less in the year the company is set up, is wound up or changes its year end. It is opened, kept and closed.', null, 'Accounting Period (year)', 'Fiscal year', '{}'),
('equity', 190, 'Patrimonio neto', 'Activo menos pasivo: lo que queda para los socios después de pagar todas las deudas. Incluye el capital, las reservas, los resultados, las subvenciones de capital y otros ajustes.', null, 'Equity', 'Assets minus liabilities: what is left for the owners after paying every debt. It includes capital, reserves, results, capital grants and other adjustments.', null, 'Equity', 'Equity', '{10,11,12}'),
('depreciation', 230, 'Amortización', 'Reparto del coste de un inmovilizado, menos su valor residual (lo que se espera obtener de él al final), a lo largo de su vida útil: gasto (68x) contra amortización acumulada (28x).', null, 'Depreciation', 'Spreading a fixed asset’s cost, less its residual value (what you expect to get for it at the end), over its useful life: expense (68x) against accumulated depreciation (28x).', null, 'Depreciation', 'Depreciation (AFAB)', '{28,68}'),
('vat', 240, 'IVA', 'Impuesto sobre el Valor Añadido, en la Península y Baleares. La empresa lo cobra en sus ventas y lo paga en sus compras; ingresa la diferencia. Algunas operaciones están exentas, como los seguros o la enseñanza.', 'Tipos: 21 %, 10 %, 4 %.', 'VAT (IVA)', 'Value Added Tax, in mainland Spain and the Balearics. The company charges it on sales and pays it on purchases, paying over the difference. Some transactions are exempt, such as insurance or education.', 'Rates: 21%, 10%, 4%.', 'VAT', 'Tax code (MWSKZ)', '{472,477}'),
('inputTax', 260, 'IVA / IGIC soportado (472)', 'El impuesto que te cobran tus proveedores. Si cumple los requisitos, se resta en la liquidación. Lo que no se puede deducir suele ser más coste de la compra.', null, 'Input VAT / IGIC (472)', 'The tax your suppliers charge you. If it meets the requirements, it is deducted in the settlement. What cannot be deducted is usually added to the cost of the purchase.', null, 'Purchase VAT', 'Input tax', '{472}'),
('taxBase', 280, 'Base imponible del IVA / IGIC', 'Importe sobre el que se calcula el impuesto: el precio sin IVA ni IGIC, con los gastos que se cobran al cliente (un porte, por ejemplo) y sin los descuentos en factura.', 'Base 1.000 € × 21 % = 210 € de IVA.', 'VAT / IGIC tax base', 'The amount the tax is calculated on: the price before VAT or IGIC, including costs charged to the customer (freight, for example) and excluding discounts on the invoice.', 'Base €1,000 × 21% = €210 VAT.', 'VAT Base', 'Tax base', '{}'),
('invoice', 290, 'Factura', 'Documento de una compra o venta. Entre otros datos, debe llevar número, fecha, quién vende y quién compra, las bases, los tipos y las cuotas. En este ERP, al registrarla se crean el asiento y la línea del libro registro.', null, 'Invoice', 'Document of a purchase or sale. Among other details, it must show its number, date, seller and buyer, bases, rates and taxes. In this ERP, registering it creates the entry and the tax register line.', null, 'Posted Purchase / Sales Invoice', 'FB60 / FB70', '{}'),
('creditMemo', 300, 'Factura rectificativa', 'Factura que corrige otra (devolución, descuento, error) sin modificar la original. Excepción: una devolución puede restarse en la siguiente factura al mismo cliente si el tipo de impuesto es el mismo (art. 15.2 del RD 1619/2012).', null, 'Credit memo', 'An invoice that corrects another (return, discount, error) without changing the original. Exception: a return may be deducted on the next invoice to the same customer if the tax rate is the same (art. 15.2 of RD 1619/2012).', null, 'Credit Memo', 'Credit memo', '{}'),
('settlement', 310, 'Liquidación de IVA / IGIC', 'Cada trimestre, o cada mes en las empresas grandes (más de 6.010.121,04 € de operaciones al año en el IVA): repercutido menos soportado deducible. Si sale positivo, se paga; si es negativo, se compensa o se pide la devolución en la última del año.', 'Modelos 303 (IVA) y 420 (IGIC).', 'VAT / IGIC settlement', 'Every quarter, or every month for large companies (over €6,010,121.04 of transactions a year for VAT): output tax minus deductible input tax. If positive it is paid; if negative it is carried forward or refunded in the last one of the year.', 'Forms 303 (VAT) and 420 (IGIC).', 'Calc. and Post VAT Settlement', 'RFUMSV00', '{4700,4750}'),
('prorata', 320, 'Prorrata', 'Qué parte del impuesto soportado se puede deducir cuando la empresa hace a la vez operaciones con y sin derecho a deducción. En la general se aplica un mismo porcentaje a todo; en la especial se mira a qué se destina cada compra. Este ERP solo calcula la general.', null, 'Pro rata', 'The share of input tax that can be deducted when the company has sales with and without the right to deduct. The general method applies one percentage to everything; the special one looks at what each purchase is used for. This ERP only calculates the general one.', null, 'VAT % Non-deductible', 'Non-deductible input tax', '{472,634,639}'),
('reverseCharge', 330, 'Inversión del sujeto pasivo (ISP)', 'El comprador, no el vendedor, declara el impuesto de la operación. A la vez se lo resta, si tiene derecho a deducirlo. Las compras a otros países de la UE se anotan igual, aunque van por su propio artículo (el 85 de la Ley del IVA).', 'Compras intracomunitarias, obras con subcontratas.', 'Reverse charge', 'The buyer, not the seller, declares the tax on the transaction and deducts it at the same time, if entitled to. Purchases from other EU countries are recorded the same way, although they have their own article (85 of the VAT Law).', 'Intra-EU purchases, subcontracted construction.', 'Reverse Charge VAT', 'Reverse charge', '{472,477}'),
('surcharge', 340, 'Recargo de equivalencia', 'Régimen de los minoristas que son personas físicas o comunidades de bienes y similares: su proveedor les cobra un recargo extra y ellos, en general, no presentan liquidación de IVA. Hay excepciones, como las compras a otros países de la UE.', null, 'Equivalence surcharge', 'Regime for retailers that are individuals or joint-ownership entities and the like: their supplier charges an extra surcharge and, in general, they do not file VAT returns. There are exceptions, such as purchases from other EU countries.', null, 'Equivalence surcharge', '—', '{477}'),
('withholding', 350, 'Retención de IRPF', 'Parte de la factura de un profesional o de un alquiler que el pagador, si es empresa o profesional, no le paga: la ingresa en Hacienda por cuenta de quien cobra (4751). Si el cliente es un particular, no hay retención.', 'Modelos 111 (profesionales) y 115 (alquileres).', 'Income tax withholding', 'Part of a professional’s or landlord’s invoice that the payer, if it is a business or a professional, does not pay them: it goes to the tax office on their behalf (4751). If the customer is a private individual, nothing is withheld.', 'Forms 111 (professionals) and 115 (rents).', 'IRPF withholding', 'Withholding tax', '{4751,473}'),
('fixedAsset', 410, 'Inmovilizado', 'Bienes y derechos que la empresa usa en su actividad durante más de un año (local, maquinaria, vehículos, ordenadores, programas). Se registran por su coste y la mayoría pierde valor con la amortización; los terrenos, no.', 'Un ordenador de 1.200 € es inmovilizado (217); el papel de la impresora es gasto (629).', 'Fixed asset', 'Goods and rights the company uses in its business for more than a year (premises, machinery, vehicles, computers, software). They are recorded at cost and most of them lose value through depreciation; land does not.', 'A €1,200 computer is a fixed asset (217); printer paper is an expense (629).', 'Fixed Asset Card', 'Asset master record (AS01)', '{20,21,22}'),
('deferral', 430, 'Periodificación', 'Ajuste de cierre que lleva cada gasto e ingreso al ejercicio al que corresponde (devengo): lo pagado o cobrado por adelantado va a la 480 / 485, y lo devengado sin factura a la 4009 / 4309. El ERP la revierte el primer día del ejercicio siguiente.', 'Seguro anual de 1.200 pagado el 01/10: al 31/12, 900 son del año siguiente → 480 D 900 / 625 H 900; el 01/01, al revés.', 'Accrual adjustment (deferral)', 'A year-end adjustment that moves each expense and income to the year it belongs to (accrual principle): what was paid or collected in advance goes to 480 / 485, and what accrued without an invoice to 4009 / 4309. The ERP reverses it on the first day of the next year.', 'Annual insurance of 1,200 paid on 1 October: at 31 December, 900 belongs to next year → 480 Dr 900 / 625 Cr 900; on 1 January, the other way round.', 'Deferral template', 'Accrual engine (ACE) / deferrals', '{480,485,4009,4309}'),
('badDebt', 440, 'Deterioro de clientes', 'Pérdida estimada por clientes que probablemente no pagarán (NRV 9.ª): 694 al Debe y 490 al Haber, sin tocar la 430. Si pagan, se revierte (794); si la insolvencia es firme, la deuda va a la 650. Una cosa es la contabilidad y otra el impuesto: el de Sociedades lo admite a los 6 meses del vencimiento, o antes si hay concurso o reclamación judicial, y con excepciones, como los deudores públicos o vinculados (art. 13.1 LIS).', 'Factura de 2.420 vencida hace 9 meses: deterioro 694 D 2.420 / 490 H 2.420.', 'Bad debt allowance', 'Estimated loss on customers that will probably not pay (PGC rule 9): 694 debit and 490 credit, without touching 430. If they pay, it is reversed (794); if the loss is definitive, the debt goes to 650. The books are one thing and the tax another: corporate income tax accepts it 6 months after the due date, or earlier with insolvency proceedings or a court claim, and with exceptions such as public or related debtors (art. 13.1 LIS).', 'Invoice of 2,420 overdue for 9 months: allowance 694 Dr 2,420 / 490 Cr 2,420.', 'Allowance for doubtful accounts', 'Individual / flat-rate value adjustment', '{490,694,794,650}'),
('provision', 450, 'Provisión', 'Obligación que ya existe por un suceso pasado, cuyo importe o fecha son inciertos (NRV 15.ª): un litigio, un acta, las garantías de lo vendido. Se dota si es probable tener que pagar y se puede estimar. Se revisa en cada cierre (más gasto o exceso a la 795) y se aplica al pagar. A largo plazo la norma pide el valor actual: el ERP no lo calcula.', 'Demanda probable de 12.000: 678 D 12.000 / 142 H 12.000. Un año después se estima en 15.000: 678 D 3.000 / 142 H 3.000, y pasa a corto plazo (5292). La sentencia es de 14.000: sobran 1.000, que van a la 7952.', 'Provision', 'An existing obligation from a past event with an uncertain amount or date (PGC rule 15): a lawsuit, a tax assessment, warranties. It is recorded if payment is probable and can be estimated. It is reviewed at each year end (more expense or excess to 795) and applied when paid. For long-term ones the rule asks for the present value: the ERP does not calculate it.', 'Probable lawsuit of 12,000: 678 Dr 12,000 / 142 Cr 12,000. A year later it is estimated at 15,000: 678 Dr 3,000 / 142 Cr 3,000, and it becomes short-term (5292). The ruling is 14,000: the 1,000 left over goes to 7952.', 'Provision (G/L)', 'Provisions (accrual engine)', '{141,142,499,529}'),
('socialSecurity', 500, 'Seguridad Social a cargo de la empresa', 'Lo que la empresa cotiza por cada trabajador además de su sueldo: un % de la base de cotización (salario + prorrata de las pagas extra, con un tope) por contingencias comunes, desempleo, FOGASA, formación, MEI y accidentes de trabajo. Es gasto (642) y se debe a la Seguridad Social (476) hasta que se paga, el mes siguiente.', 'Con los tipos de 2026, base 2.333,33 × 31,65 % ≈ 738,50: 642 D 738,50 / 476 H 738,50 (junto con la cuota del trabajador).', 'Employer Social Security', 'What the company contributes for each employee on top of the salary: a % of the contribution base (salary + prorated extra payments, capped) for common contingencies, unemployment, FOGASA, training, MEI and work accidents. It is an expense (642) owed to Social Security (476) until paid, the following month.', 'With the 2026 rates, base 2,333.33 × 31.65 % ≈ 738.50: 642 Dr 738.50 / 476 Cr 738.50 (together with the employee contribution).', 'Social security (employer contribution)', 'Employer social insurance contribution', '{642,476}'),
('taxForm', 510, 'Modelo tributario (casillas)', 'Impreso oficial con el que se declara un impuesto. Cada importe va en una casilla numerada: en el 303 del IVA, el devengado (01-27 y otras desde la 150), el deducible (28-45) y el resultado (46-71). El ERP lo calcula desde el libro registro y debe coincidir con la liquidación contabilizada.', 'Ventas al 21 % de 11.000: casilla 07 base 11.000, 08 tipo 21, 09 cuota 2.310.', 'Tax form (boxes)', 'The official form used to declare a tax. Each amount goes in a numbered box: in VAT form 303, output tax (01-27 and others from 150), deductible tax (28-45) and the result (46-71). The ERP calculates it from the invoice register and it must match the posted settlement.', 'Sales at 21 % of 11,000: box 07 base 11,000, 08 rate 21, 09 tax 2,310.', 'VAT statement', 'Advance return for tax on sales/purchases', '{472,477,4700,4750}'),
('thirdPartyReturn', 520, 'Modelo 347 (operaciones con terceros)', 'Declaración anual de los clientes y proveedores con los que se han superado 3.005,06 € en el año, IVA o IGIC incluido, por trimestres. Hacienda la cruza con el 347 del otro: si no coinciden, pide explicaciones. No incluye lo que ya va en otros modelos (349, retenciones). En Canarias existe además el modelo 415, del IGIC: este ERP no lo prepara.', 'Cliente con 2.420 en el 1T y 1.210 en el 3T: total 3.630 > 3.005,06 → se declara con la clave B.', 'Form 347 (third-party operations)', 'Annual return listing customers and suppliers with more than €3,005.06 in the year, VAT or IGIC included, by quarter. The tax agency cross-checks it with the other party''s 347. It excludes what other returns already cover (349, withholdings). The Canary Islands also have form 415, for IGIC: this ERP does not prepare it.', 'Customer with 2,420 in Q1 and 1,210 in Q3: total 3,630 > 3,005.06 → declared with key B.', 'Third-party annual return (form 347)', 'Annual return of transactions with third parties', '{400,410,430,440}'),
('taxableBase', 550, 'Base imponible de Sociedades', 'El beneficio sobre el que se paga el Impuesto sobre Sociedades: el resultado contable más o menos los ajustes de lo que la ley del impuesto no deja deducir o deja deducir en otro año (art. 10.3 LIS), menos las bases negativas de años anteriores.', 'Resultado 182.000 + multa 1.000 + exceso de amortización 2.600 = base 185.600.', 'Corporate income tax base', 'The profit on which corporate income tax is paid: the accounting profit plus or minus the adjustments for what the tax law does not allow to deduct, or allows in another year (art. 10.3 LIS), less tax losses from previous years.', 'Profit 182,000 + fine 1,000 + excess depreciation 2,600 = base 185,600.', 'Corporate income tax base (not standard: local add-ons)', 'Taxable income (tax provision)', '{630,4752}'),
('temporaryDifference', 560, 'Diferencia temporaria', 'Un gasto o un ingreso que la contabilidad y el impuesto reconocen en años distintos: hoy no se deduce, pero se deducirá (o al revés). Genera un impuesto diferido; a diferencia de la permanente (una multa), revierte. Si es un ahorro futuro, solo se registra cuando es probable tener ganancias para aprovecharlo.', 'Amortización contable 5.000 y fiscal 2.400: 2.600 se deducirán en los años siguientes.', 'Temporary difference', 'An expense or income recognised by the accounts and by the tax in different years: not deductible today but deductible later (or the other way round). It creates a deferred tax; unlike a permanent difference (a fine), it reverses. If it is a future saving, it is only recorded when it is probable there will be profits to use it.', 'Accounting depreciation 5,000 and tax depreciation 2,400: 2,600 will be deducted in the following years.', 'Deferred tax (temporary difference)', 'Temporary difference (deferred taxes)', '{4740,479}'),
('currentTax', 570, 'Impuesto corriente', 'Lo que corresponde pagar por el Impuesto sobre Sociedades del ejercicio: la cuota íntegra menos las deducciones que se aplican ese año (este ERP no calcula deducciones). Se carga a la 6300; lo ya retenido o pagado a cuenta (473) se descuenta y queda la cuota diferencial, a pagar (4752) o a devolver (4709).', 'Cuota 37.976 con 10.000 pagados a cuenta: 6300 D 37.976 / 473 H 10.000 · 4752 H 27.976.', 'Current tax', 'The corporate income tax payable for the year: the gross tax less the tax credits applied that year (this ERP does not calculate tax credits). It is charged to 6300; what was withheld or paid on account (473) is deducted, leaving the amount payable (4752) or refundable (4709).', 'Tax 37,976 with 10,000 paid on account: 6300 Dr 37,976 / 473 Cr 10,000 · 4752 Cr 27,976.', 'Corporate income tax expense (current)', 'Current income tax', '{6300,4752,4709,473}'),
('deferredTax', 580, 'Impuesto diferido', 'La parte del gasto por impuesto que se paga en otros años por las diferencias temporarias y las bases negativas (PGC, NRV 13.ª). Con él, el gasto del año no depende de cuándo se paga: activo 4740 / 4745 o pasivo 479 contra la 6301. El activo solo se registra si es probable tener ganancias fiscales futuras con las que aprovecharlo.', 'Diferencia temporaria de 2.600 al 21 %: 4740 D 546 / 6301 H 546.', 'Deferred tax', 'The part of the tax expense paid in other years because of temporary differences and tax losses (PGC, NRV 13.ª). With it, the expense of the year does not depend on when it is paid: asset 4740 / 4745 or liability 479 against 6301. The asset is only recorded if future taxable profits to use it against are probable.', 'Temporary difference of 2,600 at 21 %: 4740 Dr 546 / 6301 Cr 546.', 'Deferred tax', 'Deferred taxes', '{6301,4740,4745,479}'),
('legalReserve', 590, 'Reserva legal', 'La parte del beneficio que la ley obliga a guardar: el 10 % hasta que llegue al 20 % del capital (art. 274 LSC); en una SL de menos de 3.000 € de capital, al menos el 20 % hasta que capital y reserva sumen 3.000 (art. 4.1). No se reparte como dividendo.', 'Capital 30.000, reserva 4.000, beneficio 50.000: 10 % = 5.000, pero solo faltan 2.000 para el 20 % → 112 H 2.000.', 'Legal reserve', 'The part of the profit the law requires to keep: 10 % until it reaches 20 % of the share capital (art. 274 LSC); in an SL with less than €3,000 of capital, at least 20 % until capital and reserve add up to 3,000 (art. 4.1). It is not paid out as dividends.', 'Capital 30,000, reserve 4,000, profit 50,000: 10 % = 5,000, but only 2,000 is missing to reach 20 % → 112 Cr 2,000.', 'Legal reserve (G/L account)', 'Legal reserve (equity account)', '{112}'),
('interimDividend', 600, 'Dividendo a cuenta', 'Dividendo que se paga antes de que la junta apruebe las cuentas, a cuenta del beneficio del año. Solo hasta el resultado desde el último cierre menos las pérdidas anteriores, la reserva legal, las que obliguen los estatutos y el impuesto estimado, y con liquidez (art. 277 LSC). La 557 resta del patrimonio neto hasta la junta.', 'Resultado a 30/09: 40.000; impuesto 10.000; reserva 3.000 → máximo 27.000. Acuerdo: 557 D 20.000 / 526 H 20.000.', 'Interim dividend', 'A dividend paid before the general meeting approves the accounts, on account of the profit of the year. Only up to the result since the last year end less prior losses, the legal reserve, any reserves the articles of association require and the estimated tax, and with enough cash (art. 277 LSC). Account 557 reduces equity until the meeting.', 'Result at 30/09: 40,000; tax 10,000; reserve 3,000 → maximum 27,000. Resolution: 557 Dr 20,000 / 526 Cr 20,000.', 'Interim dividend (G/L account)', 'Interim dividend', '{557,526}'),
('amortizedCost', 630, 'Coste amortizado', 'Cómo se valora una deuda a lo largo de su vida (NRV 9.ª): lo recibido, más los intereses calculados con el tipo de interés efectivo, menos lo pagado. Así las comisiones y gastos iniciales se reparten como intereses durante el préstamo, en vez de ir a gasto el primer día. El plan de PYMES también deja llevar a gasto el primer día las comisiones y gastos iniciales; este ERP siempre los reparte.', 'Préstamo de 100.000 con 1.000 de comisión: se reciben 99.000 (572 D 99.000); el primer año, intereses de 6.306,83 al 6,3705 %.', 'Amortised cost', 'How a debt is measured over its life (NRV 9): the amount received, plus interest at the effective interest rate, less what has been paid. So upfront fees and costs are spread as interest over the loan instead of being expensed on day one. The SME chart also allows expensing upfront fees and costs on day one; this ERP always spreads them.', 'Loan of 100,000 with a 1,000 fee: 99,000 is received (572 Dr 99,000); first-year interest is 6,306.83 at 6.3705 %.', 'Not standard: loans by general journal or extensions', 'Effective interest method (Treasury and Risk Management)', '{170,520,662}'),
('effectiveRate', 640, 'Tipo de interés efectivo (TIE)', 'El tipo que iguala lo que se recibe con todos los pagos futuros, como la TIR de una hoja de cálculo. Incluye las comisiones y gastos, por eso suele ser mayor que el nominal; también cuenta cada cuánto se paga. Con él se calculan los intereses de cada periodo a coste amortizado.', '99.000 recibidos y 5 cuotas de 23.739,64 → TIE del 6,3705 % (el nominal es el 6 %).', 'Effective interest rate (EIR)', 'The rate that equals the amount received with all future payments, like the IRR of a spreadsheet. It includes fees and costs, so it is usually higher than the nominal rate; how often you pay also matters. It is used to calculate each period''s interest at amortised cost.', '99,000 received and 5 instalments of 23,739.64 → EIR of 6.3705 % (the nominal rate is 6 %).', 'Not calculated as standard', 'Effective interest rate', '{662}'),
('debtMaturity', 660, 'Deuda a corto y a largo plazo', 'En el balance, una deuda se divide según cuándo se paga: lo que vence en los 12 meses siguientes va a corto (520, 524) y el resto, a largo (170, 174). Al cierre, lo que vence el año siguiente pasa del largo al corto (reclasificación). Las deudas comerciales, como los proveedores, van a corto si se pagan dentro del ciclo normal del negocio.', 'Al 31/12/2026 quedan 82.260,36 y en 2027 se pagarán 18.804,02 → 1700 D 18.804,02 / 5200 H 18.804,02.', 'Current and non-current debt', 'In the balance sheet a debt is split by when it is paid: what falls due in the next 12 months is current (520, 524) and the rest non-current (170, 174). At year end, what falls due next year moves from non-current to current (reclassification). Trade debts, such as suppliers, are current if they are paid within the normal operating cycle.', 'At 31/12/2026, 82,260.36 is outstanding and 18,804.02 will be paid in 2027 → 1700 Dr 18,804.02 / 5200 Cr 18,804.02.', 'Not automatic: reclassified by journal', 'Regrouping of payables by remaining term (F101)', '{170,520,174,524}'),
('capitalGrant', 670, 'Subvención de capital', 'Dinero público para comprar un activo, que no hay que devolver (NRV 18.ª). No es un ingreso del año en que se cobra: va al patrimonio neto (130), neta del impuesto que se pagará (479), y pasa a resultados (746) al mismo ritmo que se amortiza el activo; si se vende, lo que quede, de una vez. Una subvención para gastos es distinta: va a ingresos del mismo año que el gasto que paga.', 'Máquina de 50.000 con 20.000 de subvención: el año en que se amortizan 5.000 (el 10 %), 840 D 2.000 / 746 H 2.000 y 479 D 500 / 8301 H 500.', 'Capital grant', 'Public money to buy an asset that does not have to be repaid (NRV 18). It is not income of the year it is received: it goes to equity (130), net of the tax that will be paid (479), and is transferred to profit (746) at the same pace as the asset is depreciated; if the asset is sold, the rest at once. A grant for expenses is different: it is income of the same year as the expense it pays for.', 'Machine of 50,000 with a 20,000 grant: in the year 5,000 is depreciated (10 %), 840 Dr 2,000 / 746 Cr 2,000 and 479 Dr 500 / 8301 Cr 500.', 'Not standard: general journal', 'Investment support (Asset Accounting)', '{130,940,840,746}'),
('groupsEightNine', 690, 'Grupos 8 y 9', 'Los «gastos» (8) y los «ingresos» (9) que no pasan por la cuenta de resultados, sino directamente por el patrimonio neto: subvenciones de capital (940 / 840) y su efecto impositivo (8301). Al cierre se regularizan contra su cuenta del subgrupo 13, igual que los grupos 6 y 7 contra la 129. De ellos sale la parte A del ECPN. El plan de PYMES no tiene estos grupos: el ERP los usa como en el plan general.', 'Al cierre: 940 D 20.000 / 130 H 20.000 y 130 D 6.500 / 840 H 2.000 · 8301 H 4.500 → la 130 queda en 13.500.', 'Groups 8 and 9', 'The "expenses" (8) and "income" (9) that do not go through profit or loss but directly through equity: capital grants (940 / 840) and their tax effect (8301). At year end they are closed against their subgroup 13 account, as groups 6 and 7 against 129. Part A of the statement of changes in equity comes from them. The SME chart does not have these groups: the ERP uses them as in the general chart.', 'At year end: 940 Dr 20,000 / 130 Cr 20,000 and 130 Dr 6,500 / 840 Cr 2,000 · 8301 Cr 4,500 → 130 ends at 13,500.', 'No equivalent: other comprehensive income by journal', 'Other comprehensive income (OCI) accounts', '{8,9}'),
('equityStatement', 700, 'Estado de cambios en el patrimonio neto (ECPN)', 'Explica por qué cambia el patrimonio neto en el año. Parte A (ingresos y gastos reconocidos): el resultado más lo que se imputa directamente al patrimonio neto (grupos 9 y 8) y lo que se transfiere a resultados. Parte B (estado total): una columna por partida (capital, reservas, resultado, subvenciones…) con el saldo inicial, los ingresos y gastos reconocidos, las operaciones con socios y otras variaciones, hasta el saldo final, que es el del balance. No es obligatorio para las empresas que pueden presentar balance abreviado (art. 257.3 LSC).', 'Resultado 30.000 + subvención 20.000 − su impuesto 5.000 − transferido a resultados 1.500 = 43.500 reconocidos; 78.000 al inicio + 43.500 = 121.500 al final.', 'Statement of changes in equity', 'It explains why equity changes during the year. Part A (recognised income and expense): profit plus what is recognised directly in equity (groups 9 and 8) and what is transferred to profit. Part B (total statement): one column per item (capital, reserves, profit, grants…) with the opening balance, recognised income and expense, transactions with owners and other changes, to the closing balance, which is the balance sheet one. It is not mandatory for companies that may file an abridged balance sheet (art. 257.3 LSC).', 'Profit 30,000 + grant 20,000 − its tax 5,000 − transferred to profit 1,500 = 43,500 recognised; 78,000 at the start + 43,500 = 121,500 at the end.', 'Not standard: account schedules', 'Statement of changes in equity (financial statement version)', '{10,11,12,13}'),
('ebitda', 710, 'EBITDA', 'Ventas y otros ingresos del negocio menos sus gastos, antes de restar amortizaciones, intereses e impuestos. Da una idea de lo que genera el negocio, pero no es caja, y la ley no lo define: antes de comparar dos empresas, mira cómo lo calcula cada una.', 'Resultado de explotación de 40.000 € tras amortizar 10.000 €: EBITDA de 50.000 €.', 'EBITDA', 'Sales and other operating income minus operating expenses, before depreciation and amortisation, interest and taxes. It gives an idea of what the business generates, but it is not cash, and no law defines it: before comparing two companies, check how each one calculates it.', 'Operating profit of €40,000 after €10,000 of depreciation: EBITDA of €50,000.', 'Not standard: account schedules', 'Not standard: financial statement version', '{}'),
('margin', 720, 'Margen', 'Lo que queda de una venta al restar costes, en euros o en porcentaje de la venta. Depende de qué se reste: el bruto quita el coste de lo vendido; el de contribución, todos los costes variables; el neto, todos los gastos y el impuesto.', 'Vendes por 100 € algo que costó 60 €: margen bruto de 40 €, el 40 % de la venta.', 'Margin', 'What is left of a sale after deducting costs, in euros or as a percentage of the sale. It depends on what is deducted: gross margin takes off the cost of what was sold; contribution margin, all variable costs; net margin, every expense and the tax.', 'You sell for €100 something that cost €60: gross margin of €40, 40% of the sale.', 'Profit', 'Contribution margin', '{}'),
('variance', 740, 'Desviación', 'Lo real menos lo previsto. Puede venir de la cantidad o del precio. El signo no basta: 1.000 € de más son buena noticia en ventas y mala en gastos. Por eso se dice si es favorable o desfavorable.', null, 'Variance', 'Actual minus budget. It can come from the quantity or from the price. The sign is not enough: €1,000 more is good news in sales and bad news in expenses. That is why it is called favourable or unfavourable.', null, 'Balance/Budget', 'Plan/actual variance', '{}'),
('breakEven', 750, 'Punto de equilibrio', 'Las ventas con las que ni se gana ni se pierde: costes fijos entre el margen de contribución en porcentaje. Vale si ese margen es positivo y si no cambian los precios, los costes ni la mezcla de lo que se vende.', 'Costes fijos de 30.000 € y margen del 40 %: hay que vender 75.000 €.', 'Break-even point', 'The sales at which you neither earn nor lose money: fixed costs divided by the contribution margin as a percentage. It holds if that margin is positive and if prices, costs and the sales mix do not change.', 'Fixed costs of €30,000 and a 40% margin: you need to sell €75,000.', 'Not standard: account schedules', 'Not standard: profitability report', '{}'),
('usali', 770, 'USALI', 'Formato del sector hotelero para presentar los resultados por departamentos y comparar hoteles. Lo publica la asociación HFTP; la 12.ª edición se aplica desde el 1 de enero de 2026. Es para la gestión: no sustituye a las cuentas del PGC. Las líneas del informe de este ERP están pendientes de cotejar con el manual.', null, 'USALI', 'The hotel industry format for presenting results by department and comparing hotels. It is published by the HFTP association; the 12th edition applies from 1 January 2026. It is for management: it does not replace the PGC accounts. The lines of this ERP’s report are still to be checked against the manual.', null, 'Not standard: account schedules', 'Not standard: financial statement version', '{}'),
('adrRevpar', 780, 'ADR y RevPAR', 'ADR: ingresos de habitaciones entre noches vendidas. RevPAR: los mismos ingresos entre noches disponibles. Solo cuenta el alojamiento, no las comidas ni otros servicios. Si no hay noches vendidas o disponibles, el dato no se puede calcular.', '8.000 € de habitaciones, 80 noches vendidas y 100 disponibles: ADR de 100 € y RevPAR de 80 €.', 'ADR and RevPAR', 'ADR: room revenue divided by nights sold. RevPAR: the same revenue divided by nights available. Only accommodation counts, not meals or other services. With no nights sold or available, the figure cannot be calculated.', '€8,000 of room revenue, 80 nights sold and 100 available: ADR of €100 and RevPAR of €80.', 'Not standard: hotel system', 'Not standard: hotel system', '{}'),
('investmentReserve', 790, 'Reserva para inversiones en Canarias (RIC)', 'Beneficio que la empresa no reparte y reserva para invertir en Canarias. Reduce la base imponible del Impuesto sobre Sociedades, como mucho en el 90 % del beneficio no distribuido de sus establecimientos canarios, y hay que cumplir condiciones y plazos (art. 27 de la Ley 19/1994). Para los autónomos, en el IRPF, funciona de otra forma.', null, 'Canary Islands investment reserve (RIC)', 'Profit the company does not distribute and sets aside to invest in the Canary Islands. It reduces the corporate income tax base, by at most 90% of the undistributed profit of its Canary Islands establishments, and conditions and deadlines must be met (art. 27 of Law 19/1994). For the self-employed, under personal income tax, it works differently.', null, 'Not standard: equity account', 'Not standard: equity account', '{}'),
('seasonalContract', 800, 'Fijo discontinuo', 'Contrato indefinido para trabajos de temporada, para trabajos que van y vienen pero en periodos ciertos, y para algunas contratas. Se trabaja y se cobra en los periodos de actividad. Cuando vuelve el trabajo, la empresa tiene que llamar a la persona: es el llamamiento (art. 16 ET).', null, 'Permanent seasonal contract', 'An open-ended contract for seasonal work, for intermittent work with certain periods of activity, and for some service contracts. The employee works and is paid in the periods of activity. When work returns, the company must call the employee back (art. 16 ET).', null, 'Not standard: payroll', 'Payroll: employee subgroup', '{}'),
('factoring', 810, 'Factoring', 'Ceder las facturas de clientes a una entidad para cobrarlas antes. Salen del balance si se traspasan los riesgos y beneficios, sobre todo el del impago. Si la empresa los conserva, siguen en el balance y lo recibido es una deuda. Si no está claro, se mira quién controla el cobro (NRV 9.ª).', null, 'Factoring', 'Transferring customer invoices to a financial institution to collect them earlier. They leave the balance sheet if the risks and rewards are transferred, above all the risk of non-payment. If the company keeps them, they stay and the cash received is a debt. If it is not clear, what matters is who controls the receivable (PGC rule 9).', null, 'Not standard: receivables add-on', 'Sale of receivables', '{432,5209}'),
('foreignCurrency', 820, 'Moneda extranjera', 'Una operación en otra moneda se registra al cambio de su fecha. Al cierre, el dinero y lo que queda por cobrar o pagar (partidas monetarias) se ajustan al cambio de ese día, a la 668 o la 768. Las existencias y el inmovilizado a coste no se ajustan.', null, 'Foreign currency', 'A transaction in another currency is recorded at the exchange rate of its date. At year end, cash and what is still to be collected or paid (monetary items) are adjusted to that day''s rate, to 668 or 768. Inventories and fixed assets at cost are not adjusted.', null, 'Currency exchange rates', 'Foreign currency valuation', '{668,768}')
on conflict (key) do update set sort = excluded.sort, term = excluded.term, definition = excluded.definition, example = excluded.example, term_en = excluded.term_en, definition_en = excluded.definition_en, example_en = excluded.example_en, bc = excluded.bc, sap = excluded.sap, pgc = excluded.pgc;

delete from erp.concept_sources where concept is not null;
insert into erp.concept_sources (concept, sort, source, ref, ref_en) values
('entry', 1, 'pgc', null, null),
('chart', 1, 'pgc', 'Real Decreto 1514/2007: el plan general', 'Royal Decree 1514/2007: the general chart'),
('chart', 2, 'pgcpymes', 'Real Decreto 1515/2007: el plan de PYMES', 'Royal Decree 1515/2007: the SME chart'),
('fiscalYear', 1, 'lsc', 'Art. 26: el ejercicio social', 'Art. 26: the financial year'),
('closing', 1, 'pgc', null, null),
('journal', 1, 'ccom', 'Arts. 25 y 28.2: el libro Diario', 'Arts. 25 and 28.2: the journal'),
('trialBalance', 1, 'ccom', 'Art. 28.1: balances de comprobación, al menos cada trimestre', 'Art. 28.1: trial balances, at least quarterly'),
('balance', 1, 'ccom', 'Arts. 34 y 35: cuentas anuales y balance', 'Arts. 34 and 35: annual accounts and balance sheet'),
('balance', 2, 'pgcmodelos', 'PGC, tercera parte, 6.ª: balance', 'PGC, part three, 6.ª: balance sheet'),
('pyg', 1, 'ccom', 'Art. 34: cuentas anuales', 'Art. 34: annual accounts'),
('pyg', 2, 'pgcmodelos', 'PGC, tercera parte, 7.ª: cuenta de pérdidas y ganancias', 'PGC, part three, 7.ª: income statement'),
('equity', 1, 'ccom', 'Art. 36: los elementos de las cuentas anuales', 'Art. 36: the elements of the annual accounts'),
('cashflow', 1, 'ccom', 'Art. 34: cuentas anuales', 'Art. 34: annual accounts'),
('cashflow', 2, 'pgcmodelos', 'PGC, tercera parte, 9.ª: estado de flujos de efectivo', 'PGC, part three, 9.ª: statement of cash flows'),
('depreciation', 1, 'pgc', null, null),
('depreciation', 2, 'lis', null, null),
('vat', 1, 'liva', 'Arts. 4, 90 y 91: hecho imponible y tipos', 'Arts. 4, 90 and 91: taxable event and rates'),
('igic', 1, 'ley20_1991', 'Arts. 2 y 4: naturaleza y hecho imponible', 'Arts. 2 and 4: nature and taxable event'),
('igic', 2, 'dl1_2025', 'Arts. 32 a 41: tipos de gravamen', 'Arts. 32 to 41: rates'),
('inputTax', 1, 'aeat303', null, null),
('inputTax', 2, 'atc420', null, null),
('outputTax', 1, 'aeat303', null, null),
('outputTax', 2, 'atc420', null, null),
('taxBase', 1, 'liva', 'Art. 78: base imponible', 'Art. 78: taxable amount'),
('taxBase', 2, 'ley20_1991', 'Art. 22: base imponible', 'Art. 22: taxable amount'),
('invoice', 1, 'liva', 'Art. 164: obligación de facturar', 'Art. 164: duty to issue invoices'),
('invoice', 2, 'rd1619', 'Art. 6: contenido de la factura', 'Art. 6: invoice contents'),
('invoice', 3, 'pgc', null, null),
('creditMemo', 1, 'liva', 'Art. 80: modificación de la base imponible', 'Art. 80: adjusting the taxable amount'),
('creditMemo', 2, 'rd1619', 'Art. 15: facturas rectificativas', 'Art. 15: corrective invoices'),
('creditMemo', 3, 'pgc', null, null),
('settlement', 1, 'aeat303', null, null),
('settlement', 2, 'atc420', null, null),
('prorata', 1, 'liva', 'Arts. 102 a 104: regla de prorrata', 'Arts. 102 to 104: pro rata rule'),
('prorata', 2, 'ley20_1991', 'Arts. 35 a 39: regla de prorrata', 'Arts. 35 to 39: pro rata rule'),
('reverseCharge', 1, 'liva', 'Arts. 84.Uno.2.º y 85: el destinatario como sujeto pasivo y las compras a la UE', 'Arts. 84.Uno.2.º and 85: the customer as the taxable person, and EU purchases'),
('reverseCharge', 2, 'ley20_1991', 'Art. 19.1.2.º: el destinatario como sujeto pasivo', 'Art. 19.1.2.º: the customer as the taxable person'),
('surcharge', 1, 'liva', 'Arts. 148, 154 y 156: recargo de equivalencia', 'Arts. 148, 154 and 156: equivalence surcharge'),
('withholding', 1, 'lirpf', null, null),
('withholding', 2, 'rirpf', null, null),
('openItem', 1, 'pgc', null, null),
('fixedAsset', 1, 'pgc', null, null),
('fixedAsset', 2, 'liva', null, null),
('netBookValue', 1, 'pgc', 'PGC, marco conceptual, 6.º, 9: valor contable o en libros', 'PGC, conceptual framework, 6.º, 9: carrying amount'),
('deferral', 1, 'pgc', null, null),
('badDebt', 1, 'pgc', null, null),
('badDebt', 2, 'lis', null, null),
('provision', 1, 'pgc', null, null),
('provision', 2, 'lis', null, null),
('assetImpairment', 1, 'pgc', 'PGC, norma de valoración 2.ª: inmovilizado material', 'PGC, measurement rule 2.ª: property, plant and equipment'),
('inventoryChange', 1, 'pgc', null, null),
('accrual', 1, 'pgc', 'PGC, marco conceptual, 3.º, 2: devengo', 'PGC, conceptual framework, 3.º, 2: accrual'),
('payroll', 1, 'lgss', null, null),
('payroll', 2, 'cotizacion2026', null, null),
('payroll', 3, 'rirpf', null, null),
('socialSecurity', 1, 'lgss', 'Arts. 141 y 147: obligados y base de cotización', 'Arts. 141 and 147: who must contribute and the contribution base'),
('socialSecurity', 2, 'cotizacion2026', 'Tipos y bases de cotización de 2026', '2026 contribution rates and bases'),
('taxForm', 1, 'aeat303', null, null),
('taxForm', 2, 'atc420', null, null),
('thirdPartyReturn', 1, 'rd1065', null, null),
('thirdPartyReturn', 2, 'aeat347faq', null, null),
('taxableBase', 1, 'lis', 'Art. 10: la base imponible', 'Art. 10: the taxable base'),
('temporaryDifference', 1, 'pgc', 'PGC, norma de valoración 13.ª: impuestos sobre beneficios', 'PGC, measurement rule 13.ª: income taxes'),
('currentTax', 1, 'lis', null, null),
('currentTax', 2, 'pgc', null, null),
('deferredTax', 1, 'pgc', 'PGC, norma de valoración 13.ª: impuestos sobre beneficios', 'PGC, measurement rule 13.ª: income taxes'),
('legalReserve', 1, 'lsc', null, null),
('legalReserve', 2, 'pgc', null, null),
('interimDividend', 1, 'lsc', 'Art. 277: cantidades a cuenta de dividendos', 'Art. 277: interim dividends'),
('sharePremium', 1, 'lsc', 'Art. 298: aumento con prima', 'Art. 298: capital increase with a premium'),
('uncalledCapital', 1, 'lsc', null, null),
('uncalledCapital', 2, 'pgc', null, null),
('amortizedCost', 1, 'pgc', null, null),
('effectiveRate', 1, 'pgc', 'PGC, marco conceptual, 6.º: coste amortizado y tipo de interés efectivo', 'PGC, conceptual framework, 6.º: amortised cost and effective interest rate'),
('financeLease', 1, 'pgc', null, null),
('debtMaturity', 1, 'pgcmodelos', 'PGC, tercera parte, 6.ª, 1: qué es corriente y qué no', 'PGC, part three, 6.ª, 1: what is current and what is not'),
('capitalGrant', 1, 'pgc', null, null),
('refundableGrant', 1, 'pgc', 'PGC, norma de valoración 18.ª: subvenciones, donaciones y legados', 'PGC, measurement rule 18.ª: grants, donations and legacies'),
('groupsEightNine', 1, 'pgc', 'PGC, norma de valoración 18.ª: subvenciones, donaciones y legados', 'PGC, measurement rule 18.ª: grants, donations and legacies'),
('groupsEightNine', 2, 'pgcmodelos', 'PGC, tercera parte, 8.ª: ingresos y gastos reconocidos', 'PGC, part three, 8.ª: recognised income and expense'),
('equityStatement', 1, 'ccom', 'Art. 34: cuentas anuales', 'Art. 34: annual accounts'),
('equityStatement', 2, 'pgcmodelos', 'PGC, tercera parte, 8.ª: estado de cambios en el patrimonio neto', 'PGC, part three, 8.ª: statement of changes in equity'),
('equityStatement', 3, 'lsc', 'Art. 257.3: cuándo no es obligatorio', 'Art. 257.3: when it is not mandatory'),
('investmentReserve', 1, 'ley19_1994', 'Art. 27: Reserva para inversiones en Canarias', 'Art. 27: Canary Islands investment reserve'),
('seasonalContract', 1, 'et', 'Art. 16: contrato fijo-discontinuo', 'Art. 16: permanent seasonal contract'),
('factoring', 1, 'pgc', 'PGC, norma de valoración 9.ª: instrumentos financieros', 'PGC, measurement rule 9.ª: financial instruments'),
('foreignCurrency', 1, 'pgc', 'PGC, norma de valoración 11.ª: moneda extranjera', 'PGC, measurement rule 11.ª: foreign currency');
delete from erp.sources where key = 'ley4_2012';
