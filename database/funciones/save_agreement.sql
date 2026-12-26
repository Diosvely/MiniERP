-- =====================================================================
-- erp.save_agreement · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0116_payroll_agreement 0117_payroll_irpf 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_agreement(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_year int := (p->>'year')::int; v_id uuid; x jsonb; i int := 0;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payroll in this company'; end if;
  if v_year is null then raise exception 'The year is required'; end if;
  if jsonb_array_length(coalesce(p->'groups', '[]')) = 0 then raise exception 'The agreement needs at least one professional group'; end if;
  if exists (select 1 from erp.payroll_runs r where r.company_id = v_company and r.status = 'posted' and extract(year from r.period) = v_year) then
    raise exception 'There are payrolls posted in %: undo them to change the agreement', v_year;
  end if;
  if coalesce(p->>'table_kind', 'lab') = 'official' and length(btrim(coalesce(p->>'official_ref', ''))) < 3 then raise exception 'An official table needs its reference in the gazette'; end if;   -- v1.10.0
  insert into erp.labor_agreements (company_id, year, name, seniority_amount, seniority_years, extra_payments, extra_prorated,
                                    extra_with_seniority, overtime_price, table_kind, official_ref, valid_from, valid_to, weekly_hours)
  values (v_company, v_year, coalesce(nullif(btrim(p->>'name'), ''), 'Convenio de práctica ' || v_year),
          coalesce((p->>'seniority_amount')::numeric, 0), coalesce((p->>'seniority_years')::int, 3),
          coalesce((p->>'extra_payments')::int, 2), coalesce((p->>'extra_prorated')::boolean, true),
          coalesce((p->>'extra_with_seniority')::boolean, true), coalesce((p->>'overtime_price')::numeric, 0),
          coalesce(nullif(p->>'table_kind', ''), 'lab'), nullif(btrim(p->>'official_ref'), ''), nullif(p->>'valid_from', '')::date, nullif(p->>'valid_to', '')::date, nullif(p->>'weekly_hours', '')::numeric)
  on conflict (company_id, year) do update set name = excluded.name, seniority_amount = excluded.seniority_amount,
    seniority_years = excluded.seniority_years, extra_payments = excluded.extra_payments, extra_prorated = excluded.extra_prorated,
    extra_with_seniority = excluded.extra_with_seniority, overtime_price = excluded.overtime_price,
    table_kind = excluded.table_kind, official_ref = excluded.official_ref, valid_from = excluded.valid_from, valid_to = excluded.valid_to, weekly_hours = excluded.weekly_hours
  returning id into v_id;
  delete from erp.agreement_groups where agreement_id = v_id;
  delete from erp.agreement_bonuses where agreement_id = v_id;
  for x in select * from jsonb_array_elements(p->'groups') loop
    i := i + 1;
    if coalesce((x->>'base_salary')::numeric, 0) <= 0 then raise exception 'The base salary must be greater than zero'; end if;
    insert into erp.agreement_groups (agreement_id, company_id, code, name, name_en, ss_group, base_salary, sort, salary_unit, area, level)
    values (v_id, v_company, upper(btrim(x->>'code')), btrim(x->>'name'), nullif(btrim(x->>'name_en'), ''), (x->>'ss_group')::int,
            round((x->>'base_salary')::numeric, 2), i, coalesce(nullif(x->>'salary_unit', ''), 'month'), nullif(btrim(x->>'area'), ''), nullif(btrim(x->>'level'), ''));
  end loop;
  i := 0;
  for x in select * from jsonb_array_elements(coalesce(p->'bonuses', '[]')) loop
    i := i + 1;
    insert into erp.agreement_bonuses (agreement_id, company_id, code, name, name_en, amount, contributes, sort, salary_kind, tax, unit, variable)
    values (v_id, v_company, upper(btrim(x->>'code')), btrim(x->>'name'), nullif(btrim(x->>'name_en'), ''),
            round(coalesce((x->>'amount')::numeric, 0), 2), coalesce((x->>'contributes')::boolean, true), i,
            coalesce(nullif(x->>'salary_kind', ''), 'salary'), coalesce(nullif(x->>'tax', ''), 'taxable'),
            coalesce(nullif(x->>'unit', ''), 'month'), coalesce((x->>'variable')::boolean, false));
  end loop;
  return v_id;
end $function$
;
