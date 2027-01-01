-- =====================================================================
-- erp.prior_adjust_core · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related 0159_advances_numbering   →   la vigente es la de 0159_advances_numbering
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.prior_adjust_core(p jsonb, p_lines jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_co uuid := (p->>'company_id')::uuid; v_kind text := p->>'kind'; v_year int := (p->>'affected_year')::int;
  v_date date := nullif(p->>'date', '')::date; v_desc text := btrim(coalesce(p->>'description', ''));
  v_res text := coalesce(nullif(p->>'reserve', ''), '113');
  v_rate numeric := coalesce(nullif(p->>'tax_rate', '')::numeric, 25);
  v_tacc text; v_fy erp.fiscal_years; v_old erp.fiscal_years; v_cit jsonb; v_warn jsonb := '[]';
  v_gross numeric; v_tax numeric; v_net numeric; v_code text; v_entry uuid; v_id uuid; v_n int := 0; l record;
  v_res_id uuid; v_tax_id uuid;
begin
  if v_co is null or not erp.can_write(v_co) then raise exception 'No permission to write in this company'; end if;
  perform pg_advisory_xact_lock(hashtext('prior_adjust/' || v_co));
  if v_kind is null or v_kind not in ('error', 'policy') then raise exception 'Choose: an error or a change of accounting policy'; end if;
  if v_desc = '' then raise exception 'Explain what is being corrected'; end if;
  if v_date is null then raise exception 'The date is required'; end if;
  if v_res not in ('113', '121') then raise exception 'The adjustment goes to reserves: account 113 or 121'; end if;
  if v_rate < 0 or v_rate > 100 then raise exception 'The tax rate must be between 0 and 100'; end if;

  select * into v_old from erp.fiscal_years where company_id = v_co and year = v_year;
  if not found then raise exception 'Fiscal year % does not exist', v_year; end if;
  if v_old.status <> 'closed' then raise exception 'Fiscal year % is still open: correct the entry itself, not the reserves', v_year; end if;
  select * into v_fy from erp.fiscal_years where company_id = v_co and v_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  if v_old.year >= v_fy.year then raise exception 'The corrected year must be earlier than the date of the correction'; end if;

  select coalesce(sum((x->>'amount')::numeric), 0) into v_gross from jsonb_array_elements(p_lines) x;
  select e.tax, e.net into v_tax, v_net from erp.prior_tax_effect(v_gross, v_rate) e;

  v_tacc := coalesce(nullif(p->>'tax_account', ''), case when v_gross >= 0 then '4752' else '4709' end);
  if v_tacc not in ('4752', '4709', '4740') or (v_gross > 0 and v_tacc = '4709') or (v_gross < 0 and v_tacc = '4752') then
    raise exception 'The tax effect goes to 4752 (more to pay), 4709 (to recover) or 4740 (deferred), according to its sign';
  end if;
  -- ¿Hubo impuesto ese año? Con pérdidas, declarar más o menos no cambia lo que se paga: se avisa, no se decide
  if v_tax <> 0 and v_tacc in ('4752', '4709') then
    select r.result into v_cit from erp.corporate_tax_returns r where r.fiscal_year_id = v_old.id and r.status = 'posted';
    if v_cit is not null and (v_cit->>'base_before_losses')::numeric <= 0 and (v_cit->>'base_before_losses')::numeric + v_gross <= 0 then
      v_warn := v_warn || jsonb_build_object('code', 'no_tax_that_year', 'year', v_year, 'base', (v_cit->>'base_before_losses')::numeric, 'tax', abs(v_tax));
    end if;
  end if;

  if v_gross <> 0 then
    v_res_id := erp.adjust_account(v_co, v_res, case v_res when '113' then 'Reservas voluntarias' else 'Resultados negativos de ejercicios anteriores' end);
    if v_tax <> 0 then
      v_tax_id := erp.adjust_account(v_co, v_tacc, case v_tacc when '4752' then 'Hacienda Pública, acreedora por impuesto sobre sociedades'
        when '4709' then 'Hacienda Pública, deudora por devolución de impuestos' else 'Activos por diferencias temporarias deducibles' end);
    end if;
  end if;
  select 'AJR-' || erp.seq_no(count(*) + 1, 4) into v_code from erp.prior_period_adjustments a where a.company_id = v_co;

  if exists (select 1 from jsonb_array_elements(p_lines) x where (x->>'amount')::numeric <> 0) then
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (v_co, v_fy.id, v_date, left(case v_kind when 'error' then 'Corrección de un error de ' else 'Cambio de criterio · efecto hasta ' end
            || v_year || ' · ' || v_desc, 250), v_code) returning id into v_entry;
    for l in select (x->>'account_id')::uuid as acc, (x->>'amount')::numeric as amt from jsonb_array_elements(p_lines) x
             union all select v_res_id, -v_net where v_net <> 0
             union all select v_tax_id, -v_tax where v_tax <> 0 loop
      continue when l.amt = 0;
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
      values (v_entry, v_co, v_n, l.acc, greatest(l.amt, 0), greatest(-l.amt, 0));
    end loop;
  end if;
  insert into erp.prior_period_adjustments (company_id, code, kind, affected_year, adjustment_date, description, gross, tax_rate, tax, net,
    reserve_account_id, tax_account_id, account_id, restate_comparatives, release_account_id, release_start, release_months, details, warnings, entry_id)
  values (v_co, v_code, v_kind, v_year, v_date, v_desc, v_gross, v_rate, v_tax, v_net, v_res_id, v_tax_id,
    case when jsonb_array_length(p_lines) = 1 then (p_lines->0->>'account_id')::uuid end, coalesce((p->>'restate')::boolean, true),
    (p->>'release_account_id')::uuid, (p->>'release_start')::date, (p->>'release_months')::int, coalesce(p->'details', '{}'), v_warn, v_entry)
  returning id into v_id;
  if v_entry is not null then perform erp.adjust_finish(v_entry); end if;
  return v_id;
end $function$
;
