-- =====================================================================
-- 0164 · v1.21.9 · RETENCIONES EN SU TRIMESTRE y 347 POR PERSONA (auditoría 06, ADR 0140)
-- ---------------------------------------------------------------------
--   1. La retención se declara cuando nace: a una persona, al pagarle (RIRPF, art. 78.1); a una sociedad arrendadora, cuando la renta es
--      exigible o al pagarla, si es antes (RIS, art. 65.1); la nómina, al pagarla. La 4751 y los asientos no cambian.
--   2. Lo retenido y aún no pagado se ve aparte: ni Lopi ni la previsión de tesorería lo dan por vencido.
--   3. El 347 suma por NIF, incluye los servicios de fuera y deja fuera los envíos de mercancía entre territorios (RGAT, art. 33).
--   4. Resumen anual por perceptor, para el 190 y el 180.
--   5. El modelo de cada cuenta 4751 sale de la configuración, no del nombre de la cuenta.
-- No cambia nada de lo ya registrado. Va después de la 0163. Pruebas: fase 146. Re-ejecutable.
-- =====================================================================

-- El mismo NIF, escrito de varias formas
create or replace function erp.tax_id_key(p text) returns text language sql immutable set search_path to 'erp', 'public' as $$
  select nullif(regexp_replace(regexp_replace(upper(coalesce(p, '')), '[^A-Z0-9]', '', 'g'), '^ES(?=[A-Z0-9]{9}$)', ''), '');
$$;

-- ---------- 1 · Cuándo nace cada retención ----------
-- Una fila por documento, perceptor y fecha. La retención de una persona nace en proporción a lo pagado; el último pago se lleva el resto.
-- Un pagaré no es un pago hasta que se atiende (Código Civil, art. 1170). Un pago anulado no cuenta.
create or replace function erp.withholding_events(p_company uuid)
returns table(side text, form text, withholding_code text, kind text, rate_pct numeric, source text, doc_id uuid, doc_no text, entry_id uuid, doc_date date, posting_date date,
              recipient_id uuid, recipient_key text, tax_id text, recipient text, basis text, event_date date, base numeric, amount numeric)
language sql stable set search_path to 'erp', 'public' as $$
  with docs as (
    select i.*, w.kind as w_kind, w.form as w_form, w.rate_pct as w_rate, bp.name as p_name, bp.vat_registration_no as p_nif,
           case when i.document_kind = 'credit_memo' then 'document'                                  -- abono sin factura de origen: no hay pago que seguir
                when w.kind = 'rent' and bp.legal_form is distinct from 'individual' then 'accrual' else 'payment' end as basis
    from erp.invoices i
    join erp.business_partners bp on bp.id = i.partner_id
    join erp.withholding_codes w on w.code = coalesce(i.withholding_code, (select min(c.withholding_code) from erp.invoices c where c.corrected_invoice_id = i.id))
    where i.company_id = p_company and i.invoice_type = 'purchase' and not (i.document_kind = 'credit_memo' and i.corrected_invoice_id is not null)
      and (i.withholding_amount <> 0 or exists (select 1 from erp.invoices c where c.corrected_invoice_id = i.id and c.withholding_amount <> 0))),
  moves as (   -- lo que cambia en cada fecha: pagado, a pagar, retenido y base
    select d.id, d.invoice_date as d, 0::numeric as paid, 0::numeric as due, 0::numeric as wh, 0::numeric as wb from docs d where d.basis <> 'payment'
    union all
    select d.id, c.invoice_date, 0, c.total_amount - c.withholding_amount - c.retention_amount, c.withholding_amount, coalesce(c.withholding_base, 0)
    from docs d join erp.invoices c on c.corrected_invoice_id = d.id
    union all
    select d.id, coalesce(b.paid_on, p.payment_date), a.amount, 0, 0, 0
    from docs d join erp.payment_applications a on a.invoice_id = d.id and a.unapplied_on is null
    join erp.payments p on p.id = a.payment_id and p.cancel_entry_id is null
    left join lateral (select x.status, (select max(v.event_date) from erp.bill_events v where v.bill_id = x.id and v.event = 'pay' and v.undone_on is null) as paid_on
                       from erp.bills x where x.payment_id = p.id and x.status <> 'cancelled' limit 1) b on true
    where b.status is null or b.paid_on is not null),
  days as (select m.id, m.d, sum(m.paid) as paid, sum(m.due) as due, sum(m.wh) as wh, sum(m.wb) as wb from moves m group by 1, 2),
  cum as (
    select y.id, y.d, sum(y.paid) over w as paid, sum(y.wh) over w + d.withholding_amount as wh, sum(y.wb) over w + coalesce(d.withholding_base, 0) as wb,
           sum(y.due) over w + d.total_amount - d.withholding_amount - d.retention_amount + d.outlay_amount
             + coalesce((select sum(r.amount) from erp.invoice_fx_revaluations r where r.invoice_id = d.id), 0) as due,
           d.basis <> 'payment' and y.d >= d.invoice_date as accrued
    from days y join docs d on d.id = y.id window w as (partition by y.id order by y.d)),
  part as (select c.id, c.d, c.wh, c.wb, case when c.accrued or c.due <= 0 then 1 else greatest(0, least(1, c.paid / c.due)) end as f from cum c),
  ev as (select p.id, p.d, round(p.wb * p.f, 2) - lag(round(p.wb * p.f, 2), 1, 0) over (partition by p.id order by p.d) as b,
                round(p.wh * p.f, 2) - lag(round(p.wh * p.f, 2), 1, 0) over (partition by p.id order by p.d) as a from part p)
  select 'withheld', d.w_form, coalesce(d.withholding_code, (select min(c.withholding_code) from erp.invoices c where c.corrected_invoice_id = d.id)), d.w_kind, d.w_rate, 'invoice', d.id,
         coalesce(d.external_document_no, d.invoice_no), d.entry_id, d.invoice_date, d.posting_date,
         d.partner_id, coalesce(erp.tax_id_key(d.p_nif), d.partner_id::text), d.p_nif, d.p_name, d.basis, ev.d, ev.b, ev.a
  from ev join docs d on d.id = ev.id where ev.b <> 0 or ev.a <> 0
  union all
  -- la nómina: cuando se paga el líquido (si no hay líquido que pagar, en su fecha)
  select 'withheld', '111', 'payroll', 'payroll', null, 'payroll', pr.id, to_char(pr.period, 'MM/YYYY'), pr.entry_id, pr.period, je.posting_date,
         e.id, e.id::text, null, e.name, 'payment', coalesce(ne.posting_date, je.posting_date), coalesce(s.irpf_base, s.salary + s.extra_paid), s.irpf
  from erp.payroll_runs pr
  join erp.journal_entries je on je.id = pr.entry_id
  join erp.payslips s on s.run_id = pr.id
  join erp.employees e on e.id = s.employee_id
  left join erp.journal_entries ne on ne.id = pr.net_payment_entry_id
  where pr.company_id = p_company and pr.status = 'posted'
    and (ne.id is not null or (select sum(x.net) from erp.payslips x where x.run_id = pr.id) = 0)
  union all
  -- las soportadas: nos las retiene el cliente. Son un pago a cuenta y siguen la fecha de la factura
  select 'suffered', null, i.withholding_code, w.kind, w.rate_pct, 'invoice', i.id, i.invoice_no, i.entry_id, i.invoice_date, i.posting_date,
         i.partner_id, coalesce(erp.tax_id_key(bp.vat_registration_no), i.partner_id::text), bp.vat_registration_no, bp.name, 'document', i.posting_date, i.withholding_base, i.withholding_amount
  from erp.invoices i join erp.withholding_codes w on w.code = i.withholding_code join erp.business_partners bp on bp.id = i.partner_id
  where i.company_id = p_company and i.invoice_type = 'sale' and i.withholding_amount <> 0;
$$;
comment on function erp.withholding_events(uuid) is 'When each withholding arises: individuals and payroll when paid, corporate landlords when due or paid if earlier (ADR 0140)';

-- Lo retenido en los libros que todavía no toca declarar, a una fecha
create or replace function erp.withholding_waiting(p_company uuid, p_date date)
returns table(form text, source text, doc_id uuid, doc_no text, entry_id uuid, recipient text, posting_date date, due_date date, base numeric, amount numeric)
language sql stable set search_path to 'erp', 'public' as $$
  with ev as (select x.doc_id, sum(x.base) as b, sum(x.amount) as a from erp.withholding_events(p_company) x
              where x.side = 'withheld' and x.event_date <= p_date group by 1),
  d as (
    select w.form, 'invoice' as source, i.id, coalesce(i.external_document_no, i.invoice_no) as no, i.entry_id, bp.name, i.posting_date, coalesce(i.due_date, i.invoice_date) as due,
           coalesce(i.withholding_base, 0) + coalesce(c.b, 0) as b, i.withholding_amount + coalesce(c.a, 0) as a
    from erp.invoices i join erp.withholding_codes w on w.code = i.withholding_code join erp.business_partners bp on bp.id = i.partner_id
    left join lateral (select sum(z.withholding_base) as b, sum(z.withholding_amount) as a from erp.invoices z where z.corrected_invoice_id = i.id and z.posting_date <= p_date) c on true
    where i.company_id = p_company and i.invoice_type = 'purchase' and i.document_kind = 'invoice' and i.withholding_amount <> 0 and i.posting_date <= p_date
    union all
    select '111', 'payroll', pr.id, to_char(pr.period, 'MM/YYYY'), pr.entry_id, null, je.posting_date, pr.period,
           (select sum(coalesce(s.irpf_base, s.salary + s.extra_paid)) from erp.payslips s where s.run_id = pr.id), (select sum(s.irpf) from erp.payslips s where s.run_id = pr.id)
    from erp.payroll_runs pr join erp.journal_entries je on je.id = pr.entry_id
    where pr.company_id = p_company and pr.status = 'posted' and je.posting_date <= p_date)
  select d.form, d.source, d.id, d.no, d.entry_id, d.name, d.posting_date, d.due, d.b - coalesce(ev.b, 0), d.a - coalesce(ev.a, 0)
  from d left join ev on ev.doc_id = d.id where d.a - coalesce(ev.a, 0) > 0 or d.b - coalesce(ev.b, 0) > 0 order by d.form, d.posting_date, d.no;
$$;

-- Retenciones metidas con un asiento, sin factura ni nómina detrás: el ERP no sabe a quién se retuvo
create or replace function erp.withholding_manual(p_company uuid, p_from date, p_to date)
returns table(entries integer, amount numeric) language sql stable set search_path to 'erp', 'public' as $$
  select count(distinct e.id)::int, coalesce(sum(l.credit - l.debit), 0)
  from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id join erp.journal_entries e on e.id = l.entry_id
  where g.company_id = p_company and g.account_no like '4751%' and g.account_no not like '47512%' and l.credit > 0
    and e.status = 'posted' and e.entry_type not in ('opening', 'closing') and e.posting_date between p_from and p_to and e.reversal_of is null and e.reversed_by is null
    and not exists (select 1 from erp.invoices i where i.entry_id = e.id) and not exists (select 1 from erp.payroll_runs r where r.entry_id = e.id);
$$;

-- El modelo de una cuenta 4751, por la configuración de las retenciones. Si una cuenta sirve para los dos, se dicen los dos
create or replace function erp.withholding_form_of(p_company uuid, p_account uuid)
returns text language sql stable set search_path to 'erp', 'public' as $$
  select coalesce((select string_agg(distinct w.form, '/' order by w.form) from erp.withholding_setup s join erp.withholding_codes w on w.code = s.withholding_code
                   where s.company_id = p_company and s.payable_account_id = p_account),
                  (select case when g.account_no like '47512%' then '123' else '111' end from erp.gl_accounts g where g.id = p_account));
$$;

create or replace function erp.withholding_summary(p_company uuid, p_year integer, p_quarter integer)
returns table(side text, form text, withholding_code text, rate_pct numeric, recipients integer, base numeric, amount numeric)
language sql stable set search_path to 'erp', 'public' as $$
  select x.side, x.form, x.withholding_code, x.rate_pct, count(distinct x.recipient_key)::int, sum(x.base), sum(x.amount)
  from erp.withholding_events(p_company) x
  where x.event_date between erp.quarter_start(p_year, p_quarter) and erp.quarter_end(p_year, p_quarter)
  group by x.side, x.form, x.withholding_code, x.rate_pct
  order by x.side desc, x.form, (x.withholding_code = 'payroll') desc, x.withholding_code;
$$;

-- El detalle del trimestre, documento a documento
create or replace function erp.withholding_detail(p_company uuid, p_year integer, p_quarter integer)
returns table(side text, form text, withholding_code text, rate_pct numeric, source text, doc_id uuid, doc_no text, entry_no integer, doc_date date, event_date date, basis text,
              recipient_key text, tax_id text, recipient text, recipients integer, unknown_legal_form boolean, base numeric, amount numeric)
language sql stable set search_path to 'erp', 'public' as $$
  select x.side, x.form, x.withholding_code, x.rate_pct, x.source, x.doc_id, x.doc_no, je.entry_no, x.doc_date, x.event_date, x.basis,
         case when x.source = 'payroll' then null else min(x.recipient_key) end, min(x.tax_id), case when x.source = 'payroll' then null else min(x.recipient) end, count(distinct x.recipient_key)::int,
         x.basis = 'accrual' and bool_or((select bp.legal_form from erp.business_partners bp where bp.id = x.recipient_id) is null), sum(x.base), sum(x.amount)
  from erp.withholding_events(p_company) x join erp.journal_entries je on je.id = x.entry_id
  where x.event_date between erp.quarter_start(p_year, p_quarter) and erp.quarter_end(p_year, p_quarter)
  group by x.side, x.form, x.withholding_code, x.rate_pct, x.source, x.doc_id, x.doc_no, je.entry_no, x.doc_date, x.event_date, x.basis
  order by x.side desc, x.event_date, x.doc_no;
$$;

-- ---------- 4 · El resumen anual por perceptor: 190 (trabajo y profesionales) y 180 (alquileres) ----------
create or replace function erp.withholding_annual(p_company uuid, p_year integer)
returns table(form text, kind text, recipient_key text, tax_id text, recipient text, rate_pct numeric, q1 numeric, q2 numeric, q3 numeric, q4 numeric, base numeric, amount numeric, missing_tax_id boolean)
language sql stable set search_path to 'erp', 'public' as $$
  select case when x.form = '115' then '180' else '190' end, x.kind, x.recipient_key, min(x.tax_id), min(x.recipient), x.rate_pct,
         coalesce(sum(x.amount) filter (where extract(quarter from x.event_date) = 1), 0), coalesce(sum(x.amount) filter (where extract(quarter from x.event_date) = 2), 0),
         coalesce(sum(x.amount) filter (where extract(quarter from x.event_date) = 3), 0), coalesce(sum(x.amount) filter (where extract(quarter from x.event_date) = 4), 0),
         sum(x.base), sum(x.amount), erp.tax_id_key(min(x.tax_id)) is null
  from erp.withholding_events(p_company) x
  where x.side = 'withheld' and x.event_date between make_date(p_year, 1, 1) and make_date(p_year, 12, 31)
  group by 1, x.kind, x.recipient_key, x.rate_pct having sum(x.base) <> 0 or sum(x.amount) <> 0
  order by 1 desc, x.kind, min(x.recipient);
$$;

-- La 4751 a una fecha, para la tesorería: lo de trimestres anteriores, lo de este y lo que espera al pago
create or replace function erp.withholding_split(p_company uuid, p_date date, p_from date, out older numeric, out recent numeric)
language sql stable security definer set search_path to 'erp', 'public' as $$
  with b as (select s.older + s.recent as v from erp.forecast_split(p_company, '4751', p_date, p_from) s),
  w as (select coalesce(sum(x.amount), 0) as v from erp.withholding_waiting(p_company, p_date) x),
  r as (select coalesce((select sum(x.amount) from erp.withholding_events(p_company) x where x.side = 'withheld' and x.posting_date <= p_date and x.event_date between p_from and p_date), 0)
             + coalesce((select sum(l.credit) from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
                         where g.company_id = p_company and g.account_no like '4751%' and e.status = 'posted' and e.entry_type not in ('opening', 'closing') and e.posting_date between p_from and p_date
                           and not exists (select 1 from erp.invoices i where i.entry_id = e.id) and not exists (select 1 from erp.payroll_runs z where z.entry_id = e.id)), 0) as v),
  n as (select greatest(0, b.v - w.v) as v from b, w)
  select n.v - least(n.v, greatest(r.v, 0)), least(n.v, greatest(r.v, 0)) from n, r;
$$;

-- ---------- 3 · El 347, por persona ----------
-- La parte de servicios de una factura, por su tipo de impuesto
create or replace function erp.service_share(p_invoice uuid, p_code text) returns numeric language sql stable set search_path to 'erp', 'public' as $$
  select case when coalesce(sum(q.amount), 0) = 0 then case erp.eu_nature_of(p_invoice, p_code) when 'services' then 1 else 0 end
              else coalesce(sum(q.amount) filter (where q.nature = 'services'), 0) / sum(q.amount) end
  from (select l.amount, coalesce(erp.eu_nature(i.invoice_type, g.account_no, coalesce(i.advance_for, a.advance_for)), erp.eu_nature_of(p_invoice, p_code)) as nature
        from erp.invoice_lines l join erp.invoices i on i.id = l.invoice_id join erp.gl_accounts g on g.id = l.gl_account_id left join erp.invoices a on a.id = l.advance_invoice_id
        where l.invoice_id = p_invoice and l.tax_code = p_code) q;
$$;

drop function if exists erp.form_347(uuid, integer);
create function erp.form_347(p_company uuid, p_year integer)
returns table(partner_id uuid, partner_name text, vat_registration_no text, op_key text, q1 numeric, q2 numeric, q3 numeric, q4 numeric, total numeric, missing_vat_no boolean,
              reverse_charge numeric, documents integer, cards integer)
language sql stable set search_path to 'erp', 'public' as $$
  with x as (
    select coalesce(erp.tax_id_key(bp.vat_registration_no), i.partner_id::text) as who, i.partner_id, i.id, case i.invoice_type when 'purchase' then 'A' else 'B' end as op_key,
           extract(quarter from i.posting_date)::int as q, c.rate_category in ('reverse_charge', 'reverse_charge_sale') as isp,
           -- importe total de la operación: base + impuesto repercutido + recargo (en la ISP el proveedor no repercute)
           (t.tax_base + case when c.rate_category = 'reverse_charge' then 0 else t.tax_amount end + t.surcharge_amount)
             * case when z.crossing then erp.service_share(i.id, t.tax_code) else 1 end as amount
    from erp.invoices i
    join erp.companies co on co.id = i.company_id
    join erp.invoice_tax_lines t on t.invoice_id = i.id
    join erp.tax_codes c on c.code = t.tax_code
    join erp.business_partners bp on bp.id = i.partner_id
    -- entre territorios y sin impuesto de aquí en la factura: la mercancía queda fuera (art. 33.2, letras g y h) y los servicios, dentro
    cross join lateral (select bp.tax_territory <> co.tax_territory and c.rate_category in ('export', 'not_subject', 'reverse_charge', 'reverse_charge_sale') as crossing) z
    where i.company_id = p_company and i.posting_date between make_date(p_year, 1, 1) and make_date(p_year, 12, 31)
      and i.withholding_amount = 0                                   -- con retención: van en el 190 o en el 180 (art. 33.2.i)
      and i.document_kind <> 'daily_summary'                         -- 0132 · AF-134: los resúmenes de tiques no son operaciones con un tercero identificado
      and not exists (select 1 from erp.sales_returns sr where sr.invoice_id = i.id)   -- 0133: ni las devoluciones de esos resúmenes
      and c.rate_category not in ('intra_eu', 'intra_eu_acquisition')
      and (c.rate_category <> 'export' or z.crossing)
      and not (z.crossing and co.tax_territory <> 'canary_islands' and bp.tax_territory = 'eu')   -- van en el 349
  )
  select (array_agg(bp.id order by bp.created_at, bp.id))[1], min(bp.name), min(bp.vat_registration_no), x.op_key,
         coalesce(round(sum(x.amount) filter (where x.q = 1), 2), 0), coalesce(round(sum(x.amount) filter (where x.q = 2), 2), 0),
         coalesce(round(sum(x.amount) filter (where x.q = 3), 2), 0), coalesce(round(sum(x.amount) filter (where x.q = 4), 2), 0),
         round(sum(x.amount), 2), erp.tax_id_key(min(bp.vat_registration_no)) is null,
         round(coalesce(sum(x.amount) filter (where x.isp), 0), 2), count(distinct x.id)::int, count(distinct x.partner_id)::int
  from x join erp.business_partners bp on bp.id = x.partner_id
  group by x.who, x.op_key
  having abs(round(sum(x.amount), 2)) > 3005.06                      -- «superior a 3.005,06 €», por cada persona (art. 33.1)
  order by x.op_key desc, min(bp.name);
$$;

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

CREATE OR REPLACE FUNCTION erp.case_compare(p_company uuid, p_case text DEFAULT NULL::text)
 RETURNS TABLE(kind text, code text, label text, label_en text, expected numeric, actual numeric, difference numeric, ok boolean, status text, sort integer)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_case erp.cases; v_ecpn jsonb; v_cit jsonb; v_open boolean;
  -- 0163: lo único que puede faltar cuando solo queda el impuesto sobre beneficios (y su parte en la 113)
  v_tax constant text[] := array['pyg.P18', 'pyg.PD', 'balance.PN', 'balance.PN.A1', 'balance.PN.A1.III', 'balance.PN.A1.VII', 'balance.PC', 'balance.PC.IV', 'balance.PC.IV.2', 'balance.PNP',
    'balance.PNC', 'balance.PNC.IV', 'ecpn.part_a.result', 'ecpn.part_a.total', 'ecpn.part_b.recognised.result', 'ecpn.part_b.other.reserves', 'ecpn.end', 'ecpn.balance_net_worth'];
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_case from erp.cases where key = coalesce(p_case, (select case_key from erp.companies where id = p_company));
  if not found then raise exception 'No case loaded in this company'; end if;
  v_ecpn := erp.equity_statement(p_company, v_case.year);
  select r.result into v_cit from erp.corporate_tax_returns r join erp.fiscal_years fy on fy.id = r.fiscal_year_id
  where r.company_id = p_company and fy.year = v_case.year and r.status = 'posted';
  -- 0163: ¿quedan pasos del cierre, además del impuesto y del cierre mismo?
  v_open := v_cit is null and exists (select 1 from erp.case_progress(p_company) s where s.status = 'pending' and s.screen not in ('corporate_tax', 'closing'));
  return query
  with act as (
    select 'pyg' as k, s.code as c, s.label as l, s.label_en as le, s.amount as v from erp.financial_statement(p_company, v_case.year, 'pyg') s
    union all select 'balance', s.code, s.label, s.label_en, s.amount from erp.financial_statement(p_company, v_case.year, 'balance') s
    union all select 'cf_indirect', s.code, s.label, s.label_en, s.amount from erp.cash_flow_statement(p_company, v_case.year, 'indirect') s
    union all select 'cf_direct', s.code, s.label, s.label_en, s.amount from erp.cash_flow_statement(p_company, v_case.year, 'direct') s
    union all select 'tax_form', q || '.' || b.box, null, null, b.amount from generate_series(1, 4) q, erp.tax_form_boxes(p_company, v_case.year, q) b
    union all select 'withholding', q || '.' || w.form, null, null, sum(w.amount) from generate_series(1, 4) q, erp.withholding_summary(p_company, v_case.year, q) w
              where w.side = 'withheld' group by 1, 2)
  select y.kind, y.code, y.label, y.label_en, y.expected, y.actual, y.actual - y.expected, coalesce(y.actual = y.expected, false),
         -- 0163: una cifra que no existe no es un cero, y «pendiente» es solo lo que aún puede cambiar
         case when y.actual = y.expected then 'ok'
              when y.actual is null and not (y.kind = 'cit' and v_cit is null) then 'missing'
              when v_cit is null and (v_open or y.kind = 'cit' or y.kind || '.' || y.code = any(v_tax)) then 'pending' else 'diff' end, y.sort
  from (
    select x.kind, x.code, x.amount as expected, x.sort,
           (select max(a.l) from act a where a.k = x.kind and a.c = x.code) as label,
           (select max(a.le) from act a where a.k = x.kind and a.c = x.code) as label_en,
           case x.kind when 'ecpn' then (v_ecpn #>> string_to_array(x.code, '.'))::numeric
                                when 'cit' then (v_cit ->> x.code)::numeric
                                -- 0164: un trimestre sin retenciones que declarar es un cero, no una cifra que falta
                                when 'withholding' then coalesce((select sum(a.v) from act a where a.k = x.kind and a.c = x.code), case when x.code ~ '^[1-4]\.(111|115)$' then 0 end)
                                else (select sum(a.v) from act a where a.k = x.kind and a.c = x.code) end as actual
    from erp.case_expected x where x.case_key = v_case.key) y
  order by y.sort;
end $function$
;

-- ---------- El caso del Taller: la factura de diciembre está sin pagar, así que su 111 del 4T es cero ----------
update erp.case_expected set amount = 0 where case_key = 'taller_atlantico' and kind = 'withholding' and code = '4.111';
update erp.case_steps set why = 'A un profesional se le retiene el 15 % del IRPF (LIRPF, art. 101), que la empresa ingresa con el modelo 111 en el trimestre en que le paga. La factura de diciembre queda sin pagar: su retención está en la 4751, pero no en el 111 del cuarto trimestre.',
  why_en = 'A 15 % income-tax withholding is applied to a professional (LIRPF, art. 101), which the company pays with form 111 in the quarter it pays them. The December invoice is left unpaid: its withholding is in 4751, but not in form 111 for the fourth quarter.'
where case_key = 'taller_atlantico' and n = 3;
update erp.case_steps set why = 'Cada trimestre se compensa el IGIC repercutido con el soportado y la diferencia se ingresa (938 · 308 · 658 · 308). El IGIC del 4T se paga en enero: queda en el balance. El 111 del 4T es cero, porque la factura de la asesoría no se ha pagado.',
  why_en = 'Each quarter output IGIC is offset against input IGIC and the difference is paid (938 · 308 · 658 · 308). Q4 IGIC is paid in January: it stays on the balance sheet. Form 111 for Q4 is zero, because the accounting advice invoice has not been paid.'
where case_key = 'taller_atlantico' and n = 10;
-- La ficha de la 4751 dice cuándo se declara
update erp.pgc_cards set warning = 'Su saldo normal es acreedor: retienes un dinero que no es tuyo y lo debes hasta que lo ingresas. La retención se calcula sobre la base, sin impuesto. Se declara en el trimestre en que pagas a la persona, no en el de la factura o la nómina; a una sociedad que te alquila, en el de la factura, o al pagarla si es antes.'
where code = '4751' and not validated;

do $$ declare f text; begin
  foreach f in array array['tax_id_key(text)', 'withholding_events(uuid)', 'withholding_waiting(uuid, date)', 'withholding_manual(uuid, date, date)', 'withholding_form_of(uuid, uuid)',
      'withholding_summary(uuid, integer, integer)', 'withholding_detail(uuid, integer, integer)', 'withholding_annual(uuid, integer)', 'service_share(uuid, text)', 'form_347(uuid, integer)'] loop
    execute format('revoke execute on function erp.%s from anon, public', f);
    execute format('grant execute on function erp.%s to authenticated', f);
  end loop;
  revoke execute on function erp.withholding_split(uuid, date, date) from anon, public, authenticated;
end $$;
notify pgrst, 'reload schema';
