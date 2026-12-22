-- =====================================================================
-- erp.wip_month_end · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.wip_month_end(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_to date; v_fy erp.fiscal_years; x record; j erp.service_jobs; v_move numeric; v_entry uuid; v_ids int[] := '{}'; v_n int := 0; v_total numeric := 0; v_moved numeric := 0; v_lab text;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_to := (make_date(p_year, p_month, 1) + interval '1 month')::date - 1;
  v_fy := erp.open_month_of(p_company, v_to);
  v_lab := lpad(p_month::text, 2, '0') || '/' || p_year;
  perform pg_advisory_xact_lock(hashtext('jobs/' || p_company));
  if exists (select 1 from erp.job_months m where m.company_id = p_company and (m.year, m.month) > (p_year, p_month)) then
    raise exception 'A later month already has its work in progress calculated';
  end if;
  for x in select f.* from erp.wip_figures(p_company, v_to) f join erp.service_jobs s on s.id = f.job_id order by s.code loop
    v_move := x.standard - x.posted;
    v_total := v_total + x.standard;
    if v_move = 0 and x.standard = 0 then continue; end if;
    select * into j from erp.service_jobs where id = x.job_id;
    v_entry := null;
    if v_move <> 0 then
      insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
      values (p_company, v_fy.id, v_to, 'Trabajo hecho y sin facturar de ' || v_lab || ' · ' || j.name, j.code || '-' || p_year || '-' || lpad(p_month::text, 2, '0')) returning id into v_entry;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, p_company, 1, j.asset_account_id, greatest(v_move, 0), greatest(-v_move, 0), 'Horas hechas y sin facturar, a tarifa estándar'),
        (v_entry, p_company, 2, j.income_account_id, greatest(-v_move, 0), greatest(v_move, 0), 'Ingreso por las horas del mes');
      v_ids := v_ids || erp.post_entry(v_entry);
    end if;
    insert into erp.job_months (company_id, job_id, year, month, hours, amount, move, entry_ids)
    values (p_company, j.id, p_year, p_month, x.hours, x.standard, v_move, case when v_entry is null then '{}' else array[v_entry] end)
    on conflict (job_id, year, month) do update set hours = excluded.hours, amount = excluded.amount, move = erp.job_months.move + excluded.move,
      entry_ids = erp.job_months.entry_ids || excluded.entry_ids, updated_at = now();
    v_n := v_n + 1; v_moved := v_moved + v_move;
  end loop;
  return jsonb_build_object('jobs', v_n, 'wip', v_total, 'moved', v_moved, 'entries', to_jsonb(v_ids));
end $function$
;
