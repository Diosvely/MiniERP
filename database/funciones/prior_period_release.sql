-- =====================================================================
-- erp.prior_period_release · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.prior_period_release(p_correction uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare a erp.prior_period_adjustments; v_fy erp.fiscal_years; v_entry uuid; v_k int; v_m date; v_amt numeric; v_sum numeric := 0; v_n int := 0; v_no int;
  v_name text[] := array['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
begin
  select * into a from erp.prior_period_adjustments where id = p_correction for update;
  if a.id is null or not erp.can_write(a.company_id) then raise exception 'Adjustment not found (or no permission)'; end if;
  if a.status <> 'active' or a.release_account_id is null then raise exception 'Adjustment % has nothing to release', a.code; end if;
  if p_date is null or p_date < a.adjustment_date then raise exception 'The release cannot be earlier than the correction (%)', a.adjustment_date; end if;
  select * into v_fy from erp.fiscal_years where company_id = a.company_id and p_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', p_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  for v_k in 1 .. a.release_months loop
    v_m := (a.release_start + make_interval(months => v_k - 1))::date;
    exit when (v_m + interval '1 month' - interval '1 day')::date > p_date;
    continue when exists (select 1 from erp.prior_period_releases r where r.adjustment_id = a.id and r.month = v_m);
    v_amt := round(abs(a.gross) * v_k / a.release_months, 2) - round(abs(a.gross) * (v_k - 1) / a.release_months, 2);
    if v_entry is null then
      insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
      values (a.company_id, v_fy.id, p_date, left('Imputación de ' || a.code || ' · ' || a.description, 250), a.code) returning id into v_entry;
    end if;
    v_n := v_n + 1; v_sum := v_sum + v_amt;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, a.company_id, v_n, a.release_account_id, case when a.gross > 0 then v_amt else 0 end, case when a.gross > 0 then 0 else v_amt end,
            v_name[extract(month from v_m)::int] || ' de ' || extract(year from v_m)::int);
    insert into erp.prior_period_releases (adjustment_id, company_id, month, amount, entry_id) values (a.id, a.company_id, v_m, v_amt, v_entry);
  end loop;
  if v_entry is null then raise exception 'No finished month to release up to %', p_date; end if;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
  values (v_entry, a.company_id, v_n + 1, a.account_id, case when a.gross > 0 then 0 else v_sum end, case when a.gross > 0 then v_sum else 0 end);
  v_no := erp.adjust_finish(v_entry);
  return erp.prior_adjust_json(a.id) || jsonb_build_object('months', v_n, 'amount', v_sum, 'release_entry_no', v_no);
end $function$
;
