-- =====================================================================
-- 0108 · v0.64.2 · El Balance de apertura (ADR 0075)
-- ---------------------------------------------------------------------
-- Pedido por Diosvely (04-12-2026, P-13; aprobado el 05-12-2026 con B1 a B3): ver el Balance con el que EMPIEZA el
-- ejercicio, solo con el asiento de apertura, al lado del de hoy y del cierre del año anterior.
--   VISTA · erp.fs_opening: por cada partida del Balance (en los tres modelos), lo de hoy (o a una fecha), la apertura
--           y el cierre del año anterior. La apertura sale de los mismos informes con un ajuste de la sesión
--           (`erp.fs_opening`) que deja solo los asientos de apertura (erp.fs_classified_at).
--   B1 · el primer año de una empresa no tiene cierre anterior: un asiento hecho a mano se puede marcar como «asiento
--           de apertura» (erp.set_entry_opening) si es un borrador del primer día del primer ejercicio, sin cuentas de
--           los grupos 6 y 7, y si no hay ya otro.
--   B3 · la variación del año (hoy − apertura) la calcula la pantalla.
-- Pruebas: fase 92 (nueva) y fase 80. Se puede ejecutar dos veces.
-- =====================================================================

-- ¿Solo los asientos de apertura? (el ajuste lo pone erp.fs_opening el tiempo justo de calcular la apertura)
create or replace function erp.opening_only() returns boolean
language sql stable as $$
  select coalesce(nullif(current_setting('erp.fs_opening', true), ''), 'off') = 'on';
$$;
revoke all on function erp.opening_only() from public, anon;
grant execute on function erp.opening_only() to authenticated;

-- ---------- El Balance de apertura al lado del de hoy y del cierre anterior ----------
create or replace function erp.fs_opening(p_company uuid, p_year integer, p_to_date date default null,
                                          p_drafts boolean default false, p_model text default 'pymes')
returns table(code text, parent text, sort integer, level integer, label text, label_en text, is_total boolean,
              amount numeric, amount_opening numeric, amount_close_prev numeric, opening_entries integer, prev_closed boolean)
language plpgsql stable set jit = off as $$
#variable_conflict use_column
declare
  v_open   jsonb;
  v_was    text := coalesce(nullif(current_setting('erp.fs_opening', true), ''), 'off');
  v_n      integer;
  v_closed boolean;
begin
  -- La apertura: el mismo Balance, solo con los asientos de apertura del ejercicio (completo, sin fecha)
  perform set_config('erp.fs_opening', 'on', true);
  select jsonb_object_agg(f.code, f.amount) into v_open
  from erp.financial_statement(p_company, p_year, 'balance', null, p_drafts, p_model) f;
  perform set_config('erp.fs_opening', v_was, true);

  select count(*)::int into v_n
  from erp.journal_entries e join erp.fiscal_years fy on fy.id = e.fiscal_year_id
  where fy.company_id = p_company and fy.year = p_year and e.entry_type = 'opening'
    and erp.counts_in_reports(e.status, e.id) and erp.can_report(p_company);
  select fy.status = 'closed' into v_closed from erp.fiscal_years fy
  where fy.company_id = p_company and fy.year = p_year - 1 and erp.can_report(p_company);

  -- Hoy (o a la fecha) y, en «anterior», el cierre del año anterior: lo de siempre del Balance
  return query
  select f.code, f.parent, f.sort, f.level, f.label, f.label_en, f.is_total,
         f.amount, coalesce((v_open ->> f.code)::numeric, 0), f.amount_prev, coalesce(v_n, 0), coalesce(v_closed, false)
  from erp.financial_statement(p_company, p_year, 'balance', p_to_date, p_drafts, p_model) f;
end $$;
revoke all on function erp.fs_opening(uuid, integer, date, boolean, text) from public, anon;
grant execute on function erp.fs_opening(uuid, integer, date, boolean, text) to authenticated;

-- ---------- B1 · Marcar un borrador como asiento de apertura (el primer año) ----------
create or replace function erp.set_entry_opening(p_entry uuid, p_opening boolean default true)
returns void
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v erp.journal_entries; v_fy erp.fiscal_years;
begin
  select * into v from erp.journal_entries where id = p_entry for update;
  if not found or not erp.can_write(v.company_id) then raise exception 'Entry not found (or no permission)'; end if;
  if v.status <> 'draft' then raise exception 'Only a draft can be marked as the opening entry'; end if;
  if not coalesce(p_opening, false) then
    if v.entry_type = 'opening' then update erp.journal_entries set entry_type = 'normal' where id = v.id; end if;
    return;
  end if;
  select * into v_fy from erp.fiscal_years where id = v.fiscal_year_id;
  if v.posting_date <> v_fy.starting_date then
    raise exception 'The opening entry is dated on the first day of the fiscal year (%)', v_fy.starting_date;
  end if;
  if exists (select 1 from erp.fiscal_years p join erp.journal_entries e on e.fiscal_year_id = p.id and e.status = 'posted'
             where p.company_id = v.company_id and p.year < v_fy.year) then
    raise exception 'The opening of this year comes from closing the previous one';
  end if;
  if exists (select 1 from erp.journal_entries e where e.fiscal_year_id = v.fiscal_year_id and e.entry_type = 'opening' and e.id <> v.id) then
    raise exception 'This fiscal year already has an opening entry';
  end if;
  if exists (select 1 from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
             where l.entry_id = v.id and left(g.account_no, 1) in ('6', '7')) then
    raise exception 'An opening entry carries balance sheet accounts only (no groups 6 and 7)';
  end if;
  update erp.journal_entries set entry_type = 'opening' where id = v.id;
end $$;
revoke all on function erp.set_entry_opening(uuid, boolean) from public, anon;
grant execute on function erp.set_entry_opening(uuid, boolean) to authenticated;

-- ---------- Funciones que ya existían y cambian ----------
-- 0108 · los saldos del Balance, solo con la apertura cuando lo pide erp.fs_opening
CREATE OR REPLACE FUNCTION erp.fs_classified_at(p_company uuid, p_year integer, p_statement text, p_dates date[])
 RETURNS TABLE(at date, account_no text, account_name text, account_name_en text, balance numeric, line_code text, amount numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with ent as (
    -- v0.52.2: primero los asientos del ejercicio (por su índice) y después sus apuntes: así no se recorre el diario
    -- entero de la empresa (con años de historia, la mayor parte es de otros ejercicios)
    select e.id, e.posting_date
    from erp.journal_entries e
    where e.fiscal_year_id = (select fy.id from erp.fiscal_years fy where fy.company_id = p_company and fy.year = p_year)
      and e.company_id = p_company and erp.counts_in_reports(e.status, e.id)
      and e.entry_type not in ('closing_pl', 'closing') and erp.can_report(p_company)
      and (not erp.opening_only() or e.entry_type = 'opening')   -- 0108 · el Balance de apertura
    offset 0
  ), mov as (
    select g.account_no, g.name, g.name_en, e.posting_date, sum(l.debit - l.credit) as amt
    from ent e
    join erp.journal_lines l on l.entry_id = e.id and l.company_id = p_company   -- v0.52.3: solo los de la empresa
    join erp.gl_accounts g   on g.id = l.gl_account_id
    where (p_statement = 'balance' or left(g.account_no, 1) in ('6', '7'))
    group by g.account_no, g.name, g.name_en, e.posting_date
  ), acc as (
    select d.at, m.account_no, m.name, m.name_en, sum(m.amt) as bal
    from (select distinct x as at from unnest(p_dates) x) d
    join mov m on d.at is null or m.posting_date <= d.at
    group by d.at, m.account_no, m.name, m.name_en
    having sum(m.amt) <> 0
  )
  select a.at, a.account_no, a.name, a.name_en, a.bal,
         m.line,
         a.bal * case fl.side when 'debit' then 1 else -1 end
  from acc a
  cross join lateral (
    select case when a.bal >= 0 then fm.debit_line else fm.credit_line end as line
    from erp.fs_mapping fm
    where fm.statement = p_statement and a.account_no like fm.prefix || '%'
    order by length(fm.prefix) desc limit 1) m
  join erp.fs_lines fl on fl.statement = p_statement and fl.code = m.line;
$function$
;
